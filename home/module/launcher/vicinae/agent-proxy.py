"""Allowlisting proxy between sandboxed coding agents' vicinae-mcp and the Vicinae server socket.

Vicinae hands ACP agents its MCP tools through vicinae-mcp, a stdio helper that relays MCP messages
over the Vicinae IPC socket (Ipc/mcpSend, answered by Ipc/mcpMessage events). That socket has no
per-client authorization (Ipc/launchApp, Ipc/launchCommand, Ipc/deeplink…), and Vicinae's MCP server
runs tools/call without the approval its own chat asks for: some tools reach outside any sandbox
(core_write_config can register an agent command Vicinae then runs, system_open launches apps).

This proxy only forwards Ipc/mcpSend, and inside it only the MCP methods Vicinae implements.
tools/call is passed through for the tools in VICINAE_AGENT_TOOLS alone, and tools/list answers
are filtered to them, so agents never see the others. A blocked call or unknown request is renamed
to an id Vicinae can never register, so Vicinae answers it with an error instead of the agent
waiting forever. Client frames, and the MCP messages inside them, are parsed and re-serialized, so
the server only ever sees exactly what was checked (no parser differentials).

Frames are a native-endian uint32 length followed by a JSON-RPC object.
Started by systemd socket activation (listening socket on fd 3).
"""

import asyncio
import json
import os
import socket
import struct
import sys

ALLOWED_TOOLS = frozenset(
    t for t in os.environ.get("VICINAE_AGENT_TOOLS", "").split(",") if t
)
MCP_REQUESTS = frozenset({"initialize", "ping", "tools/list", "tools/call"})
MCP_NOTIFICATIONS = frozenset({"notifications/initialized", "notifications/cancelled"})
BLOCKED = "(blocked by the agent sandbox)"  # Spaces & parentheses: never a valid Vicinae tool id
MAX_FRAME = 16 * 1024 * 1024  # Bound memory use per frame
MAX_PENDING_LISTS = 1024  # Cap in-flight tools/list requests per connection
MAX_ID_LEN = 256  # Reject oversized JSON-RPC ids in tools/list tracking
HEADER = struct.Struct("=I")
UPSTREAM = os.path.join(os.environ["XDG_RUNTIME_DIR"], "vicinae", "vicinae.sock")
SD_LISTEN_FDS_START = 3


class Rejected(Exception):
    pass


def _no_duplicates(pairs):
    keys = [k for k, _ in pairs]
    if len(keys) != len(set(keys)):
        raise Rejected("duplicate JSON key")
    return dict(pairs)


def _no_constants(name):
    raise Rejected(f"non-standard JSON constant {name}")


def parse_object(text: str) -> dict:
    try:
        msg = json.loads(
            text, object_pairs_hook=_no_duplicates, parse_constant=_no_constants
        )
    except ValueError as e:
        raise Rejected(f"invalid JSON: {e}") from None
    if not isinstance(msg, dict):
        raise Rejected("message is not a JSON object")
    return msg


def encode(msg) -> str:
    return json.dumps(msg, ensure_ascii=True, separators=(",", ":"))


def vet_mcp(text: str, pending_lists: set) -> str | None:
    """Return the canonical MCP message to forward, None to drop it, raise Rejected if malformed."""
    msg = parse_object(text)
    method = msg.get("method")
    if not isinstance(method, str):
        return None  # Responses: Vicinae never sends MCP requests to agents
    if "id" not in msg:
        if method not in MCP_NOTIFICATIONS:
            return None
        out = {"jsonrpc": "2.0", "method": method}
    else:
        out = {"jsonrpc": "2.0", "id": msg["id"], "method": method}
        if method not in MCP_REQUESTS:
            out["method"] = BLOCKED  # Answered with "Method not found"
            return encode(out)
        if method == "tools/list":
            key = encode(msg["id"])
            if len(key) > MAX_ID_LEN:
                raise Rejected("tools/list id too long")
            if len(pending_lists) >= MAX_PENDING_LISTS and key not in pending_lists:
                raise Rejected("too many pending tools/list requests")
            pending_lists.add(key)
        if method == "tools/call":
            params = msg.get("params")
            name = params.get("name") if isinstance(params, dict) else None
            if not isinstance(name, str) or name not in ALLOWED_TOOLS:
                print(f"blocking agent call to Vicinae tool {name!r}", file=sys.stderr)
                out["params"] = {"name": BLOCKED}  # Answered with "Unknown tool"
                return encode(out)
            out["params"] = {"name": name}
            if "arguments" in params:
                out["params"]["arguments"] = params["arguments"]
            return encode(out)
    if "params" in msg:
        out["params"] = msg["params"]
    return encode(out)


