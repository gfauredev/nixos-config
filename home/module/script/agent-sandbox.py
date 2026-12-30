"""Hardened Bubblewrap + pasta launcher for AI coding agents (see mkAgent in ../sandbox.nix).

Usage: agent-sandbox CONFIG.json [ARGS...], CONFIG being written by mkAgent. Users may extend it per launch with
AGENT_ALLOW, AGENT_ALLOW_ENV & AGENT_LIMITS ("none" disables limits), override the exposed ports with
AGENT_EXPOSE_PORTS, make the agent's configuration writable with AGENT_WRITABLE_CONFIG=1, and let it create user
namespaces (sandboxes of Chromium…) with AGENT_USERNS=1.
"""

import contextlib
import ipaddress
import json
import os
import pwd
import re
import select
import signal
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

PLACEHOLDER_KEY = "sandbox-egress-proxy-adds-the-real-key"
PRUNED_DIRS = {"node_modules", "target", "__pycache__"}  # Too big to search
NIX_ENV_FILE = re.compile(r".*\.nix|flake\.lock|devenv\..*|devshell\.toml", re.DOTALL)
ENV_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
PASSED_ENV = [
    "PATH",
    "USER",
    "LOGNAME",
    "TERM",
    "COLORTERM",
    "LANG",
    "LC_ALL",
    "LC_CTYPE",
    "LC_MESSAGES",
    "LC_TIME",
    "LC_NUMERIC",
    "LC_COLLATE",
    "EDITOR",
    "VISUAL",
    "NO_COLOR",
    "FORCE_COLOR",
]

# Run in pasta's user & network namespaces: apply the egress rules before bwrap drops all capabilities (fail-closed).
# The environment comes in a private file (pasta closes inherited descriptors), opened as fd 3 then deleted.
# bwrap starts with an empty environment: it stays PID 1 in the sandbox, where the agent can read its original one
# in /proc/1/environ (--clearenv only clears the child's), so it must never hold the launcher's
IN_NAMESPACE = """
printf "%s\\n" "$3" | "$1" -f -
exec 3<"$4"
"$5" "$4"
bwrap=$2 env=$6
shift 6
exec "$env" -i "$bwrap" "$@"
"""


class Refused(Exception):
    def __init__(self, message: str, code: int = 2):
        super().__init__(message)
        self.code = code


def words(text: str) -> list[str]:
    return text.replace(",", " ").split()


def parse_port(text: str, source: str) -> int:
    if not re.fullmatch(r"[0-9]+", text):
        raise Refused(f"invalid port in {source}: {text}")
    if not 1 <= int(text) <= 65535:
        raise Refused(f"port out of range (1-65535) in {source}: {text}")
    return int(text)


def parse_ports(text: str, source: str) -> tuple[int, int]:
    first, _, last = text.partition("-")
    low, high = parse_port(first, source), parse_port(last or first, source)
    if low > high:
        raise Refused(f"invalid port range in {source}: {text}")
    return low, high


