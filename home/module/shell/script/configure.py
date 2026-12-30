"""Ease management of the Nix system and home configurations flakes: sibling private/ & public/ repositories (public being
an input of private), or a single one. Settings come from environment variables, see main()."""

import contextlib
import json
import os
import re
import select
import shutil
import subprocess
import sys
import termios
import threading
import time
import tty
import urllib.error
import urllib.request
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

HELP = """\
Default: edit the configuration and amend or commit changes (pass r/s to rebuild).
Defined arguments can be passed in any order before a commit message.

- c[d] [sub]: Open a shell in the flake config dir (or subdir).
- l[og]:      Display Git logs and status of the configuration’s repo(s).
- p[ush]:     Push the Git repositories after successful rebuild.
- release|iso: Tag HEAD with the next SemVer version (triggers ISO CD on push).

- re[build]:  Rebuild home config with nh home without opening the editor.
- s[ystem]:   Rebuild the NixOS system with nh os (asks sudo).
- u[pdate]:   Update every flake inputs (don’t edit the configuration).
              Merges origin’s update branch instead, if it is only ahead of the default one
              (stops if its CI failed or is still running).
- loc[al]:    Evaluate local public repo via --override-input without pushing.
- offl[ine]:  Full offline rebuild (--offline + --override-input + no fetch/push).
- ci:         Push the CI-built (public) repo first, then wait for its GitHub CI to push
              nixos-hosts (before s) and home-hosts (before r) to the binary cache.

- [--]h[elp]: Show this help message (and exit).

Power state change (last argument supersedes if several):
  - [power]off: Turn computer off after all actions.
  - [re]boot:   Reboot computer after all actions.
  - sleep|sus:  Suspend computer after all actions.

Any remaining argument is appended to the Git commit message,
and thus indicates that the configuration should be edited."""

ACTIONS = {
    "help": "h help -h --help",
    "cd": "c d cd",
    "log": "l log logs stat stats status",
    "update": "u up update upgrade",
    "system": "s sy sys system os",
    "home": "r re rebuild home",
    "push": "p pu push",
    "release": "release iso",
    "local": "loc local",
    "offline": "offl offline",
    "ci": "ci",
    "suspend": "sus sleep suspend",
    "poweroff": "off poweroff shutdown",
    "reboot": "boot reboot restart",
}
POWER = ("suspend", "poweroff", "reboot")
UPDATE_BRANCH = (
    "update"  # Branch of origin with CI-built updates (script/update-lock.sh)
)
# GitHub Actions CI building & pushing to the binary cache (.github/workflows/ci.yml), waited for by `ci`
CI_WORKFLOW = "ci.yml"
CI_PUSH_STEP = "Push verified build output to Cachix"
CI_MIN_DURATION = (
    420  # Successful runs never take less seconds, so no polling before then
)
CI_START_TIMEOUT = (
    300  # Max seconds for a run to appear (none if only CI-ignored files changed)
)


class Failure(Exception):
    """Stops everything, with an exit code"""

    def __init__(self, message: str = "", code: int = 1):
        super().__init__(message)
        self.code = code


def say(message: str) -> None:
    print(f"\033[3m{message}\033[0m", flush=True)


def warn(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def run(*command: str | Path, cwd: Path | None = None) -> None:
    """Run a command, stop if it fails"""
    code = subprocess.run(command, cwd=cwd, check=False).returncode
    if code:
        raise Failure(
            f"cfg: {' '.join(map(str, command[:3]))}… failed",
            code if code > 0 else 128 - code,
        )


def ask_key(question: str, timeout: int = 25) -> str:
    """Key pressed, or nothing after the timeout or without a terminal"""
    if not sys.stdin.isatty():
        return ""
    print(question, end="", flush=True)
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    try:
        tty.setcbreak(fd)
        ready, _, _ = select.select([fd], [], [], timeout)
        return (
            os.read(fd, 16).decode(errors="replace") if ready else ""
        )  # Whole escape sequences
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)
        print()


