#!/usr/bin/env bash
#
# render_hal_lmstudio.sh — render the tracked LM Studio launchd files for hal (VIL-1065).
#
# Opt-in and by hand: ./install and dotbot-conf/*.yaml don't call it. It installs, links and
# loads nothing; it only writes the rendered text. Where those files live on hal, who copies
# them and how: docs/reference/install-and-server.md, "LM Studio start-up files on hal".
#
#   render_hal_lmstudio.sh                 print the LaunchAgent to stdout
#   render_hal_lmstudio.sh --out DIR       write both plists into DIR (created if missing)
#
# The LaunchAgent template, server/dev.hal.lmstudio.plist.in, has two placeholders:
#   @HOME@         the home directory of the account that runs it (default: $HOME)
#   @BREW_PREFIX@  the Homebrew prefix (default: $BREW_PREFIX; no guess if unset)
# Override with --home PATH and --brew-prefix PATH. The wired-limit LaunchDaemon has nothing
# to substitute, so --out copies server/dev.hal.wired-limit.plist as it is. server/lms-up.sh
# is tracked byte for byte and needs no rendering.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
AGENT_TPL="$REPO/server/dev.hal.lmstudio.plist.in"
DAEMON_SRC="$REPO/server/dev.hal.wired-limit.plist"
home="${HOME:-}"
brew_prefix="${BREW_PREFIX:-}"
out=""

while [ $# -gt 0 ]; do
  case "$1" in
    --out)         out="${2:-}"; shift 2 || { echo "Error: --out needs a directory" >&2; exit 2; } ;;
    --home)        home="${2:-}"; shift 2 || { echo "Error: --home needs a path" >&2; exit 2; } ;;
    --brew-prefix) brew_prefix="${2:-}"; shift 2 || { echo "Error: --brew-prefix needs a path" >&2; exit 2; } ;;
    -h|--help)     sed -n '2,17p' "$0"; exit 0 ;;
    *)             echo "Error: unknown argument: $1" >&2; exit 2 ;;
  esac
done

for v in "$home" "$brew_prefix"; do
  case "$v" in
    /*) ;;
    *) echo "Error: home and Homebrew prefix must be absolute paths (set BREW_PREFIX or pass --brew-prefix); got '$v'" >&2; exit 2 ;;
  esac
  # sed's replacement text treats these as special.
  case "$v" in
    *'|'*|*'&'*|*'\'*) echo "Error: '|', '&' and '\\' are not allowed in a path: $v" >&2; exit 2 ;;
  esac
done

render() {
  sed -e "s|@HOME@|$home|g" -e "s|@BREW_PREFIX@|$brew_prefix|g" "$AGENT_TPL"
}

if [ -z "$out" ]; then
  render
  exit 0
fi

if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
  echo "[dry-run] would write $out/dev.hal.lmstudio.plist and $out/dev.hal.wired-limit.plist"
  exit 0
fi

mkdir -p "$out" || exit 1
render > "$out/dev.hal.lmstudio.plist" || exit 1
cp "$DAEMON_SRC" "$out/dev.hal.wired-limit.plist" || exit 1
echo "wrote $out/dev.hal.lmstudio.plist and $out/dev.hal.wired-limit.plist"