def vet_client(payload: bytes, pending_lists: set) -> bytes | None:
    """Return the canonical re-encoding of an allowed client frame, None to drop it, raise Rejected otherwise."""
    try:
        msg = parse_object(payload.decode("utf-8"))
    except UnicodeDecodeError as e:
        raise Rejected(f"invalid UTF-8: {e}") from None
    if msg.get("method") != "Ipc/mcpSend" or not set(msg) <= {
        "jsonrpc",
        "id",
        "method",
        "params",
    }:
        raise Rejected(f"method {msg.get('method')!r} not allowed")
    params = msg.get("params")
    if (
        not isinstance(params, dict)
        or set(params) != {"message"}
        or not isinstance(params["message"], str)
    ):
        raise Rejected("malformed Ipc/mcpSend")
    if not isinstance(msg.get("id"), int) or isinstance(msg["id"], bool):
        raise Rejected("Ipc/mcpSend without integer id")
    message = vet_mcp(params["message"], pending_lists)
    if message is None:
        return None
    out = {
        "jsonrpc": "2.0",
        "id": msg["id"],
        "method": "Ipc/mcpSend",
        "params": {"message": message},
    }
    return encode(out).encode("ascii")


def allowed_tool(tool) -> bool:
    return (
        isinstance(tool, dict)
        and isinstance(tool.get("name"), str)
        and tool["name"] in ALLOWED_TOOLS
    )


def filter_server(payload: bytes, pending_lists: set) -> bytes:
    """Strip disallowed tools from tools/list answers relayed in Ipc/mcpMessage events."""
    try:
        msg = json.loads(payload)
        if msg.get("method") != "Ipc/mcpMessage":
            return payload
        inner = json.loads(msg["params"]["message"])
        key = encode(inner.get("id"))
        if "id" not in inner or key not in pending_lists:
            return payload
    except (ValueError, KeyError, TypeError, AttributeError):
        return payload
    pending_lists.discard(key)
    result = inner.get("result")
    if isinstance(result, dict) and isinstance(result.get("tools"), list):
        result["tools"] = [t for t in result["tools"] if allowed_tool(t)]
        msg["params"]["message"] = encode(inner)
        return encode(msg).encode("ascii")
    return payload


async def read_frame(reader: asyncio.StreamReader) -> bytes:
    (length,) = HEADER.unpack(await reader.readexactly(HEADER.size))
    if length > MAX_FRAME:
        raise Rejected(f"frame of {length} bytes is too large")
    return await reader.readexactly(length)


async def client_to_server(reader, writer, pending_lists):
    while True:
        frame = vet_client(await read_frame(reader), pending_lists)
        if frame is None:
            continue
        writer.write(HEADER.pack(len(frame)) + frame)
        await writer.drain()


async def server_to_client(reader, writer, pending_lists):
    while True:
        frame = filter_server(await read_frame(reader), pending_lists)
        writer.write(HEADER.pack(len(frame)) + frame)
        await writer.drain()


async def handle(client_reader, client_writer):
    try:
        server_reader, server_writer = await asyncio.open_unix_connection(UPSTREAM)
    except OSError as e:
        print(f"cannot reach Vicinae at {UPSTREAM}: {e}", file=sys.stderr)
        client_writer.close()
        return
    pending_lists = (
        set()
    )  # Canonical ids of this connection's tools/list requests awaiting an answer
    tasks = [
        asyncio.ensure_future(
            client_to_server(client_reader, server_writer, pending_lists)
        ),
        asyncio.ensure_future(
            server_to_client(server_reader, client_writer, pending_lists)
        ),
    ]
    done, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    for task in pending:
        task.cancel()
    await asyncio.gather(*pending, return_exceptions=True)
    for task in done:
        exc = task.exception()
        if isinstance(exc, Rejected):
            print(f"dropping agent connection: {exc}", file=sys.stderr)
    for writer in (client_writer, server_writer):
        writer.close()


async def main():
    if (
        os.environ.get("LISTEN_PID") != str(os.getpid())
        or os.environ.get("LISTEN_FDS") != "1"
    ):
        sys.exit("expected exactly one socket from systemd socket activation")
    listener = socket.socket(fileno=SD_LISTEN_FDS_START)
    server = await asyncio.start_unix_server(handle, sock=listener)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