class Network:
    """What the sandbox may reach: nothing else is.

    - PORT, localhost:PORT, 127.0.0.1:PORT or [::1]:PORT: host loopback port, forwarded into the sandbox's localhost
    - IPv4[/PREFIX][:PORT[-PORT]] or [IPv6[/PREFIX]]:PORT[-PORT] (or a bare IPv6[/PREFIX]): direct connections, LAN
      or internet, every port unless limited (TCP & UDP)
    - NAME, *.NAME (its subdomains) or * (any host), port 443 unless :PORT[-PORT] or :* given: HTTPS (CONNECT)
      through the egress proxy, to public addresses only
    """

    LOOPBACK = re.compile(r"(?:localhost|127\.[0-9]+\.[0-9]+\.[0-9]+|\[::1\]):([0-9]+)")
    IPV4 = re.compile(
        r"((?:[0-9]{1,3}\.){3}[0-9]{1,3}(?:/[0-9]{1,2})?)(?::([0-9]+(?:-[0-9]+)?))?"
    )
    IPV6_PORTS = re.compile(r"\[([0-9a-fA-F:]+(?:/[0-9]{1,3})?)\]:([0-9]+(?:-[0-9]+)?)")
    IPV6 = re.compile(r"([0-9a-fA-F]*:[0-9a-fA-F]*:[0-9a-fA-F:]*(?:/[0-9]{1,3})?)()")
    NAME = re.compile(
        r"(\*|(?:\*\.)?[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)(?::([0-9]+(?:-[0-9]+)?|\*))?"
    )

    def __init__(self, denied_ports: list[int]):
        self.denied_ports = denied_ports
        self.host_ports: list[int] = []
        self.rules: list[str] = []
        self.direct: list[str] = []
        self.names: list[str] = []

    def allow(self, entry: str, source: str) -> None:
        if re.fullmatch(r"[0-9]+", entry):
            return self.allow_host_port(entry, source)
        if match := self.LOOPBACK.fullmatch(entry):
            return self.allow_host_port(match[1], source)
        if (
            match := self.IPV4.fullmatch(entry)
            or self.IPV6_PORTS.fullmatch(entry)
            or self.IPV6.fullmatch(entry)
        ):
            return self.allow_direct(entry, match[1], match[2], source)
        if match := self.NAME.fullmatch(entry):
            if match[1].lower() == "localhost":
                raise Refused(
                    f"localhost needs a port in {source} (e.g. localhost:5432): {entry}"
                )
            if match[2] and match[2] != "*":
                parse_ports(match[2], source)
            self.names.append(entry)
            return None
        raise self.invalid(entry, source)

    def allow_host_port(self, text: str, source: str) -> None:
        port = parse_port(text, source)
        if port in self.denied_ports:
            raise Refused(
                f"port {port} is a browser-only host service (Syncthing/ActivityWatch/LanguageTool), refusing"
            )
        if port not in self.host_ports:  # pasta refuses overlapping rules
            self.host_ports.append(port)

    def allow_direct(
        self, entry: str, network: str, ports: str | None, source: str
    ) -> None:
        try:
            version = ipaddress.ip_network(network, strict=False).version
        except ValueError:
            raise self.invalid(entry, source) from None
        rule = f"{'ip' if version == 4 else 'ip6'} daddr {network}"
        if ports:
            low, high = parse_ports(ports, source)
            rule += f" meta l4proto {{ tcp, udp }} th dport {low if low == high else f'{low}-{high}'}"
        self.rules.append(f"{rule} accept")
        self.direct.append(network)

    @staticmethod
    def invalid(entry: str, source: str) -> Refused:
        return Refused(
            f"invalid entry in {source} (expected PORT, IP[/PREFIX][:PORT[-PORT]], [IPv6[/PREFIX]]:PORT[-PORT] "
            f"or [*.]NAME[:PORT[-PORT]]): {entry}"
        )

    def nftables(self) -> str:
        """Reject everything leaving the sandbox (DNS included: the proxy resolves names) but loopback, where allowed
        host ports & the proxy are forwarded, and the allowed direct destinations."""
        rules = [
            "type filter hook output priority filter; policy accept;",
            'oifname "lo" accept',
            "ct state established,related accept",
            "meta l4proto icmpv6 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept",
            *self.rules,
            "reject with icmpx type admin-prohibited",
        ]
        return (
            "table inet agent-egress {\n  chain output {\n"
            + "".join(f"    {r}\n" for r in rules)
            + "  }\n}"
        )

    def exposed(self, ports: str) -> list[str]:
        """pasta options making servers the agent starts on these ports reachable on the host's loopback only, each
        while bound (pasta scans every second). Browser-only host service ports are excluded (never squatted)."""
        if ports in ("", "none"):
            return ["-t", "none"]
        if "-" not in ports:
            raise Refused(
                f"invalid exposed port range (expected FIRST-LAST or none): {ports}"
            )
        low, high = parse_ports(ports, "exposed ports")
        spec = f"{low}-{high}" + "".join(
            f",~{port}" for port in self.denied_ports if low <= port <= high
        )
        # --host-lo-to-ns-lo: host loopback connections reach the sandbox's loopback, where dev servers usually listen
        return ["--host-lo-to-ns-lo", "-t", f"%lo/{spec},auto"]


