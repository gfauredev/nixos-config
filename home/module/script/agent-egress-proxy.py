"""Egress proxy of a sandboxed coding agent session (see mkAgent in ../sandbox.nix).

Runs on the host, started by the agent launcher, as the sandbox's only way to the internet: pasta forwards a
single sandbox loopback port to it (HTTPS_PROXY inside), and nftables rejects every other destination.

- HTTP CONNECT tunnels go only to host names matching EGRESS_ALLOW, and only to their public addresses: the
  name is resolved here and the tunnel opened to the checked address, so no allowed name can lead to the LAN,
  the host or a DNS-rebinding target. IP literals only match "*". Plain HTTP proxying is refused (use HTTPS).
- Credential routes: requests to http://127.0.0.1:PORT/TOKEN/N/PATH go to route N's upstream (over HTTPS
  unless it is http://) with its API key header set by this proxy, so the key never enters the sandbox. TOKEN is
  random per session: the routes are useless to other host processes, e.g. web pages posting to localhost.

EGRESS_ALLOW   Newline-separated NAME[:PORT[-PORT]|:*] entries: "example.com", "*.example.com" (subdomains
               only) or "*" (any public host); port 443 unless given
EGRESS_ROUTES  Newline-separated tab-separated UPSTREAM_URL HEADER PREFIX lines; route N's key is in EGRESS_KEY_N
EGRESS_LOG     File every decision is appended to (rotated to .old past 4 MiB)
EGRESS_LABEL   Session label written in each log line

Prints "PORT TOKEN" once listening. Exits when stdin closes (the launcher is gone), printing each denied
destination as "TARGET<TAB>COUNT<TAB>REASON" lines.
"""

import asyncio
import contextlib
import ipaddress
import os
import re
import secrets
import signal
import socket
import ssl
import sys
import time
import urllib.parse