@dataclass
class Repo:
    path: Path
    label: str

    def git(self, *args: str | Path) -> None:
        run("git", "-C", self.path, *args)

    def read(self, *args: str) -> str | None:
        """Output of a git command, None if it fails"""
        result = subprocess.run(
            ["git", "-C", self.path, *args],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            check=False,
        )
        return None if result.returncode else result.stdout.strip()

    def remote(self, seconds: int, *args: str, path: str = "") -> str:
        """Run a git command with a bounded timeout, never prompting (works behind ICMP-blocking firewalls)
        Return why it failed, if it did"""
        env = {
            **os.environ,
            "GIT_SSH_COMMAND": "ssh -o ConnectTimeout=5 -o BatchMode=yes",
            "GIT_TERMINAL_PROMPT": "0",
        }
        try:
            code = subprocess.run(
                ["git", "-C", self.path / path, *args],
                env=env,
                timeout=seconds,
                check=False,
            ).returncode
        except subprocess.TimeoutExpired:
            return f"timed out after {seconds}s"
        return f"failed (exit {code})" if code else ""

    def changed(self, *paths: str) -> bool:
        return bool(self.read("status", "--porcelain", "--", *paths))

    def unpushed(self) -> bool:
        """Whether HEAD has commits on no remote branch (--not negates every revision after it, so HEAD comes first)"""
        return bool(self.read("log", "-1", "--format=%H", "HEAD", "--not", "--remotes"))

    def branch(self) -> str:
        return self.read("symbolic-ref", "--short", "HEAD") or ""

    def default_branch(self, offline: bool = False) -> str:
        """Server’s default branch, empty if it can’t be determined"""
        ref = "refs/remotes/origin/HEAD"
        head = self.read("symbolic-ref", ref)
        if not head and not offline:
            self.remote(5, "remote", "set-head", "origin", "--auto")
            head = self.read("symbolic-ref", ref)
        return (head or "").removeprefix("refs/remotes/origin/")

    def lock(self) -> dict:
        try:
            return json.loads((self.path / "flake.lock").read_text())
        except (OSError, ValueError):
            return {}

    def fetch(self) -> bool:
        say(f"{self.label}: Fetch latest changes (timeout 10s)")
        if error := self.remote(10, "fetch", "--all", "--recurse-submodules=no"):
            warn(f"{self.label}: Fetch {error}")
            return False
        # Then the submodules missing the commit that the upstream branch records for them. Their remotes don’t matter to
        # the build, so a failure only warns
        tree = (
            self.read("ls-tree", "-r", "@{upstream}")
            if (self.path / ".gitmodules").exists()
            else None
        )
        for line in (tree or "").splitlines():
            meta, _, path = line.partition("\t")
            _, kind, sha = meta.split()
            # Uninitialized submodules aren’t checked out, so they have nothing to fetch into
            if kind != "commit" or not (self.path / path / ".git").exists():
                continue
            if (
                Repo(self.path / path, path).read("cat-file", "-e", f"{sha}^{{commit}}")
                is None
            ):
                print(
                    f"{self.label}: Fetch submodule {path} for {sha:.7} (timeout 10s)",
                    flush=True,
                )
                if self.remote(10, "fetch", "--all", "--quiet", path=path):
                    warn(
                        f"{self.label}: WARN could not fetch submodule {path}, it lacks {sha:.7}"
                    )
        return True

    def commit_all(self, *options: str) -> None:
        self.git("add", "--verbose", ".")
        rules = (
            ["--config", ".gitleaks.toml"]
            if (self.path / ".gitleaks.toml").exists()
            else []
        )
        run("gitleaks", "git", "--staged", "--no-banner", *rules, cwd=self.path)
        self.git("commit", "--verbose", *options)

    def amend(self) -> None:
        """Add changes to the last commit, or to a new one if it is already pushed, to prevent conflicts"""
        if not self.changed():
            say(f"{self.label}: No uncommitted changes, not amending")
        elif self.unpushed():
            say(f"{self.label}: Last commit is not pushed, amending")
            self.commit_all("--amend")
        else:
            say(
                f"{self.label}: All commits pushed, no one to amend, create new commit instead"
            )
            self.commit_all()

    def commit_lock(self, message: str, amend: bool = False) -> None:
        if not self.changed("flake.lock"):
            return
        self.git("add", "flake.lock")
        self.git(
            "commit",
            *(
                ["--amend", "--no-edit"]
                if amend and self.unpushed()
                else ["--message", message]
            ),
        )

    def update_inputs(self, *options: str) -> None:
        say(f"{self.label}: Update flake inputs")
        run("nix", "flake", "update", "--flake", self.path, *options)

    def merge_update_branch(self) -> bool:
        """Fast-forward the default branch to origin’s update one, if it lacks none of its commits (server’s & local)
        Stops if its CI has not succeeded. Git refuses if this would overwrite uncommitted changes"""
        update, default = f"refs/remotes/origin/{UPDATE_BRANCH}", self.default_branch()
        if self.read("rev-parse", "--verify", update) is None or default in (
            "",
            UPDATE_BRANCH,
        ):
            return False
        for base in (f"refs/remotes/origin/{default}", f"refs/heads/{default}"):
            if self.read("rev-parse", "--verify", base) is None:
                continue  # The default branch may not exist locally yet
            if self.read("merge-base", "--is-ancestor", update, base) is not None:
                print(f"{self.label}: Nothing to merge from origin/{UPDATE_BRANCH}")
                return False
            if self.read("merge-base", "--is-ancestor", base, update) is None:
                print(
                    f"{self.label}: origin/{UPDATE_BRANCH} lacks commits of {base}, not merging it"
                )
                return False
        Ci(self, offline=False).require_success(self.read("rev-parse", update) or "")
        say(
            f"{self.label}: Merge origin/{UPDATE_BRANCH} into {default} instead of updating flake inputs"
        )
        dirty = self.read("status", "--porcelain", "--untracked-files=no")
        if self.branch() != default:
            self.git("switch", default)
        self.git("merge", "--ff-only", update)
        # Else submodules bumped by the merged commits would look changed, and be reverted by the next commit
        if (
            (self.path / ".gitmodules").exists()
            and not dirty
            and self.remote(60, "submodule", "update")
        ):
            warn(f"{self.label}: WARN could not update submodules")
        return True


