#!/usr/bin/env bash
# Sandboxed end-to-end test for install.sh, aloop CLI, and loop scripts.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [ "$expected" != "$actual" ]; then
    echo "FAIL: $msg (expected='$expected', actual='$actual')" >&2
    exit 1
  fi
}

assert_exists() {
  local path="$1" msg="$2"
  if [ ! -e "$path" ] && [ ! -L "$path" ]; then
    echo "FAIL: $msg (missing: $path)" >&2
    exit 1
  fi
}

assert_absent() {
  local path="$1" msg="$2"
  if [ -e "$path" ] || [ -L "$path" ]; then
    echo "FAIL: $msg (unexpectedly exists: $path)" >&2
    exit 1
  fi
}

echo "== Test 1: Local install into isolated HOME =="
HOME1="$TMP_ROOT/home1"
mkdir -p "$HOME1"
touch "$HOME1/.bashrc"

HOME="$HOME1" bash "$REPO_DIR/install.sh" --local --no-deps --with-rules -y >/dev/null

for s in "$HOME1/.agents/skills/autonomous-loop" \
         "$HOME1/.claude/skills/autonomous-loop" \
         "$HOME1/.gemini/antigravity/skills/autonomous-loop"; do
  assert_exists "$s" "skill symlink created"
  assert_eq "$REPO_DIR" "$(readlink -f "$s")" "skill symlink target matches repo"
done

assert_exists "$HOME1/.local/bin/aloop" "aloop CLI installed"
assert_exists "$HOME1/.local/bin/autonomous-loop" "autonomous-loop alias installed"
grep -qF "# >>> autonomous-loop >>>" "$HOME1/AGENTS.md" || { echo "FAIL: AGENTS.md missing marker"; exit 1; }
grep -qF "# >>> autonomous-loop >>>" "$HOME1/.claude/CLAUDE.md" || { echo "FAIL: CLAUDE.md missing marker"; exit 1; }
grep -qF "# >>> autonomous-loop PATH >>>" "$HOME1/.bashrc" || { echo "FAIL: .bashrc missing PATH block"; exit 1; }

echo "== Test 2: Idempotent re-install =="
HOME="$HOME1" bash "$REPO_DIR/install.sh" --local --no-deps --with-rules -y >/dev/null
marker_count="$(grep -cF "# >>> autonomous-loop >>>" "$HOME1/AGENTS.md")"
assert_eq "1" "$marker_count" "AGENTS.md marker block not duplicated"
path_count="$(grep -cF "# >>> autonomous-loop PATH >>>" "$HOME1/.bashrc")"
assert_eq "1" "$path_count" ".bashrc PATH block not duplicated"

echo "== Test 3: aloop doctor, init, status, and mock run =="
PATH="$HOME1/.local/bin:$PATH" HOME="$HOME1" aloop doctor >/dev/null
assert_eq "$REPO_DIR" "$(HOME="$HOME1" "$HOME1/.local/bin/aloop" path)" "aloop path returns repo"

PROJ="$TMP_ROOT/sample-project"
PATH="$HOME1/.local/bin:$PATH" HOME="$HOME1" aloop init "$PROJ" >/dev/null
assert_exists "$PROJ/.loop/GOAL.md" "GOAL.md scaffolded"
assert_exists "$PROJ/.loop/PROTOCOL.md" "PROTOCOL.md copied via resolved SKILL_DIR"
assert_exists "$PROJ/scripts/verify.sh" "verify.sh scaffolded"

PATH="$HOME1/.local/bin:$PATH" HOME="$HOME1" aloop status "$PROJ" >/dev/null

# Verify loop_driver runs a mock AGENT_CMD cleanly and exits on FINISHED
PATH="$HOME1/.local/bin:$PATH" HOME="$HOME1" \
  AGENT_CMD='echo "FINISHED test" > .loop/STATE' \
  MAX_RUNS=2 PAUSE=0 \
  aloop run "$PROJ" >/dev/null
grep -q '^FINISHED' "$PROJ/.loop/STATE" || { echo "FAIL: STATE not FINISHED after mock run"; exit 1; }

echo "== Test 4: Simulated remote bootstrap (clone via stdin/non-local) + purge uninstall =="
SEED_REPO="$TMP_ROOT/seed-repo"
mkdir -p "$SEED_REPO"
tar -C "$REPO_DIR" --exclude='.git' -cf - . | tar -C "$SEED_REPO" -xf -
git -C "$SEED_REPO" init -q -b main
git -C "$SEED_REPO" add -A
git -C "$SEED_REPO" -c user.name=test -c user.email=test@localhost commit -q -m "seed"

HOME2="$TMP_ROOT/home2"
mkdir -p "$HOME2"
# Run install.sh from stdin (simulating curl | bash) using local file:// seed repo URL
HOME="$HOME2" bash -s -- --repo "file://$SEED_REPO" --branch main --no-deps --no-shell-rc -y < "$REPO_DIR/install.sh" >/dev/null

MANAGED_REPO="$HOME2/.local/share/autonomous-loop"
assert_exists "$MANAGED_REPO/SKILL.md" "managed clone created"
assert_eq "$MANAGED_REPO" "$(readlink -f "$HOME2/.agents/skills/autonomous-loop")" "remote install linked managed repo"
PATH="$HOME2/.local/bin:$PATH" HOME="$HOME2" aloop doctor >/dev/null

HOME="$HOME2" bash "$MANAGED_REPO/install.sh" --uninstall --purge -y >/dev/null
assert_absent "$HOME2/.agents/skills/autonomous-loop" "symlink removed on uninstall"
assert_absent "$HOME2/.local/bin/aloop" "aloop CLI removed on uninstall"
assert_absent "$MANAGED_REPO" "managed clone purged on --uninstall --purge"

echo "ALL TESTS PASSED"
