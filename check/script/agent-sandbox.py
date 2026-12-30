"""Unit tests of the coding agents' sandbox launcher, with stubbed pasta, systemd-run, direnv & egress proxy: what would
be mounted, allowed & passed to the agent. Usage: agent-sandbox.py LAUNCHER"""

import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

LAUNCHER = os.path.abspath(sys.argv.pop(1))
STUBS = {
    # Records what it is given, runs $ACTION in place of the agent
    "pasta": """
if "FAIL" in os.environ:
    sys.exit(1)
i = sys.argv.index("--")
rules, env_file, bwrap = sys.argv[i + 8], sys.argv[i + 9], sys.argv[i + 12:]
env = open(env_file).read().split("\\0")[:-1]
record(pasta=sys.argv[1:i], rules=rules, bwrap=bwrap, mode=os.stat(env_file).st_mode & 0o777,
       env=dict(zip(env[1::3], env[2::3])))
os.unlink(env_file)
sys.exit(subprocess.run(["sh", "-c", os.environ.get("ACTION", "true")]).returncode)
""",
    "proxy": """
record(proxy={k: v for k, v in os.environ.items() if k.startswith("EGRESS_")})
print("4242 TOKEN", flush=True)
sys.stdin.read()
print("evil.example:443\\t2\\tnot allowed")
""",
    "systemdRun": """
i = sys.argv.index("--")
record(scope=sys.argv[1:i])
os.execv(sys.argv[i + 1], sys.argv[i + 1:])
""",
    "direnv": "record(direnv=sys.argv[1:])",
}
PRELUDE = f"""#!{sys.executable} -I
import json, os, subprocess, sys
def record(**values):
    with open(os.environ["RECORD"], "a") as file:
        file.write(json.dumps(values) + "\\n")
"""