class EgressProxy:
    """Session of agent-egress-proxy.py, the sandbox's only way to the internet. Exits once its stdin is closed."""

    def __init__(
        self,
        exe: str,
        names: list[str],
        routes: list[dict],
        keys: list[str],
        label: str,
        log: Path,
    ):
        self.log = log
        self.errors = tempfile.TemporaryFile()
        lines = [
            f"{route['upstream']}\t{route['header']}\t{route['prefix']}\n"
            for route in routes
        ]
        self.process = subprocess.Popen(
            [exe],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=self.errors,
            env={
                **os.environ,
                **{f"EGRESS_KEY_{i}": key for i, key in enumerate(keys)},
                "EGRESS_ALLOW": "".join(f"{name}\n" for name in names),
                "EGRESS_ROUTES": "".join(lines),
                "EGRESS_LOG": str(log),
                "EGRESS_LABEL": label,
            },
        )
        stdout = self.process.stdout
        assert stdout
        ready, _, _ = select.select([stdout], [], [], 10)
        greeting = stdout.readline().decode().split() if ready else []
        if len(greeting) != 2:
            self.process.kill()
            raise Refused(f"egress proxy failed to start:\n{self.read_errors()}")
        self.port, self.token = int(greeting[0]), greeting[1]
        self.url = f"http://127.0.0.1:{self.port}"

    def read_errors(self) -> str:
        self.errors.seek(0)
        return self.errors.read().decode(errors="replace").strip()

    def stop(self, prog: str) -> None:
        try:
            output, _ = self.process.communicate(
                timeout=5
            )  # Lists the destinations it denied
        except subprocess.TimeoutExpired:
            self.process.kill()
            output, _ = self.process.communicate()
        denials = [
            line.split("\t")
            for line in output.decode(errors="replace").splitlines()
            if line.count("\t") == 2
        ]
        if denials:
            listed = "".join(
                f"\n  {target} ({reason}, {count}×)"
                for target, count, reason in denials
            )
            notice(
                f"\nNOTE ({prog}): egress denied this session (allow per launch with AGENT_ALLOW, per project with "
                f'sandbox.agentProjects."<dir>".allow, log in {self.log}):{listed}'
            )
        if errors := self.read_errors():
            notice(f"\nWARN ({prog}): egress proxy errors:\n{errors}")


def notice(message: str) -> None:
    print(message.encode(errors="backslashreplace").decode(), file=sys.stderr)


def walk(top: Path):
    """Entries below a directory, without entering the hidden & pruned ones."""
    pending = [top]
    while pending:
        try:
            entries = sorted(os.scandir(pending.pop()), key=lambda e: e.name)
        except OSError:
            continue
        for entry in entries:
            is_dir = entry.is_dir(follow_symlinks=False)
            if is_dir and entry.name in PRUNED_DIRS:
                continue
            yield Path(entry.path), is_dir
            if is_dir and not entry.name.startswith("."):
                pending.append(Path(entry.path))


def hidden_entries(top: Path) -> list[Path]:
    return [path for path, _ in walk(top) if path.name.startswith(".")]


def shadow_git(git: Path, empty_dir: str) -> list[str]:
    """Mount a .git directory read-only, with its hooks & configuration shadowed (submodules & worktrees included)."""
    binds = ["--ro-bind", str(git), str(git)]
    candidates = [git / "hooks", git / "config", git / "config.worktree"]
    for directory in (git / "modules", git / "worktrees"):
        if not directory.is_symlink():
            for parent, dirs, files in os.walk(directory):
                candidates += [Path(parent, name) for name in sorted(dirs + files)]
    for path in candidates:
        if path.is_symlink():
            continue
        if path.name == "hooks" and path.is_dir():
            binds += ["--ro-bind", empty_dir, str(path)]
        elif path.name in ("config", "config.worktree") and path.is_file():
            binds += ["--ro-bind", "/dev/null", str(path)]
    return binds