class Ci:
    """GitHub Actions CI of a repository, pushing its builds to the binary cache"""

    def __init__(self, repo: Repo, offline: bool):
        self.repo = repo
        self.run_id = 0
        self.ready = 0.0  # Time before which the run can’t have succeeded
        self.timeout = int(
            os.environ.get("CFG_CI_TIMEOUT") or 2700
        )  # Successful runs average 14 min
        url = repo.read("remote", "get-url", "origin") or ""
        match = re.fullmatch(
            r"(?:git@github\.com:|ssh://git@github\.com/|https://(?:[^@/]+@)?github\.com/)([^/]+/[^/]+?)(?:\.git)?/?",
            url,
        )
        self.name = os.environ.get("CFG_CI_REPO") or (match[1] if match else "")
        self.token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""
        self.gh = (
            bool(shutil.which("gh"))
            and not subprocess.run(
                ["gh", "auth", "token"], capture_output=True, check=False
            ).returncode
        )
        self.problem = self.check(offline)

    def api(self, path: str) -> dict | None:
        """GET a GitHub REST API path of the repository, through gh when logged in"""
        path = f"repos/{self.name}/actions/{path}"
        try:
            if self.gh:
                return json.loads(
                    subprocess.run(
                        ["gh", "api", path], capture_output=True, check=True, timeout=30
                    ).stdout
                )
            headers = {"Accept": "application/vnd.github+json"}
            if self.token:
                headers["Authorization"] = f"Bearer {self.token}"
            request = urllib.request.Request(
                f"https://api.github.com/{path}", headers=headers
            )
            with urllib.request.urlopen(request, timeout=20) as response:
                return json.load(response)
        except (OSError, ValueError, subprocess.SubprocessError):
            return None

    def check(self, offline: bool) -> str:
        """Why CI can’t have built the repository, if so"""
        repo, branch = self.repo, self.repo.branch()
        default = repo.default_branch(offline=True)
        if offline:
            return "local/offline mode (it does not build local changes)"
        if not self.name:
            return f"{repo.label} origin is not on GitHub (set CFG_CI_REPO=owner/repo)"
        if not branch:
            return f"{repo.label} is in detached HEAD state"
        if default and branch != default:
            return f"{repo.label} is on {branch}, CI only caches {default} builds"
        if self.api(f"workflows/{CI_WORKFLOW}") is None:
            return f"cannot read {CI_WORKFLOW} of {self.name} (missing, rate-limited, or private without gh auth login)"
        return ""

    def push(self) -> None:
        if self.repo.changed():
            warn(
                f"ci: WARN {self.repo.label} has uncommitted changes, which CI does not build"
            )
        if self.repo.unpushed():
            say(f"{self.repo.label}: Push so CI builds and caches it")
            self.repo.git("push")
        self.sha = self.repo.read("rev-parse", "HEAD") or ""

    def best_run(self, sha: str) -> dict | None:
        """Run of a commit, preferably successful, among those pushing to the cache: of pushes, or started on the
        update branch"""
        found = (
            self.api(f"workflows/{CI_WORKFLOW}/runs?head_sha={sha}&per_page=100") or {}
        )
        runs = [
            r
            for r in found.get("workflow_runs", [])
            if r["event"] == "push"
            or (r["event"] == "workflow_dispatch" and r["head_branch"] == UPDATE_BRANCH)
        ]
        return next(
            (r for r in runs if r["conclusion"] == "success"), next(iter(runs), None)
        )

    def require_success(self, sha: str) -> None:
        """Stop if the CI of a commit failed or is still running. Only warn if there is no way to know"""
        run = self.best_run(sha) if self.name else None
        if run is None:
            return warn(f"ci: WARN no known CI run of {sha:.7}, it may not build")
        if run["status"] != "completed":
            raise Failure(
                f"ci: {sha:.7} is still being checked, retry later: {run['html_url']}"
            )
        if run["conclusion"] != "success":
            raise Failure(
                f"ci: {sha:.7} concluded {run['conclusion']}, not merging it: {run['html_url']}"
            )

    def find_run(self) -> bool:
        """Find the run of our commit"""
        best = self.best_run(self.sha)
        if best is None:
            return False
        self.run_id = best["id"]
        if best["status"] != "completed":
            started = datetime.fromisoformat(
                best.get("run_started_at") or best["created_at"]
            )
            self.ready = started.timestamp() + CI_MIN_DURATION
        print(f"ci: Run {best['html_url']}", flush=True)
        return True

    def job_state(self, name: str) -> tuple[str, str]:
        """State of a job (wait, done, nopush or fail) and its description"""
        answer = self.api(f"runs/{self.run_id}/jobs?per_page=100")
        if answer is None:
            return "wait", "GitHub API unreachable or rate-limited, retrying"
        job = next((j for j in answer["jobs"] if j["name"] == name), None)
        if job is None:
            for other in answer["jobs"]:
                if other["conclusion"] not in (None, "success", "skipped"):
                    return (
                        "fail",
                        f'did not run, "{other["name"]}" concluded {other["conclusion"]}',
                    )
            return "wait", "waiting for the job to start"
        if job["status"] != "completed":
            step = next(
                (
                    s["name"]
                    for s in job.get("steps", [])
                    if s["status"] == "in_progress"
                ),
                "",
            )
            return "wait", job["status"] + (f" ({step})" if step else "")
        if job["conclusion"] != "success":
            return "fail", f"concluded {job['conclusion']}"
        push = next(
            (
                s["conclusion"]
                for s in job.get("steps", [])
                if s["name"] == CI_PUSH_STEP
            ),
            "missing",
        )
        if push == "success":
            return "done", "pushed to the binary cache"
        return "nopush", f"succeeded, but its cache push step is {push}"

    def wait(self, target: str) -> None:
        """Wait until a build job has pushed its outputs to the binary cache, stop if it can’t"""
        if self.problem:
            return
        job, start, last = f"Build ({target})", time.time(), ""
        say(
            f'ci: Wait for "{job}" of {self.name}@{self.sha:.7} to reach the binary cache (Ctrl-C to abort)'
        )
        while not self.run_id and not self.find_run():
            if time.time() - start >= CI_START_TIMEOUT:
                self.problem = f"no run for {self.sha:.7} (only CI-ignored files changed?)"  # Nor for the next job
                warn(f"ci: {self.problem}, rebuilding without waiting")
                return
            time.sleep(15)
        if (early := self.ready - time.time()) > 0:
            minutes, seconds = divmod(int(early), 60)
            print(
                f'ci: "{job}": too early to have succeeded, first check in {minutes}m{seconds}s',
                flush=True,
            )
            time.sleep(early)
        while True:
            state, detail = self.job_state(job)
            if state == "done":
                return say(f'ci: "{job}" {detail}')
            if state == "nopush":
                return warn(
                    f'ci: WARN "{job}" {detail}, the rebuild may compile locally'
                )
            if state == "fail":
                raise Failure(
                    f'ci: "{job}" {detail}, not rebuilding (rerun without ci to build locally)'
                )
            elapsed = int(time.time() - start) // 60
            if elapsed * 60 >= self.timeout:
                raise Failure(
                    f'ci: "{job}" not cached after {elapsed}m, not rebuilding (CFG_CI_TIMEOUT)'
                )
            if detail != last:
                print(f'ci: "{job}": {detail} ({elapsed}m elapsed)', flush=True)
                last = detail
            # Limited to 60 requests per hour without authentication
            time.sleep(60 if self.gh or self.token else 120)