class Test(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.dir = Path(os.path.realpath(directory.name))
        self.home, self.runtime = self.dir / "home", self.dir / "run"
        self.project = self.home / "author/project"
        self.project.mkdir(parents=True)
        self.runtime.mkdir(mode=0o700)
        tools = {name: str(self.dir / name) for name in STUBS}
        for name, code in STUBS.items():
            Path(tools[name]).write_text(PRELUDE + code)
            Path(tools[name]).chmod(0o755)
        self.config = {
            "prog": "agent",
            "exe": "/agent",
            "emptyDir": "/empty",
            "resolvConf": "/resolv",
            "tools": tools
            | {name: f"/{name}" for name in ("bwrap", "env", "nft", "rm")}
            | {"dash": "/bin/sh"},
            "deniedPorts": [8081],
            "allow": ["github.com"],
            "exposePorts": "8000-8999",
            "allowedEnvVars": ["KEY", "URL", "MODEL"],
            "extraEnv": {},
            "userNamespaces": False,
            "projects": [],
            "credentials": [
                {
                    "key": "KEY",
                    "baseUrl": "URL",
                    "upstream": "https://api",
                    "header": "x-api-key",
                    "prefix": "",
                }
            ],
            "limits": {"TasksMax": 9},
            "stateDirs": [{"base": "home", "path": ".agent"}],
            "stateFiles": [
                {"base": "home", "path": ".agent.json", "defaultContent": "{}\n"}
            ],
            "readOnlyPaths": [
                {
                    "base": "home",
                    "path": ".agent/settings.json",
                    "dir": False,
                    "defaultContent": "{}\n",
                },
                {
                    "base": "home",
                    "path": ".agent/hooks",
                    "dir": True,
                    "defaultContent": "",
                },
            ],
            "workDirs": [
                {
                    "base": "xdgCache",
                    "path": "launcher",
                    "sockets": [{"source": "proxy/s", "target": "app/s"}],
                }
            ],
        }

    def start(self, cwd=None, **env):
        config, self.record = self.dir / "config.json", self.dir / "record"
        config.write_text(json.dumps(self.config))
        self.record.write_text("")
        return subprocess.Popen(
            [sys.executable, "-I", LAUNCHER, config, "--flag", "two words"],
            cwd=cwd or self.project,
            env={
                "HOME": str(self.home), "PATH": os.environ["PATH"], "USER": "user", "LANG": "C.UTF-8",
                "XDG_RUNTIME_DIR": str(self.runtime), "RECORD": str(self.record), "SECRET": "leak", **env,
            },
            stderr=subprocess.PIPE,
            text=True,
        )  # fmt: skip

    def launch(self, code=0, **options):
        process = self.start(**options)
        _, self.errors = process.communicate(timeout=30)
        self.assertEqual(process.returncode, code, self.errors)
        self.assertEqual(
            [p.name for p in self.runtime.iterdir() if p.name != "bus"],
            [],
            "environment file left",
        )
        result = {}
        for line in self.record.read_text().splitlines():
            result |= json.loads(line)
        return result

    def assertMount(self, result, option, source, target):
        args = result["bwrap"]
        self.assertIn(
            [option, str(source), str(target)],
            [args[i : i + 3] for i in range(len(args))],
        )

    def mounted_over(self, result, path):
        """Source of the last mount on a path"""
        args = result["bwrap"]
        binds = [
            args[i + 1]
            for i in range(len(args) - 2)
            if "bind" in args[i] and args[i + 2] == str(path)
        ]
        return binds[-1] if binds else None

    def test_isolation(self):
        result = self.launch()
        for option in (
            "--unshare-user",
            "--unshare-pid",
            "--unshare-ipc",
            "--clearenv",
            "--new-session",
        ):
            self.assertIn(option, result["bwrap"])
        self.assertIn("--cap-drop ALL", " ".join(result["bwrap"]))
        self.assertEqual(
            result["bwrap"][-6:], ["--args", "3", "--", "/agent", "--flag", "two words"]
        )
        self.assertIn("--map-host-loopback none", " ".join(result["pasta"]))
        self.assertTrue(result["rules"].split("\n")[-3].strip().startswith("reject"))
        self.assertMount(result, "--bind", self.project, self.project)
        self.assertIsNone(self.mounted_over(result, self.home))

    def test_user_namespaces(self):
        self.assertIn("--disable-userns", self.launch()["bwrap"])
        self.assertNotIn("--disable-userns", self.launch(AGENT_USERNS="1")["bwrap"])
        self.config["userNamespaces"] = True
        self.assertNotIn("--disable-userns", self.launch()["bwrap"])

    def test_location(self):
        for cwd, code in (
            ("", 1),
            ("author", 1),
            (".hidden/a/b", 1),
            ("a/.b/c", 1),
            (".cache/launcher/sub", 1),
        ):
            (self.home / cwd).mkdir(parents=True, exist_ok=True)
            with self.subTest(cwd):
                self.assertEqual(self.launch(code, cwd=self.home / cwd), {})
        result = self.launch(cwd=self.home / ".cache/launcher")
        self.assertMount(
            result, "--ro-bind-try", self.runtime / "proxy/s", self.runtime / "app/s"
        )
        self.assertIn("XDG_RUNTIME_DIR", result["env"])
        self.assertNotIn("XDG_RUNTIME_DIR", self.launch()["env"])

    def test_environment(self):
        result = self.launch(
            KEY="sk-1234",
            MODEL="m",
            AGENT_ALLOW_ENV="EXTRA,EMPTY",
            EXTRA="a\nb",
            EMPTY="",
        )
        self.assertEqual(result["mode"], 0o600)
        self.assertNotIn("SECRET", result["env"])
        self.assertEqual(
            [result["env"][name] for name in ("MODEL", "EXTRA", "EMPTY")],
            ["m", "a\nb", ""],
        )
        self.assertEqual(result["env"]["URL"], "http://127.0.0.1:4242/TOKEN/0")
        self.assertNotIn("sk-1234", json.dumps({**result, "proxy": None}))
        self.assertEqual(result["proxy"]["EGRESS_KEY_0"], "sk-1234")
        self.assertEqual(result["proxy"]["EGRESS_ROUTES"], "https://api\tx-api-key\t\n")
        self.launch(2, AGENT_ALLOW_ENV="not-a-name")
        self.launch(1, FAIL="1")  # Environment file deleted too

    def test_network(self):
        result = self.launch(
            AGENT_ALLOW="5432,localhost:5432 docs.rs 10.0.0.0/24:80-90 [fd00::5]:22"
        )
        self.assertEqual(result["pasta"].count("5432"), 1)
        self.assertEqual(result["proxy"]["EGRESS_ALLOW"], "github.com\ndocs.rs\n")
        self.assertIn(
            "ip daddr 10.0.0.0/24 meta l4proto { tcp, udp } th dport 80-90 accept",
            result["rules"],
        )
        self.assertIn(
            "ip6 daddr fd00::5 meta l4proto { tcp, udp } th dport 22 accept",
            result["rules"],
        )
        self.assertEqual(
            result["env"]["NO_PROXY"], "localhost,127.0.0.1,::1,10.0.0.0/24,fd00::5"
        )
        self.assertIn("%lo/8000-8999,~8081,auto", result["pasta"])
        for entry in (
            "8081",
            "localhost:8081",
            "localhost",
            "0",
            "70000",
            "10.0.0.0/33",
            "999.1.1.1",
            "http://x",
            "a:9-3",
        ):
            with self.subTest(entry):
                self.assertEqual(self.launch(2, AGENT_ALLOW=entry), {})

    def test_projects(self):
        self.config["projects"] = [
            {"path": "author/project", "allow": ["one.example"], "exposePorts": None},
            {
                "path": "author/project/sub",
                "allow": ["two.example"],
                "exposePorts": "3000-3999",
            },
        ]
        (self.project / "sub").mkdir()
        (self.home / "author/project2").mkdir()
        result = self.launch(cwd=self.project / "sub")
        self.assertEqual(
            result["proxy"]["EGRESS_ALLOW"], "github.com\none.example\ntwo.example\n"
        )
        self.assertIn("%lo/3000-3999,auto", result["pasta"])
        self.assertEqual(
            self.launch(cwd=self.home / "author/project2")["proxy"]["EGRESS_ALLOW"],
            "github.com\n",
        )

    def test_no_network(self):
        self.config["allow"] = []
        result = self.launch()
        self.assertNotIn("proxy", result)
        self.assertEqual(result["pasta"][-2:], ["-T", "none"])

    def test_hidden_files(self):
        project = self.project
        for path in (
            ".git/hooks",
            ".git/modules/sub/hooks",
            ".venv/in",
            "src/.cache",
            "node_modules/.bin",
        ):
            (project / path).mkdir(parents=True)
        for path in (
            ".git/config", ".git/HEAD", ".git/modules/sub/config", ".env", "src/.env", "src/code", "linked",
            "node_modules/.bin/tool", ".venv/in/file",
        ):  # fmt: skip
            (project / path).write_text("")
        for name, target in (
            (".a", "linked"),
            (".b", "node_modules/.bin/tool"),
            (".c", ".venv/in/file"),
            (".d", "/etc"),
        ):
            (project / name).symlink_to(target)
        result = self.launch()
        expected = {
            ".git": str(project / ".git"), ".git/hooks": "/empty", ".git/config": "/dev/null", ".git/HEAD": None,
            ".git/modules/sub/hooks": "/empty", ".git/modules/sub/config": "/dev/null",
            ".env": "/dev/null", "src/.env": "/dev/null", "src/.cache": "/empty", "src/code": None, ".venv": "/empty",
            # Targets of hidden symlinks, but below a shadowed directory
            "linked": "/dev/null", "node_modules/.bin/tool": "/dev/null", ".venv/in/file": None,
        }  # fmt: skip
        self.assertEqual(
            {path: self.mounted_over(result, project / path) for path in expected},
            expected,
        )
        self.assertMount(result, "--ro-bind", project / ".git", project / ".git")
        self.assertIsNone(self.mounted_over(result, "/etc"))

    def test_state(self):
        result = self.launch()
        self.assertMount(result, "--bind", self.home / ".agent", self.home / ".agent")
        for path in (".agent/settings.json", ".agent/hooks"):
            self.assertMount(result, "--ro-bind", self.home / path, self.home / path)
        self.assertEqual((self.home / ".agent.json").stat().st_mode & 0o777, 0o600)
        self.assertEqual((self.home / ".agent/settings.json").read_text(), "{}\n")
        writable = self.launch(AGENT_WRITABLE_CONFIG="1")
        self.assertIsNone(self.mounted_over(writable, self.home / ".agent/hooks"))
        (self.home / ".agent/hooks").rmdir()
        (self.home / ".agent/hooks").symlink_to("/etc")
        self.assertEqual(self.launch(2), {})

    def test_limits(self):
        with socket.socket(socket.AF_UNIX) as bus:
            bus.bind(str(self.runtime / "bus"))
            self.assertIn("TasksMax=9", self.launch()["scope"])
            self.assertIn(
                "MemoryMax=1G", self.launch(AGENT_LIMITS="MemoryMax=1G")["scope"]
            )
            self.assertNotIn("scope", self.launch(AGENT_LIMITS="none"))
            self.launch(2, AGENT_LIMITS="nonsense")

    def test_review(self):
        (self.project / ".envrc").write_text("")
        (self.project / "flake.nix").write_text("")
        self.assertNotIn("direnv", self.launch(ACTION="echo > code"))
        self.assertIn("evil.example:443 (not allowed, 2×)", self.errors)
        result = self.launch(
            3, ACTION="sleep 0.05; echo > flake.nix; echo > .planted; exit 3"
        )
        self.assertEqual(result["direnv"], ["deny", str(self.project / ".envrc")])
        self.assertIn(str(self.project / ".planted"), self.errors)

    def test_signals(self):
        for number, code in (
            (signal.SIGTERM, 128 + signal.SIGTERM),
            (signal.SIGINT, 0),
        ):
            with self.subTest(number):
                process = self.start(ACTION="sleep 1")
                deadline = time.monotonic() + 10
                while (
                    '"bwrap"' not in self.record.read_text()
                    and time.monotonic() < deadline
                ):
                    time.sleep(0.02)
                process.send_signal(number)
                process.communicate(timeout=10)
                self.assertEqual(process.returncode, code)


if __name__ == "__main__":
    unittest.main()
