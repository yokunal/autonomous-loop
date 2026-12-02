#!/usr/bin/env bash
# One-command Linux installer for autonomous-loop.
# Local:  bash install.sh [options]
# Remote: curl -fsSL https://raw.githubusercontent.com/yokunal/autonomous-loop/main/install.sh | bash
set -euo pipefail

DEFAULT_REPO_URL="https://github.com/yokunal/autonomous-loop.git"
DEFAULT_BRANCH="main"
DEFAULT_INSTALL_DIR="${AUTONOMOUS_LOOP_HOME:-$HOME/.local/share/autonomous-loop}"
DEFAULT_BIN_DIR="${AUTONOMOUS_LOOP_BIN_DIR:-$HOME/.local/bin}"

REPO_URL="$DEFAULT_REPO_URL"
BRANCH="$DEFAULT_BRANCH"
INSTALL_DIR="$DEFAULT_INSTALL_DIR"
BIN_DIR="$DEFAULT_BIN_DIR"
FORCE_LOCAL=0
WITH_DEPS=0
NO_DEPS=0
WITH_RULES=0
NO_SHELL_RC=0
UNINSTALL=0
PURGE=0
ASSUME_YES=0

usage() {
  cat <<'EOF'
autonomous-loop Linux installer

Usage:
  bash install.sh [options]

Options:
  --dir <path>      Clone/install directory (default: ~/.local/share/autonomous-loop)
  --bin-dir <path>  CLI symlink directory (default: ~/.local/bin)
  --repo <url>      Git repo URL (default: https://github.com/yokunal/autonomous-loop.git)
  --branch <name>   Git branch (default: main)
  --local           Use current local repository without cloning
  --with-deps       Auto-install missing Linux packages via apt/dnf/pacman/apk/zypper
  --no-deps         Skip package manager installation hints/actions
  --with-rules      Add autonomous-loop pointer to ~/AGENTS.md and ~/.claude/CLAUDE.md
  --no-shell-rc     Do not update ~/.bashrc, ~/.zshrc, or ~/.profile for PATH
  --uninstall       Remove skill symlinks, CLI wrappers, and rule marker blocks
  --purge           With --uninstall, also remove the managed clone directory
  -y, --yes         Non-interactive mode
  -h, --help        Show this help message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dir)       INSTALL_DIR="${2:?missing path for --dir}"; shift ;;
    --bin-dir)   BIN_DIR="${2:?missing path for --bin-dir}"; shift ;;
    --repo)      REPO_URL="${2:?missing URL for --repo}"; shift ;;
    --branch)    BRANCH="${2:?missing branch for --branch}"; shift ;;
    --local)     FORCE_LOCAL=1 ;;
    --with-deps) WITH_DEPS=1 ;;
    --no-deps)   NO_DEPS=1 ;;
    --with-rules) WITH_RULES=1 ;;
    --no-shell-rc) NO_SHELL_RC=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --purge)     PURGE=1 ;;
    -y|--yes)    ASSUME_YES=1 ;;
    -h|--help)   usage; exit 0 ;;
    *)           echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

resolve_path() {
  local src="$1"
  if command -v readlink >/dev/null 2>&1; then
    readlink -f "$src" 2>/dev/null && return 0
  fi
  if command -v realpath >/dev/null 2>&1; then
    realpath "$src" 2>/dev/null && return 0
  fi
  printf '%s\n' "$src"
}

detect_local_repo() {
  local src="${BASH_SOURCE[0]:-}"
  if [ -n "$src" ] && [ -f "$src" ]; then
    local dir
    dir="$(cd "$(dirname "$(resolve_path "$src")")" && pwd)"
    if [ -f "$dir/SKILL.md" ] && [ -f "$dir/scripts/init_loop.sh" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
  fi
  return 1
}

run_privileged() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    if [ "$ASSUME_YES" -eq 1 ] && ! sudo -n true 2>/dev/null; then
      echo "sudo requires a password; cannot auto-install packages non-interactively." >&2
      return 1
    fi
    sudo "$@"
  else
    echo "Neither root nor sudo is available to install system packages." >&2
    return 1
  fi
}

pkg_install_cmd() {
  if command -v apt-get >/dev/null 2>&1; then
    echo "apt-get update && apt-get install -y git tmux curl jq lsof util-linux coreutils"
  elif command -v dnf >/dev/null 2>&1; then
    echo "dnf install -y git tmux curl jq lsof util-linux coreutils"
  elif command -v yum >/dev/null 2>&1; then
    echo "yum install -y git tmux curl jq lsof util-linux coreutils"
  elif command -v pacman >/dev/null 2>&1; then
    echo "pacman -Sy --noconfirm git tmux curl jq lsof util-linux coreutils"
  elif command -v apk >/dev/null 2>&1; then
    echo "apk add --no-cache bash git tmux curl jq lsof util-linux coreutils"
  elif command -v zypper >/dev/null 2>&1; then
    echo "zypper install -y git tmux curl jq lsof util-linux coreutils"
  else
    echo ""
  fi
}