class Configuration:
    def __init__(self, root: Path, private: Path, public: Path, public_input: str):
        """Detect sibling private/ + public/, or standalone checkout layout"""
        self.public_input = public_input
        self.public: Repo | None = None
        self.offline = self.local = False
        self.edit_dir = root
        if (private / ".git").exists() and (public / ".git").exists():
            self.top = Repo(private, "top-level")
            self.public = Repo(public, public_input)
            return
        for path in (root, private, public):
            if (path / ".git").exists() and (path / "flake.nix").exists():
                self.top = Repo(path, "top-level")
                self.edit_dir = path
                return
        raise Failure(
            f"cfg: no Nix flake Git repository found in {root} (checked {private} and {public})"
        )

    @property
    def repos(self) -> list[Repo]:
        return [self.public, self.top] if self.public else [self.top]

    def fetch(self) -> None:
        """Go offline if a remote is unreachable"""
        if not all(repo.fetch() for repo in self.repos):
            say(
                "Remote not reachable or fetch timed out, enabling offline/local mode (--offline --override-input)"
            )
            self.local = self.offline = True

    def show_logs(self) -> None:
        for repo in self.repos:
            print(f"\033[1m=== {repo.label} ({repo.path}) ===\033[0m", flush=True)
            repo.git("log", "-n", "20", "--oneline")
            repo.git("status")

    def update(self) -> None:
        """Update flake inputs, never pushes before rebuild succeeds
        The update branch of the public (or standalone) repository is merged instead, if it is ahead of the default one"""
        if self.offline:
            raise Failure("cfg: cannot update flake inputs in offline mode")
        if not self.public:
            if not self.top.merge_update_branch():
                self.top.update_inputs()
                self.top.commit_lock("flake.lock: update inputs")
            return
        if not self.public.merge_update_branch():
            self.public.update_inputs("--commit-lock-file")
        # The public input is synced on push after its new commit is pushed, rebuilds use --override-input until then
        inputs = self.top.lock().get("nodes", {}).get("root", {}).get("inputs", {})
        if others := [name for name in inputs if name != self.public_input]:
            self.top.update_inputs(*others)
        self.top.commit_lock("flake.lock: update inputs")

    def edit(self) -> None:
        say(f"Start default text editor in {self.edit_dir}")
        subprocess.run(
            [os.environ.get("EDITOR") or "hx", "."], cwd=self.edit_dir, check=True
        )

    def confirm_branch(self, repo: Repo) -> None:
        branch, default = repo.branch(), repo.default_branch(self.offline)
        if not branch:
            raise Failure(f"{repo.label}: Detached HEAD state (not on any branch)")
        if not default:
            warn(
                f"{repo.label}: WARN Cannot determine remote default branch, continuing on {branch}"
            )
        elif branch != default:
            print(
                f"{repo.label}: WARN Not on the server’s default branch ({default}), but {branch}!"
            )
            if ask_key("Press n to cancel, any other to continue (25s timeout): ")[
                :1
            ] in ("n", "N"):
                raise Failure(code=0)

    def commit(self, message: str) -> None:
        for repo in self.repos:
            self.confirm_branch(repo)
            if repo.changed():
                say(f"{repo.label}: Commit flake repository")
                repo.commit_all("--message", message)

    def amend(self) -> None:
        for repo in self.repos:
            try:
                repo.amend()
            except Failure as error:  # Including a commit canceled from the editor: rebuild with uncommitted changes
                warn(str(error))

    def nix_options(self) -> list[str | Path]:
        """Use the local public repo instead of the locked one, if it differs"""
        options: list[str | Path] = []
        public = self.public
        if public:
            node = self.top.lock().get("nodes", {}).get(self.public_input, {})
            locked = node.get("locked", {}).get("rev")
            differs = locked and locked != public.read("rev-parse", "HEAD")
            if self.local or differs or public.changed() or public.unpushed():
                # git+file (not path:) so only Git-tracked files reach the world-readable Nix store (never .git, untracked
                # scratch or ignored private files). New files are tracked without staging their content
                public.git("add", "--intent-to-add", "--", ".")
                options += [
                    "--override-input",
                    self.public_input,
                    f"git+file://{public.path.resolve()}",
                ]
        if options or self.offline:
            options.append("--no-write-lock-file")
        return options + (["--offline"] if self.offline else [])

    def rebuild(self, kind: str, *args: str) -> None:
        options = self.nix_options()
        say(f"Rebuild with nh {kind} {' '.join(args)} ({self.top.path})")
        run("nh", kind, *args[:1], ".", *args[1:], *options, cwd=self.top.path)

    def rebase_unpushed(self) -> None:
        for repo in self.repos:
            if (repo.read("rev-list", "--count", "@{upstream}..HEAD") or "0") != "0":
                say(f"{repo.label}: Rebase unpushed commits")
                repo.git("rebase", "-i", "@{upstream}")

    def push(self) -> None:
        if self.local:
            return say("Local/offline mode: skipping git push")
        if self.public:
            say(f"{self.public.label}: Push")
            self.public.git("push", "--follow-tags")
            self.top.update_inputs(self.public_input)  # Lock the newly pushed revision
            self.top.commit_lock(f"flake.lock: update {self.public_input}", amend=True)
        say("top-level: Push")
        self.top.git("push", "--follow-tags")