def shadow(path: Path, empty_dir: str) -> list[str]:
    mode = path.lstat().st_mode
    if stat.S_ISDIR(mode):
        return ["--ro-bind", empty_dir, str(path)]
    if stat.S_ISREG(mode) or stat.S_ISSOCK(mode) or stat.S_ISFIFO(mode):
        return ["--ro-bind", "/dev/null", str(path)]
    return []


def shadow_hidden(top: Path, entries: list[Path], empty_dir: str) -> list[str]:
    """Hide every hidden entry of the workspace, and what the hidden symlinks point to in it, but .git (read-only)."""
    binds, targets, shadowed = [], set(), set()
    for entry in entries:
        if entry.is_symlink():
            target = Path(os.path.realpath(entry))
            if target.is_relative_to(top) and target != top and target.exists():
                targets.add(target)
        elif entry.name == ".git" and entry.is_dir():
            binds += shadow_git(entry, empty_dir)
        else:
            binds += shadow(entry, empty_dir)
            shadowed.add(entry)
    for target in sorted(targets):
        # Below a shadowed directory, it is already out of sight, and nothing can be mounted there
        if shadowed.isdisjoint([target, *target.parents]):
            binds += shadow(target, empty_dir)
            shadowed.add(target)
    return binds


class Launcher:
    def __init__(self, config: dict):
        self.config = config
        self.prog = config["prog"]
        self.uid, self.gid = os.getuid(), os.getgid()
        self.home = Path(os.path.realpath(os.environ["HOME"], strict=True))
        self.cwd = Path(os.path.realpath(os.getcwd(), strict=True))
        self.bases = {"home": str(self.home)}
        for base, name, default in (
            ("xdgConfig", "XDG_CONFIG_HOME", ".config"),
            ("xdgData", "XDG_DATA_HOME", ".local/share"),
            ("xdgState", "XDG_STATE_HOME", ".local/state"),
            ("xdgCache", "XDG_CACHE_HOME", ".cache"),
        ):
            self.bases[base] = os.environ.get(name) or f"{self.home}/{default}"
        self.runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{self.uid}"

    def path_of(self, entry: dict) -> Path:
        return Path(self.bases[entry["base"]], entry["path"])

    def work_dir_sockets(self) -> list[dict] | None:
        """Sockets of the work directory we are in: exactly one of those listed, never below. None if elsewhere."""
        matching = [
            e
            for e in self.config["workDirs"]
            if str(self.cwd) == os.path.realpath(self.path_of(e))
        ]
        return (
            [socket for entry in matching for socket in entry["sockets"]]
            if matching
            else None
        )

    def check_location(self) -> None:
        below_home = (
            self.cwd.relative_to(self.home).parts
            if self.cwd.is_relative_to(self.home)
            else ()
        )
        if len(below_home) < 2:
            raise Refused(
                f"refusing to run in {self.cwd} (must be at least two levels below {self.home}, e.g. ~/author/project)",
                1,
            )
        if any(part.startswith(".") for part in below_home):
            raise Refused(f"refusing to run inside a hidden directory ({self.cwd})", 1)

    def network(self) -> tuple[Network, str]:
        """Allowances of the configuration, the projects containing the current directory & AGENT_ALLOW."""
        network = Network(self.config["deniedPorts"])
        for entry in self.config["allow"]:
            network.allow(entry, "sandbox.agentAllow or mkAgent allow")
        expose = self.config["exposePorts"]
        for project in self.config[
            "projects"
        ]:  # Sorted by path: the deepest one sets exposePorts
            if self.cwd.is_relative_to(os.path.realpath(self.home / project["path"])):
                for entry in project["allow"]:
                    network.allow(entry, f'sandbox.agentProjects."{project["path"]}"')
                expose = project["exposePorts"] or expose
        for entry in words(os.environ.get("AGENT_ALLOW", "")):
            network.allow(entry, "AGENT_ALLOW")
        return network, os.environ.get("AGENT_EXPOSE_PORTS", expose)

    def scope(self) -> list[str]:
        """Command running the sandbox in a transient systemd user scope with resource limits (memory, tasks, CPU)."""
        extra = os.environ.get("AGENT_LIMITS", "")
        if extra == "none":
            return []
        limits = [
            f"{name}={value}" for name, value in self.config["limits"].items()
        ] + words(extra)
        if not limits:
            return []
        for limit in limits:
            if not re.fullmatch(r"[A-Za-z]+=\S+", limit):
                raise Refused(
                    f"invalid resource limit (expected PROPERTY=VALUE): {limit}"
                )
        bus = Path(self.runtime_dir, "bus")
        if not bus.is_socket():
            notice(
                f"{self.prog}: no systemd user session bus, running without resource limits "
                "(AGENT_LIMITS=none hides this)"
            )
            return []
        return [
            self.config["tools"]["systemdRun"], "--user", "--scope", "--quiet", "--collect",
            "--unit", f"agent-{self.prog}-{os.getpid()}", "--description", f"{self.prog} coding agent sandbox",
            *(arg for limit in limits for arg in ("--property", limit)),
            "--",
        ]  # fmt: skip

    def base_binds(self) -> list[str]:
        tools, config_home = self.config["tools"], self.bases["xdgConfig"]
        user = os.environ.get("USER") or pwd.getpwuid(self.uid).pw_name
        optional = [
            "/run/current-system/sw/bin",
            f"{self.home}/.nix-profile/bin",
            f"/etc/profiles/per-user/{user}/bin",
            "/etc/static/ssl", "/etc/static/localtime", "/etc/static/zoneinfo", "/etc/static/nsswitch.conf",
            "/etc/ssl/certs", "/etc/hosts", "/etc/passwd", "/etc/group", "/etc/nsswitch.conf", "/etc/localtime",
            "/etc/zoneinfo",
            "/run/current-system/sw/lib/locale",
            f"{config_home}/git/config",  # Never credential files
            f"{config_home}/git/ignore",
        ]  # fmt: skip
        # In a user namespace of its own, the agent would have every capability over the network stack, thus reach far more
        # of the kernel's attack surface (traffic schedulers, nftables…)
        userns = os.environ.get("AGENT_USERNS") == "1" or self.config["userNamespaces"]
        return [
            *([] if userns else ["--disable-userns"]),
            "--unshare-user", "--uid", str(self.uid), "--gid", str(self.gid), "--cap-drop", "ALL",
            "--unshare-ipc", "--unshare-pid", "--unshare-uts", "--unshare-cgroup-try",
            "--die-with-parent", "--new-session", "--clearenv",
            "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp",
            "--ro-bind", "/nix/store", "/nix/store",
            "--ro-bind", tools["dash"], "/bin/sh",
            "--ro-bind", tools["env"], "/usr/bin/env",
            "--ro-bind", self.config["resolvConf"], "/etc/resolv.conf",
            *(arg for path in optional for arg in ("--ro-bind-try", path, path)),
            "--bind", str(self.cwd), str(self.cwd), "--chdir", str(self.cwd),
        ]  # fmt: skip

    def state_binds(self) -> list[str]:
        """The agent's own state, created when missing. Its configuration that runs code or steers it (readOnlyPaths) is
        read-only (a mount point can't be written, renamed nor deleted), and created too so the agent can't do it."""
        binds = []
        for entry in self.config["stateDirs"]:
            path = self.path_of(entry)
            path.mkdir(parents=True, exist_ok=True)
            binds += ["--bind", str(path), str(path)]
        for entry in self.config["stateFiles"]:
            path = self.path_of(entry)
            path.parent.mkdir(parents=True, exist_ok=True)
            if not path.exists():
                path.touch(0o600)
                path.write_text(entry["defaultContent"])
            binds += ["--bind", str(path), str(path)]
        if os.environ.get("AGENT_WRITABLE_CONFIG") == "1":
            notice(
                f"{self.prog}: AGENT_WRITABLE_CONFIG=1, its configuration (hooks, plugins, MCP servers…) is writable "
                "this session"
            )
            return binds
        for entry in self.config["readOnlyPaths"]:
            path = self.path_of(entry)
            if path.is_symlink():  # The mount would land on its target, leaving the link itself replaceable
                raise Refused(
                    f"{path} is a symlink, which the agent could replace: make it a file or directory"
                )
            if not path.exists():
                path.parent.mkdir(parents=True, exist_ok=True)
                if entry["dir"]:
                    path.mkdir()
                else:
                    path.write_text(entry["defaultContent"])
            binds += ["--ro-bind", str(path), str(path)]
        return binds

    def environment(
        self,
        sockets: list[dict] | None,
        network: Network,
        proxy: EgressProxy | None,
        routes: list[dict],
    ):
        """Environment of the agent, from an allowlist (direnv, .env & shell secrets stay out)."""
        env = {
            "HOME": str(self.home),
            "XDG_CONFIG_HOME": self.bases["xdgConfig"],
            "XDG_DATA_HOME": self.bases["xdgData"],
            "XDG_STATE_HOME": self.bases["xdgState"],
            "XDG_CACHE_HOME": self.bases["xdgCache"],
            "SSL_CERT_FILE": "/etc/ssl/certs/ca-bundle.crt",
            "NIX_SSL_CERT_FILE": "/etc/ssl/certs/ca-bundle.crt",
            "GIT_OPTIONAL_LOCKS": "0",
        }
        if sockets:
            env["XDG_RUNTIME_DIR"] = self.runtime_dir
        routed = {name for route in routes for name in (route["key"], route["baseUrl"])}
        for name in [
            *PASSED_ENV,
            *self.config["allowedEnvVars"],
            *words(os.environ.get("AGENT_ALLOW_ENV", "")),
        ]:
            if not ENV_NAME.fullmatch(name):
                raise Refused(f"invalid AGENT_ALLOW_ENV name: {name}")
            if name in os.environ and name not in routed:
                env[name] = os.environ[name]
        env |= self.config["extraEnv"]
        if proxy:
            for name in ("HTTPS_PROXY", "HTTP_PROXY"):
                env[name] = env[name.lower()] = proxy.url
            env["NO_PROXY"] = env["no_proxy"] = ",".join(
                ["localhost", "127.0.0.1", "::1", *network.direct]
            )
            env["NODE_USE_ENV_PROXY"] = "1"  # Node.js >= 24 built-in fetch & http
            for index, route in enumerate(routes):
                env[route["key"]] = PLACEHOLDER_KEY
                env[route["baseUrl"]] = f"{proxy.url}/{proxy.token}/{index}"
        return env

    def credential_routes(self) -> tuple[list[dict], list[str]]:
        """Credentials whose key is set on the host: the agent gets a placeholder & the URL of the egress proxy, which
        adds the real key on its way to the upstream (the host's base URL if set)."""
        routes, keys = [], []
        for credential in self.config["credentials"]:
            key = os.environ.get(credential["key"], "")
            if key and key != PLACEHOLDER_KEY:
                upstream = (
                    os.environ.get(credential["baseUrl"]) or credential["upstream"]
                )
                routes.append({**credential, "upstream": upstream})
                keys.append(key)
        return routes, keys

    def private_file(self, env: dict[str, str]) -> str:
        """bwrap options setting the environment, NUL-separated in a private file, never on a command line: those of
        pasta & bwrap are readable by every local user, and this holds API keys & the egress proxy token."""
        directory = (
            self.runtime_dir if os.access(self.runtime_dir, os.W_OK) else None
        )  # tmpfs, else TMPDIR
        fd, path = tempfile.mkstemp(prefix="agent-env.", dir=directory)  # Mode 0600
        with open(fd, "wb") as file:
            file.writelines(
                b"".join(os.fsencode(arg) + b"\0" for arg in ("--setenv", name, value))
                for name, value in env.items()
            )
        return path

    def run(self, args: list[str]) -> int:
        tools = self.config["tools"]
        sockets = self.work_dir_sockets()
        if sockets is None:
            self.check_location()
        network, expose = self.network()
        pasta = [
            tools["pasta"], "--quiet", "--config-net", "--map-host-loopback", "none", "--map-guest-addr", "none",
            "--dns-forward", "169.254.1.1", "-u", "none", "-U", "none", *network.exposed(expose),
            *(arg for port in network.host_ports for arg in ("-T", str(port))),
        ]  # fmt: skip
        scope = self.scope()
        binds = self.base_binds()
        for socket in sockets or []:
            binds += [
                "--ro-bind-try",
                f"{self.runtime_dir}/{socket['source']}",
                f"{self.runtime_dir}/{socket['target']}",
            ]
        binds += self.state_binds()
        hidden = hidden_entries(self.cwd)
        binds += shadow_hidden(self.cwd, hidden, self.config["emptyDir"])

        routes, keys = self.credential_routes()
        proxy = None
        env_file = None
        started = None
        try:
            if network.names or routes:
                label = f"{self.prog}:{re.sub(f'^{re.escape(str(self.home))}', '~', str(self.cwd))}"
                log = Path(self.bases["xdgState"], "agent-sandbox/egress.log")
                proxy = EgressProxy(
                    tools["proxy"], network.names, routes, keys, label, log
                )
                pasta += ["-T", str(proxy.port)]
            elif not network.host_ports:
                pasta += ["-T", "none"]
            env_file = self.private_file(
                self.environment(sockets, network, proxy, routes)
            )
            started = self.stamp()
            return self.wait([
                *scope, *pasta, "--", tools["dash"], "-eu", "-c", IN_NAMESPACE, "agent-sandbox",
                tools["nft"], tools["bwrap"], network.nftables(), env_file, tools["rm"], tools["env"],
                *binds, "--args", "3", "--", self.config["exe"], *args,
            ])  # fmt: skip
        finally:
            if env_file:
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(env_file)
            if started is not None:
                self.review(hidden, started)
            if proxy:
                proxy.stop(self.prog)

    @staticmethod
    def stamp() -> int:
        """Current time of the clock of files, slightly late on the system's one."""
        with tempfile.TemporaryFile() as file:
            return os.fstat(file.fileno()).st_mtime_ns

    @staticmethod
    def wait(command: list[str]) -> int:
        # Ctrl-C is for the agent, which gets it too. A handler rather than SIG_IGN, that the agent would inherit
        signal.signal(signal.SIGINT, lambda *_: None)
        process = subprocess.Popen(command)
        for number in (signal.SIGTERM, signal.SIGHUP):
            signal.signal(number, lambda received, _: process.send_signal(received))
        code = process.wait()
        return code if code >= 0 else 128 - code

    def review(self, hidden: list[Path], started: int) -> None:
        """Warn about what the agent left that would run outside of the sandbox."""
        if created := sorted(set(hidden_entries(self.cwd)) - set(hidden)):
            notice(
                f"\nWARN ({self.prog}): new hidden path(s) created in workspace (inspect before opening in "
                "hx/direnv/git):\n" + "\n".join(map(str, created))
            )
        # direnv trusts only the .envrc content, but `use flake` evaluates flake.nix/devShell shellHook unsandboxed on
        # the next `cd`: revoke every ancestor allow when the agent touched Nix env files (by ctime, that it can't set)
        changed = []
        for path, is_dir in walk(self.cwd):
            if not is_dir and NIX_ENV_FILE.fullmatch(path.name):
                with contextlib.suppress(FileNotFoundError):
                    if path.lstat().st_ctime_ns > started:
                        changed.append(str(path))
        if not changed:
            return
        for directory in [self.cwd, *self.cwd.parents]:
            if directory in (self.home, Path("/")):
                break
            envrc = directory / ".envrc"
            if envrc.is_file():
                subprocess.run(
                    [self.config["tools"]["direnv"], "deny", envrc],
                    stderr=subprocess.DEVNULL,
                    check=False,
                )
                notice(
                    f"\nWARN ({self.prog}): Nix environment file(s) changed, direnv allow revoked for {envrc} (review, "
                    'then run "direnv allow"):\n' + "\n".join(changed)
                )


def main() -> int:
    config = json.loads(Path(sys.argv[1]).read_text())
    for number in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, lambda received, _: sys.exit(128 + received))  # Cleans up
    try:
        return Launcher(config).run(sys.argv[2:])
    except KeyboardInterrupt:  # Before the agent starts
        return 128 + signal.SIGINT
    except Refused as error:
        notice(f"{config['prog']}: {error}")
        return error.code


if __name__ == "__main__":
    sys.exit(main())
