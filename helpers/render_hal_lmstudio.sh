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
# Exit status is non-zero on any failure (bad argument, missing template, failed write).
#
# The LaunchAgent template, server/dev.hal.lmstudio.plist.in, has two placeholders:
#   @HOME@         the home directory of the account that runs it (default: $HOME)
#   @BREW_PREFIX@  the Homebrew prefix (default: $BREW_PREFIX; no guess if unset)
# Override with --home PATH and --brew-prefix PATH. The wired-limit LaunchDaemon has nothing
# to substitute, so --out copies server/dev.hal.wired-limit.plist as it is. server/lms-up.sh
# is tracked byte for byte and needs no rendering. --home and --brew-prefix values may not
# contain a newline or any of & < > " ' | \ (the template is a plain substitution, not escaped).
# --out refuses to write over a destination that is a symlink.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)" || { echo "Error: cannot resolve the repo path" >&2; exit 1; }
AGENT_TPL="$REPO/server/dev.hal.lmstudio.plist.in"
DAEMON_SRC="$REPO/server/dev.hal.wired-limit.plist"
home="${HOME:-}"
brew_prefix="${BREW_PREFIX:-}"
out=""
out_set=0

usage_err() { echo "Error: $1" >&2; echo "usage: $0 [--out DIR] [--home PATH] [--brew-prefix PATH]" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --out)         [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--out needs a non-empty directory"; out="$2"; out_set=1; shift 2 ;;
    --home)        [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--home needs a path"; home="$2"; shift 2 ;;
    --brew-prefix) [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--brew-prefix needs a path"; brew_prefix="$2"; shift 2 ;;
    -h|--help)     sed -n '2,21p' "$0" || exit 1; exit 0 ;;
    *)             usage_err "unknown argument: $1" ;;
  esac
done

for v in "$home" "$brew_prefix"; do
  case "$v" in
    /*) ;;
    *) usage_err "home and Homebrew prefix must be absolute paths (set BREW_PREFIX or pass --brew-prefix); got '$v'" ;;
  esac
  case "$v" in
    *'|'*|*'&'*|*'\'*|*'<'*|*'>'*|*'"'*|*"'"*|*$'\n'*) usage_err "home and Homebrew prefix may not contain a newline or any of & < > \" ' | \\: $v" ;;
  esac
done

[ -f "$AGENT_TPL" ] || { echo "Error: template missing: $AGENT_TPL" >&2; exit 1; }
[ -f "$DAEMON_SRC" ] || { echo "Error: file missing: $DAEMON_SRC" >&2; exit 1; }

render() {
  sed -e "s|@HOME@|$home|g" -e "s|@BREW_PREFIX@|$brew_prefix|g" "$AGENT_TPL"
}

if [ "$out_set" = 0 ]; then
  render
  exit $?
fi

if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
  echo "[dry-run] would write $out/dev.hal.lmstudio.plist and $out/dev.hal.wired-limit.plist"
  exit 0
fi

mkdir -p "$out" || exit 1
for f in dev.hal.lmstudio.plist dev.hal.wired-limit.plist; do
  if [ -L "$out/$f" ]; then
    echo "Error: $out/$f is a symlink; refusing to write over it" >&2
    exit 1
  fi
done
render > "$out/dev.hal.lmstudio.plist" || { echo "Error: render failed" >&2; exit 1; }
cp "$DAEMON_SRC" "$out/dev.hal.wired-limit.plist" || exit 1
echo "wrote $out/dev.hal.lmstudio.plist and $out/dev.hal.wired-limit.plist"