def keep_sudo() -> None:
    """Ask sudo now, and keep it so that the next steps run unattended"""
    run("sudo", "-v")

    def refresh() -> None:
        code = 0
        while not code:
            time.sleep(60)
            code = subprocess.run(
                ["sudo", "-n", "-v"],
                capture_output=True,
                stdin=subprocess.DEVNULL,
                check=False,
            ).returncode

    threading.Thread(target=refresh, daemon=True).start()


def inhibit_sleep() -> subprocess.Popen | None:
    # handle-lid-switch: logind's LidSwitchIgnoreInhibited=yes ignores plain sleep locks for the lid
    # tail --pid: releases itself even if this script gets killed
    with contextlib.suppress(FileNotFoundError):
        return subprocess.Popen([
            "systemd-inhibit", "--what=shutdown:sleep:handle-lid-switch", "--who=cfg", "--why=Configuring", "--mode=block",
            "tail", f"--pid={os.getpid()}", "-f", "/dev/null",
        ])  # fmt: skip
    return None


def collect_garbage() -> None:
    """Retention-bound GC (programs.nh.clean policy: keeps the new generation and rollbacks) in the background"""
    unit = "nh-clean.service"
    if (
        shutil.which("systemctl")
        and not subprocess.run(
            ["systemctl", "cat", unit], capture_output=True, check=False
        ).returncode
    ):
        say(f"Garbage collecting in the background (journalctl -u {unit})")
        if subprocess.run(
            ["systemctl", "start", "--no-block", unit], check=False
        ).returncode:
            warn(f"Could not start {unit}")