install_deps_if_requested() {
  local missing=()
  for tool in git flock timeout sha256sum tmux curl jq lsof; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
  done
  [ "${#missing[@]}" -eq 0 ] && return 0

  local cmd
  cmd="$(pkg_install_cmd)"
  if [ "$WITH_DEPS" -eq 1 ] && [ -n "$cmd" ]; then
    echo "Installing system dependencies (${missing[*]})..."
    if command -v apt-get >/dev/null 2>&1; then
      run_privileged apt-get update && run_privileged apt-get install -y git tmux curl jq lsof util-linux coreutils
    elif command -v dnf >/dev/null 2>&1; then
      run_privileged dnf install -y git tmux curl jq lsof util-linux coreutils
    elif command -v yum >/dev/null 2>&1; then
      run_privileged yum install -y git tmux curl jq lsof util-linux coreutils
    elif command -v pacman >/dev/null 2>&1; then
      run_privileged pacman -Sy --noconfirm git tmux curl jq lsof util-linux coreutils
    elif command -v apk >/dev/null 2>&1; then
      run_privileged apk add --no-cache bash git tmux curl jq lsof util-linux coreutils
    elif command -v zypper >/dev/null 2>&1; then
      run_privileged zypper install -y git tmux curl jq lsof util-linux coreutils
    fi
  elif [ "$NO_DEPS" -eq 0 ]; then
    echo "Note: missing optional/recommended tools: ${missing[*]}"
    if [ -n "$cmd" ]; then
      echo "Install them anytime with: sudo sh -c '$cmd' (or re-run with --with-deps)"
    fi
  fi
}

remove_marker_block() {
  local file="$1"
  local start_marker="$2"
  local end_marker="$3"
  [ -f "$file" ] || return 0
  grep -qF "$start_marker" "$file" || return 0
  local tmp
  tmp="$(mktemp)"
  awk -v s="$start_marker" -v e="$end_marker" '
    $0 == s { skip=1; next }
    $0 == e { skip=0; next }
    !skip { print }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}

upsert_marker_block() {
  local file="$1"
  local start_marker="$2"
  local end_marker="$3"
  local body="$4"
  mkdir -p "$(dirname "$file")"
  touch "$file"
  remove_marker_block "$file" "$start_marker" "$end_marker"
  {
    printf '\n%s\n%s\n%s\n' "$start_marker" "$body" "$end_marker"
  } >> "$file"
}

SKILL_TARGETS=(
  "$HOME/.agents/skills/autonomous-loop"
  "$HOME/.claude/skills/autonomous-loop"
  "$HOME/.gemini/antigravity/skills/autonomous-loop"
)

if [ "$UNINSTALL" -eq 1 ]; then
  echo "Uninstalling autonomous-loop links..."
  for target in "${SKILL_TARGETS[@]}"; do
    if [ -L "$target" ]; then
      rm -f "$target"
      echo "  removed symlink $target"
    fi
  done
  for name in aloop autonomous-loop; do
    if [ -L "$BIN_DIR/$name" ] || [ -f "$BIN_DIR/$name" ]; then
      rm -f "$BIN_DIR/$name"
      echo "  removed $BIN_DIR/$name"
    fi
  done
  for rule_file in "$HOME/AGENTS.md" "$HOME/.claude/CLAUDE.md"; do
    remove_marker_block "$rule_file" "# >>> autonomous-loop >>>" "# <<< autonomous-loop <<<"
  done
  for rc_file in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.profile"; do
    remove_marker_block "$rc_file" "# >>> autonomous-loop PATH >>>" "# <<< autonomous-loop PATH <<<"
  done
  if [ "$PURGE" -eq 1 ]; then
    if [ -d "$INSTALL_DIR" ] && [ "$INSTALL_DIR" = "$DEFAULT_INSTALL_DIR" ]; then
      rm -rf "$INSTALL_DIR"
      echo "  purged $INSTALL_DIR"
    else
      echo "  skipped purge (only removes default managed path $DEFAULT_INSTALL_DIR; remove $INSTALL_DIR manually if desired)"
    fi
  fi
  echo "Uninstall complete."
  exit 0
fi

install_deps_if_requested

LOCAL_REPO=""
if LOCAL_REPO="$(detect_local_repo)"; then
  :
elif [ "$FORCE_LOCAL" -eq 1 ]; then
  echo "--local specified, but SKILL.md / scripts/init_loop.sh not found next to install.sh." >&2
  exit 1
fi