MAX_HEAD = 64 * 1024  # Bound request/response head size
CHUNK = 64 * 1024
MAX_CONNECTIONS = 512  # Bound file descriptors per session
HEAD_TIMEOUT = 30  # Seconds a client may take to send its request head
CONNECT_TIMEOUT = 15  # Seconds per upstream address
LINGER_TIMEOUT = 30  # Seconds a half-closed tunnel may stay open
LOG_ROTATE = 4 * 1024 * 1024
HOP_BY_HOP = frozenset(
    {
        "connection",
        "keep-alive",
        "proxy-authenticate",
        "proxy-authorization",
        "proxy-connection",
        "te",
        "trailer",
        "upgrade",
    }
)
LABEL = re.compile(r"[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
TOKEN_CHARS = re.compile(r"[!#$%&'*+.^_`|~0-9A-Za-z-]+")  # RFC 9110 header name
NAT64 = ipaddress.ip_network("64:ff9b::/96")


class Denied(Exception):
    pass


def is_hostname(name: str) -> bool:
    return len(name) <= 253 and all(LABEL.fullmatch(label) for label in name.split("."))


def parse_ports(spec: str) -> tuple[int, int]:
    if spec == "*":
        return 1, 65535
    first, _, last = spec.partition("-")
    if not first.isdigit() or not (last or first).isdigit():
        raise ValueError(f"invalid port: {spec}")
    low, high = int(first), int(last or first)
    if not 1 <= low <= high <= 65535:
        raise ValueError(f"invalid port range: {spec}")
    return low, high


def parse_allow(entry: str) -> tuple[str, int, int]:
    name, _, ports = entry.lower().partition(":")
    name = name.removesuffix(".")
    low, high = parse_ports(ports) if ports else (443, 443)
    if name != "*" and not is_hostname(name.removeprefix("*.")):
        raise ValueError(f"invalid host name pattern: {entry}")
    return name, low, high


def parse_routes(text: str) -> dict[str, dict]:
    routes = {}
    for index, line in enumerate(text.splitlines()):
        upstream, header, prefix = line.split("\t")
        url = urllib.parse.urlsplit(upstream)
        if (
            url.scheme not in ("http", "https")
            or not url.hostname
            or url.query
            or url.fragment
        ):
            raise ValueError(f"invalid route upstream: {upstream}")
        if not TOKEN_CHARS.fullmatch(header):
            raise ValueError(f"invalid route header: {header}")
        key = os.environ.get(f"EGRESS_KEY_{index}", "")
        if not key or any(c in key + prefix for c in "\r\n\0"):
            raise ValueError(f"missing or invalid key for route {index}")
        routes[str(index)] = {
            "tls": url.scheme == "https",
            "host": url.hostname,
            "port": url.port or (443 if url.scheme == "https" else 80),
            "netloc": url.netloc.rpartition("@")[2],
            "path": url.path.rstrip("/"),
            "header": header,
            "value": prefix + key,
        }
    return routes


ALLOW = [parse_allow(e) for e in os.environ.get("EGRESS_ALLOW", "").split() if e]
ROUTES = parse_routes(os.environ.get("EGRESS_ROUTES", ""))
SESSION_LABEL = os.environ.get("EGRESS_LABEL", "agent")
TOKEN = secrets.token_hex(16)
denied: dict[tuple[str, str], int] = {}
connections = 0


def open_log():
    path = os.environ.get("EGRESS_LOG")
    if not path:
        return None
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    try:
        if os.path.getsize(path) > LOG_ROTATE:
            os.replace(path, path + ".old")
    except FileNotFoundError:
        pass
    return open(
        path,
        "a",
        buffering=1,
        encoding="utf-8",
        opener=lambda p, f: os.open(p, f, 0o600),
    )


LOG = open_log()


def log(action: str, target: str, detail: str = "") -> None:
    if LOG:
        stamp = time.strftime("%Y-%m-%dT%H:%M:%S")
        LOG.write(f"{stamp} {SESSION_LABEL} {action} {target} {detail}".rstrip() + "\n")


def deny(target: str, reason: str) -> None:
    denied[(target, reason)] = denied.get((target, reason), 0) + 1
    log("DENY", target, reason)
    raise Denied(f"agent sandbox: egress to {target} denied ({reason})")


def allowed(host: str, port: int, literal: bool) -> bool:
    for name, low, high in ALLOW:
        if not low <= port <= high:
            continue
        if name == "*" or (
            not literal
            and (host == name or (name.startswith("*.") and host.endswith(name[1:])))
        ):
            return True
    return False


def is_public(ip) -> bool:
    if ip.version == 6:
        if ip.ipv4_mapped:
            ip = ip.ipv4_mapped
        elif ip in NAT64:  # Translated to the IPv4 address it embeds
            ip = ipaddress.IPv4Address(int(ip) & 0xFFFFFFFF)
    return ip.is_global and not ip.is_multicast


def split_target(target: str) -> tuple[str, int, bool]:
    """Parse a CONNECT authority (NAME:PORT, IPv4:PORT or [IPv6]:PORT) into a normalized host, port & IP flag."""
    host, sep, port = target.rpartition(":")
    if not sep or not port.isdigit() or not 1 <= int(port) <= 65535:
        raise Denied(f"agent sandbox: invalid CONNECT target {target}")
    if host.startswith("[") and host.endswith("]"):
        host = host[1:-1]
    try:
        return str(ipaddress.ip_address(host)), int(port), True
    except ValueError:
        pass
    host = host.lower().removesuffix(".")
    if not is_hostname(host):
        raise Denied(f"agent sandbox: invalid CONNECT target {target}")
    return host, int(port), False


async def resolve_public(host: str, port: int) -> list[str]:
    try:
        infos = await asyncio.get_running_loop().getaddrinfo(
            host, port, type=socket.SOCK_STREAM
        )
    except OSError:
        return []
    addresses = []
    for _, _, _, _, sockaddr in infos:
        address = sockaddr[0]
        if address not in addresses and is_public(
            ipaddress.ip_address(address.partition("%")[0])
        ):
            addresses.append(address)
    return addresses


async def open_any(addresses: list[str], port: int):
    error = None
    for address in addresses:
        try:
            return await asyncio.wait_for(
                asyncio.open_connection(address, port, limit=MAX_HEAD), CONNECT_TIMEOUT
            )
        except (OSError, TimeoutError) as e:
            error = e
    raise ConnectionError(error)


async def respond(writer, status: str, text: str) -> None:
    body = (text + "\n").encode()
    writer.write(
        f"HTTP/1.1 {status}\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {len(body)}\r\n"
        "Connection: close\r\n\r\n".encode()
        + body
    )
    await writer.drain()


async def pump(reader, writer) -> None:
    try:
        while data := await reader.read(CHUNK):
            writer.write(data)
            await writer.drain()
        if writer.can_write_eof():
            writer.write_eof()
    except (OSError, RuntimeError):
        pass


async def splice(client_reader, client_writer, up_reader, up_writer) -> None:
    tasks = {
        asyncio.create_task(pump(client_reader, up_writer)),
        asyncio.create_task(pump(up_reader, client_writer)),
    }
    _, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    if pending:
        await asyncio.wait(pending, timeout=LINGER_TIMEOUT)
    for task in tasks:
        task.cancel()
    up_writer.close()


def parse_head(head: bytes) -> tuple[list[str], list[tuple[str, str]]]:
    lines = head.removesuffix(b"\r\n\r\n").split(b"\r\n")
    if any(b"\r" in line or b"\n" in line or b"\0" in line for line in lines):
        raise Denied("agent sandbox: malformed request head")
    first = lines[0].decode("latin-1").split(" ")
    headers = []
    for line in lines[1:]:
        name, sep, value = line.decode("latin-1").partition(":")
        if not sep or not TOKEN_CHARS.fullmatch(name):
            raise Denied("agent sandbox: malformed header")
        headers.append((name, value.strip()))
    return first, headers


async def tunnel(target: str, reader, writer) -> None:
    host, port, literal = split_target(target)
    shown = f"[{host}]:{port}" if ":" in host else f"{host}:{port}"
    if not allowed(host, port, literal):
        deny(shown, "not allowed")
    addresses = [host] if literal and is_public(ipaddress.ip_address(host)) else []
    if not literal:
        addresses = await resolve_public(host, port)
    if not addresses:
        deny(shown, "no public address")
    try:
        up_reader, up_writer = await open_any(addresses, port)
    except ConnectionError as e:
        log("FAIL", shown, str(e))
        await respond(writer, "502 Bad Gateway", f"agent sandbox: cannot reach {shown}")
        return
    log("ALLOW", shown, up_writer.get_extra_info("peername")[0])
    writer.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
    await writer.drain()
    await splice(reader, writer, up_reader, up_writer)


async def forward(
    method: str, target: str, version: str, headers, reader, writer
) -> None:
    name, _, rest = target.removeprefix(f"/{TOKEN}/").partition("/")
    route = ROUTES.get(name)
    if route is None:
        await respond(
            writer, "404 Not Found", "agent sandbox: unknown credential route"
        )
        return
    dropped = HOP_BY_HOP | {"host", route["header"].lower()}
    lines = [f"{method} {route['path']}/{rest} {version}", f"Host: {route['netloc']}"]
    lines += [f"{k}: {v}" for k, v in headers if k.lower() not in dropped]
    lines += [
        f"{route['header']}: {route['value']}",
        "Connection: close",
    ]  # One request per connection
    try:
        up_reader, up_writer = await asyncio.wait_for(
            asyncio.open_connection(
                route["host"],
                route["port"],
                limit=MAX_HEAD,
                ssl=TLS if route["tls"] else None,
                server_hostname=route["host"] if route["tls"] else None,
            ),
            CONNECT_TIMEOUT,
        )
    except (OSError, TimeoutError) as e:
        log("FAIL", f"route {name}", str(e))
        await respond(
            writer,
            "502 Bad Gateway",
            "agent sandbox: cannot reach the credential route upstream",
        )
        return
    log(
        "ROUTE",
        f"route {name}",
        f"{method} {route['netloc']}{route['path']}/{rest.partition('?')[0]}",
    )
    up_writer.write(("\r\n".join(lines) + "\r\n\r\n").encode("latin-1"))
    body = asyncio.create_task(pump(reader, up_writer))
    try:
        # Tell the client the connection closes after the response (1xx interim responses pass unchanged)
        while True:
            head = await up_reader.readuntil(b"\r\n\r\n")
            status = head.split(b" ", 2)[1] if head.count(b" ") >= 1 else b""
            if status.startswith(b"1") and status != b"101":
                writer.write(head)
                continue
            kept = [
                line
                for line in head.removesuffix(b"\r\n\r\n").split(b"\r\n")
                if line.partition(b":")[0].strip().lower()
                not in (b"connection", b"keep-alive")
            ]
            writer.write(b"\r\n".join(kept + [b"Connection: close"]) + b"\r\n\r\n")
            break
        await pump(up_reader, writer)
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, OSError):
        pass
    finally:
        body.cancel()
        up_writer.close()