def configure(config: Configuration, asked: set[str], power: str, message: str) -> None:
    system, home = "system" in asked, "home" in asked
    edit = bool(message) or asked <= {"local", "offline", "ci"}
    config.offline = "offline" in asked
    config.local = config.offline or "local" in asked

    if system and not edit:
        keep_sudo()
    # Fetch before changing repositories, to avoid index.lock races
    if not config.local:
        config.fetch()
    if "update" in asked:
        config.update()
    if edit:
        config.edit()
        if system:
            keep_sudo()
        if message:
            config.commit(message)
        else:
            config.amend()

    ci = None
    if "ci" in asked and (system or home):
        ci = Ci(config.public or config.top, config.local)
        if ci.problem:
            warn(f"ci: {ci.problem}, not waiting for CI")
        else:
            ci.push()
    if system:
        if ci:
            ci.wait("nixos-hosts")
        config.rebuild("os", "boot" if power in ("poweroff", "reboot") else "switch")
    if home:
        if ci:
            ci.wait("home-hosts")
        config.rebuild(
            "home", "switch", "-b", f"hm-backup-{datetime.now():%Y%m%d%H%M%S}"
        )
    # Not offline (would drop build inputs that can't be fetched again) nor before poweroff/reboot
    if (system or home) and not config.offline and power not in ("poweroff", "reboot"):
        collect_garbage()
    if "release" in asked:
        run("release", "-C", (config.public or config.top).path)
    if "push" in asked:
        # Rebase interactively before pushing, if not doing any other operations
        if asked == {"push"} and not message and not power:
            config.rebase_unpushed()
        config.push()