if [ -n "$LOCAL_REPO" ]; then
  REPO_DIR="$LOCAL_REPO"
  echo "Using local autonomous-loop repo: $REPO_DIR"
else
  if ! command -v git >/dev/null 2>&1; then
    echo "git is required to clone autonomous-loop. Install git or re-run with --with-deps." >&2
    exit 1
  fi
  mkdir -p "$(dirname "$INSTALL_DIR")"
  if [ -d "$INSTALL_DIR/.git" ]; then
    echo "Updating existing checkout in $INSTALL_DIR..."
    git -C "$INSTALL_DIR" pull --ff-only
  elif [ -e "$INSTALL_DIR" ]; then
    echo "Target directory $INSTALL_DIR already exists and is not a git repo. Pass --dir <path>." >&2
    exit 1
  else
    echo "Cloning autonomous-loop ($BRANCH) into $INSTALL_DIR..."
    git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$INSTALL_DIR"
  fi
  REPO_DIR="$(cd "$INSTALL_DIR" && pwd)"
fi

chmod +x "$REPO_DIR/scripts/init_loop.sh" \
         "$REPO_DIR/scripts/loop_driver.sh" \
         "$REPO_DIR/scripts/status.sh" \
         "$REPO_DIR/scripts/aloop" \
         "$REPO_DIR/install.sh"

echo "Linking skill into agent directories..."
for target in "${SKILL_TARGETS[@]}"; do
  mkdir -p "$(dirname "$target")"
  if [ -L "$target" ]; then
    current="$(resolve_path "$target" 2>/dev/null || true)"
    if [ "$current" = "$REPO_DIR" ]; then
      echo "  ok     $target"
    else
      ln -sfn "$REPO_DIR" "$target"
      echo "  update $target -> $REPO_DIR"
    fi
  elif [ -e "$target" ]; then
    backup="${target}.bak.$(date +%Y%m%d%H%M%S)"
    mv "$target" "$backup"
    ln -sfn "$REPO_DIR" "$target"
    echo "  link   $target -> $REPO_DIR (backed up existing to $backup)"
  else
    ln -sfn "$REPO_DIR" "$target"
    echo "  link   $target -> $REPO_DIR"
  fi
done

mkdir -p "$BIN_DIR"
ln -sfn "$REPO_DIR/scripts/aloop" "$BIN_DIR/aloop"
ln -sfn "$REPO_DIR/scripts/aloop" "$BIN_DIR/autonomous-loop"
echo "Installed CLI: $BIN_DIR/aloop (and autonomous-loop)"

if [ "$WITH_RULES" -eq 1 ]; then
  RULE_BODY="For autonomous, overnight, or multi-step work, activate and strictly follow the \`autonomous-loop\` skill and \`.loop/PROTOCOL.md\`."
  for rule_file in "$HOME/AGENTS.md" "$HOME/.claude/CLAUDE.md"; do
    if [ -f "$rule_file" ] && grep -qi 'autonomous-loop' "$rule_file" && ! grep -qF '# >>> autonomous-loop >>>' "$rule_file"; then
      echo "  ok     $rule_file already mentions autonomous-loop"
    else
      upsert_marker_block "$rule_file" "# >>> autonomous-loop >>>" "# <<< autonomous-loop <<<" "$RULE_BODY"
      echo "  rules  updated $rule_file"
    fi
  done
fi

case ":$PATH:" in
  *":$BIN_DIR:"*)
    ;;
  *)
    if [ "$NO_SHELL_RC" -eq 0 ]; then
      PATH_LINE="export PATH=\"$BIN_DIR:\$PATH\""
      updated_rc=0
      for rc_file in "$HOME/.bashrc" "$HOME/.zshrc"; do
        if [ -f "$rc_file" ]; then
          upsert_marker_block "$rc_file" "# >>> autonomous-loop PATH >>>" "# <<< autonomous-loop PATH <<<" "$PATH_LINE"
          echo "  path   added $BIN_DIR to $rc_file"
          updated_rc=1
        fi
      done
      if [ "$updated_rc" -eq 0 ]; then
        upsert_marker_block "$HOME/.profile" "# >>> autonomous-loop PATH >>>" "# <<< autonomous-loop PATH <<<" "$PATH_LINE"
        echo "  path   added $BIN_DIR to $HOME/.profile"
      fi
      echo "Run: export PATH=\"$BIN_DIR:\$PATH\" (or open a new shell) to use 'aloop' immediately."
    else
      echo "Add $BIN_DIR to your PATH: export PATH=\"$BIN_DIR:\$PATH\""
    fi
    ;;
esac

echo
AUTONOMOUS_LOOP_BIN_DIR="$BIN_DIR" "$REPO_DIR/scripts/aloop" doctor || true
echo
echo "Ready! Inside any project run:"
echo "  aloop init ."
echo "  aloop run . --tmux"