async def handle(reader, writer) -> None:
    global connections
    connections += 1
    try:
        if connections > MAX_CONNECTIONS:
            await respond(
                writer, "503 Service Unavailable", "agent sandbox: too many connections"
            )
            return
        head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), HEAD_TIMEOUT)
        (method, target, version), headers = parse_head(head)
        if not version.startswith("HTTP/1."):
            raise Denied("agent sandbox: unsupported HTTP version")
        if method == "CONNECT":
            await tunnel(target, reader, writer)
        elif target.startswith(f"/{TOKEN}/"):
            await forward(method, target, version, headers, reader, writer)
        elif target.startswith("http://"):
            host = urllib.parse.urlsplit(target).netloc
            denied[(host, "plain HTTP")] = denied.get((host, "plain HTTP"), 0) + 1
            log("DENY", host, "plain HTTP")
            await respond(
                writer,
                "403 Forbidden",
                "agent sandbox: plain HTTP is not proxied, use HTTPS",
            )
        else:
            await respond(writer, "404 Not Found", "agent sandbox: egress proxy")
    except Denied as e:
        with contextlib.suppress(OSError):
            await respond(writer, "403 Forbidden", str(e))
    except (
        ValueError,
        asyncio.IncompleteReadError,
        asyncio.LimitOverrunError,
        TimeoutError,
        OSError,
    ):
        pass
    finally:
        connections -= 1
        writer.close()


def tls_context() -> ssl.SSLContext:
    cafile = next(
        (
            f
            for f in (os.environ.get(v) for v in ("SSL_CERT_FILE", "NIX_SSL_CERT_FILE"))
            if f and os.path.isfile(f)
        ),
        None,
    )
    return ssl.create_default_context(cafile=cafile)


TLS = tls_context()


async def main() -> None:
    server = await asyncio.start_server(handle, "127.0.0.1", 0, limit=MAX_HEAD)
    port = server.sockets[0].getsockname()[1]
    print(port, TOKEN, flush=True)
    log(
        "START",
        f"127.0.0.1:{port}",
        f"{len(ALLOW)} allowed pattern(s), {len(ROUTES)} credential route(s)",
    )
    await asyncio.get_running_loop().run_in_executor(
        None, sys.stdin.buffer.read
    )  # Until the launcher exits
    server.close()
    for (target, reason), count in sorted(denied.items()):
        print(f"{target}\t{count}\t{reason}", flush=True)


if __name__ == "__main__":
    signal.signal(
        signal.SIGINT, signal.SIG_IGN
    )  # Ctrl-C in the agent's terminal is for the agent
    asyncio.run(main())
    os._exit(0)  # Do not wait for tunnels still open
