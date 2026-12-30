#!/bin/sh
# Unit tests of the inputs update & CI wait of the `cfg` helper, with stubbed nix, nh & gh
# Usage: configure.sh SCRIPT
set -eu
cfg="$1"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export HOME="$TMPDIR" GIT_CONFIG_NOSYSTEM=1

fail() {
  echo "FAIL $name: $*" >&2
  cat "$TMPDIR/out" >&2
  exit 1
}

bin="$TMPDIR/bin"
mkdir "$bin"
# Both log the commit they run on; `nix flake update --flake DIR` also changes the lock
cat >"$bin/nix" <<'STUB'
#!/bin/sh
echo "nix $*" >>"$LOG"
echo updated >>"$4/flake.lock"
case "$*" in *--commit-lock-file*) git -C "$4" commit -qam 'flake.lock: Update' ;; esac
STUB
cat >"$bin/nh" <<'STUB'
#!/bin/sh
echo "nh $1 $(git -C "${STUB_REPO:-.}" rev-parse HEAD) $*" >>"$LOG"
STUB
# GitHub API of a run in state $STATUS whose home-hosts job concluded with $JOB, and cache push step with $PUSH
cat >"$bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
*/runs\?*) echo '{"workflow_runs": [{"id": 1, "event": "push", "status": "'"${STATUS:-completed}"'", "conclusion": "'"$JOB"'", "html_url": ""}]}' ;;
*/jobs*) echo '{"jobs": [{"name": "Build (home-hosts)", "status": "completed", "conclusion": "'"$JOB"'", "steps":
  [{"name": "Push verified build output to Cachix", "status": "completed", "conclusion": "'"$PUSH"'"}]}]}' ;;
*) echo '{}' ;;
esac
STUB
chmod +x "$bin/nix" "$bin/nh" "$bin/gh"
export PATH="$bin:$PATH"

commit() { # Directory, file, content
  echo "$3" >>"$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -qm "$3"
}

# New origin with an update branch one commit ahead of main, cloned in $repo
setup() {
  name="$1"
  repo="$TMPDIR/$name/public"
  work="$TMPDIR/$name/work"
  export LOG="$TMPDIR/$name/log"
  git init -q --bare -b main "$TMPDIR/$name/origin"
  : >"$LOG"
  git clone -q "$TMPDIR/$name/origin" "$work" 2>/dev/null
  git -C "$work" switch -qC main
  echo '{ }' >"$work/flake.nix"
  git -C "$work" add flake.nix
  commit "$work" flake.lock init
  git -C "$work" push -q origin main
  git -C "$work" switch -qc update
  commit "$work" flake.lock weekly
  git -C "$work" push -q origin update
  update=$(git -C "$work" rev-parse HEAD)
  git clone -q "$TMPDIR/$name/origin" "$repo"
}

run() {
  (cd "$repo" && ROOT_DIR="$repo" python3 "$cfg" "$@") >"$TMPDIR/out" 2>&1 </dev/null
}

on_main_at() {
  [ "$(git -C "$repo" symbolic-ref --short HEAD)" = main ] || fail "not on main"
  [ "$(git -C "$repo" rev-parse HEAD)" = "$1" ] || fail "main is not at $1"
}

setup ahead
run u r p || fail "exit $?"
on_main_at "$update"
if grep -q '^nix' "$LOG"; then fail "inputs updated"; fi
grep -q "^nh home $update" "$LOG" || fail "home not rebuilt from the merged commit"
[ "$(git -C "$TMPDIR/ahead/origin" rev-parse main)" = "$update" ] || fail "merged commit not pushed"
run u || fail "exit $?" # Nothing left to merge
grep -q '^nix flake update' "$LOG" || fail "inputs not updated once merged"

setup other-branch
git -C "$repo" switch -qc feature
run u || fail "exit $?"
on_main_at "$update"