def main(args: list[str]) -> int:
    words = {
        word: action for action, listed in ACTIONS.items() for word in listed.split()
    }
    if args and words.get(args[0]) == "help":
        print(HELP)
        return 0
    root = Path(os.environ.pop("ROOT_DIR", "") or Path.cwd())
    config = Configuration(
        root,
        Path(os.environ.pop("PRIVATE_DIR", "") or root / "private"),
        Path(os.environ.pop("PUBLIC_DIR", "") or root / "public"),
        os.environ.pop("PUBLIC_INPUT", "") or "public",
    )
    asked: set[str] = set()
    power = ""
    while args and args[0] in words:
        action = words[args.pop(0)]
        if action == "help":
            print(HELP)
            return 0
        if action == "log":
            config.show_logs()
            return 0
        if action == "cd":
            print(
                "You can exit the shell to get back to previous working directory",
                flush=True,
            )
            target = config.edit_dir / (args[0] if args else "")
            os.chdir(target if target.is_dir() else config.edit_dir)
            os.execvp("nu", ["nu"])
        if action in POWER:
            power = action
        else:
            asked.add(action)
    message = " ".join(args).strip()

    print(
        f"\033[1mLayout: {', '.join(f'{repo.label}: {repo.path}' for repo in config.repos)}"
    )
    print(f"Actions: {', '.join([*sorted(asked), power]).strip(', ') or 'edit'}")
    print(f'Commit message: "{message}"\033[0m', flush=True)
    inhibitor = inhibit_sleep()
    try:
        configure(config, asked, power, message)
    finally:
        if inhibitor:  # Before suspending
            inhibitor.terminate()
            inhibitor.wait()
    if power:
        os.execvp("systemctl", ["systemctl", power])
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Failure as failure:
        if str(failure):
            warn(str(failure))
        sys.exit(failure.code)
    except KeyboardInterrupt:
        sys.exit(130)