setup stale-main # Local main behind the server’s one
git -C "$repo" switch -q --detach
git -C "$work" switch -q main
commit "$work" file more
git -C "$work" push -q origin main
git -C "$work" switch -q update
git -C "$work" reset -q --hard main
commit "$work" flake.lock newer
git -C "$work" push -qf origin update
run u || fail "exit $?"
on_main_at "$(git -C "$work" rev-parse update)"

setup diverged-server
git -C "$work" switch -q main
commit "$work" file more
git -C "$work" push -q origin main
run u || fail "exit $?"
grep -q '^nix flake update' "$LOG" || fail "inputs not updated"
if git -C "$repo" merge-base --is-ancestor "$update" HEAD; then fail "merged"; fi

setup diverged-local
commit "$repo" file unpushed
run u || fail "exit $?"
grep -q '^nix flake update' "$LOG" || fail "inputs not updated"
if git -C "$repo" merge-base --is-ancestor "$update" HEAD; then fail "merged"; fi

setup no-branch
git -C "$work" push -q origin :update
git -C "$repo" fetch -q --prune
run u || fail "exit $?"
grep -q '^nix flake update' "$LOG" || fail "inputs not updated"

setup dirty-lock
main=$(git -C "$repo" rev-parse HEAD)
echo local >>"$repo/flake.lock"
if run u r; then fail "should refuse to overwrite flake.lock"; fi
on_main_at "$main"
[ ! -s "$LOG" ] || fail "continued: $(cat "$LOG")"
grep -q local "$repo/flake.lock" || fail "local changes lost"

setup sibling
private="$TMPDIR/sibling/private"
git init -q --bare -b main "$TMPDIR/sibling/private-origin"
git clone -q "$TMPDIR/sibling/private-origin" "$private" 2>/dev/null
git -C "$private" switch -qC main
echo "{\"nodes\":{\"root\":{\"inputs\":{\"public\":\"public\"}},\"public\":{\"locked\":{\"rev\":\"old\"}}}}" >"$private/flake.lock"
git -C "$private" add flake.lock
git -C "$private" commit -qm init
git -C "$private" push -qu origin main
(export ROOT_DIR="$TMPDIR/sibling" PUBLIC_DIR="$repo" STUB_REPO="$repo" && python3 "$cfg" u r p) >"$TMPDIR/out" 2>&1 </dev/null || fail "exit $?"
on_main_at "$update"
grep "^nh home $update" "$LOG" | grep -q -- '--override-input public' || fail "home not rebuilt from the local public repo"
[ "$(grep -c '^nix' "$LOG")" = 1 ] || fail "more than the public input updated"
grep -q "^nix flake update --flake $private public$" "$LOG" || fail "public input not synced"
[ "$(git -C "$TMPDIR/sibling/origin" rev-parse main)" = "$update" ] || fail "merged commit not pushed"

export CFG_CI_REPO=owner/repo
setup update-passed
JOB=success run u || fail "exit $?"
on_main_at "$update"

setup update-failed
main=$(git -C "$repo" rev-parse HEAD)
if JOB=failure run u r; then fail "should stop"; fi
on_main_at "$main"
[ ! -s "$LOG" ] || fail "continued: $(cat "$LOG")"

setup update-running
main=$(git -C "$repo" rev-parse HEAD)
if STATUS=in_progress JOB="" run u; then fail "should stop"; fi
on_main_at "$main"

setup ci-cached
commit "$repo" file unpushed
JOB=success PUSH=success run ci r || fail "exit $?"
[ "$(git -C "$TMPDIR/ci-cached/origin" rev-parse main)" = "$(git -C "$repo" rev-parse HEAD)" ] || fail "not pushed for CI"
grep -q '^nh home' "$LOG" || fail "home not rebuilt once cached"

setup ci-failed
if JOB=failure PUSH=skipped run ci r; then fail "should stop"; fi
if grep -q '^nh' "$LOG"; then fail "rebuilt although CI failed"; fi

setup ci-not-cached
JOB=success PUSH=skipped run ci r || fail "exit $?"
grep -q 'may compile locally' "$TMPDIR/out" || fail "no warning"
