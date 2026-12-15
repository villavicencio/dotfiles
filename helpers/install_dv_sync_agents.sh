#!/usr/bin/env bash
#
# install_dv_sync_agents.sh — install the LaunchAgent that keeps ~/.agents/skills/dv in step
# with Claude Code's installed dv release (VIL-1725; docs/reference/dv-sync-agents.md).
#
# Personal MacBook only, run by hand: ./install and dotbot-conf/*.yaml don't call it.
#
#   install_dv_sync_agents.sh              install (or reinstall) and load the job
#   install_dv_sync_agents.sh --render     print the rendered plist to stdout, change nothing
#   --home PATH / --brew-prefix PATH       override $HOME / $BREW_PREFIX (absolute paths)
#
# Install, each step idempotent: copies bin/dv-sync-agents and bin/dv-update to
# ~/Library/Application Support/dv-sync-agents/ (the job runs from a copy, so a branch switch
# here can't break it), links ~/.local/bin/dv-update to that copy, writes
# ~/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist (runs at load and daily at
# 09:17 local time) and (re)loads it. An ownership marker records what this installer created.
# Existing targets require that marker and matching content (scripts must also be executable);
# anything else is refused, never overwritten. DOTFILES_DRY_RUN=1 previews.
# DV_SYNC_LAUNCHCTL overrides launchctl (for tests).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)" || { echo "Error: cannot resolve the repo path" >&2; exit 1; }
LABEL="com.dvillavicencio.dv-sync-agents"
TPL="$REPO/helpers/$LABEL.plist.in"
home="${HOME:-}"
brew_prefix="${BREW_PREFIX:-}"
mode=install
LAUNCHCTL="${DV_SYNC_LAUNCHCTL:-launchctl}"

usage_err() { echo "Error: $1" >&2; echo "usage: $0 [--render] [--home PATH] [--brew-prefix PATH]" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --render)      mode=render; shift ;;
    --home)        [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--home needs a path"; home="$2"; shift 2 ;;
    --brew-prefix) [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--brew-prefix needs a path"; brew_prefix="$2"; shift 2 ;;
    -h|--help)     sed -n '2,17p' "$0"; exit 0 ;;
    *)             usage_err "unknown argument: $1" ;;
  esac
done

for v in "$home" "$brew_prefix"; do
  case "$v" in /*) ;; *) usage_err "home and Homebrew prefix must be absolute paths (set BREW_PREFIX or pass --brew-prefix); got '$v'" ;; esac
  # shellcheck disable=SC1003
  case "$v" in
    *'|'*|*'&'*|*'\'*|*'<'*|*'>'*|*'"'*|*"'"*|*$'\n'*) usage_err "home and Homebrew prefix may not contain a newline or any of & < > \" ' | \\: $v" ;;
  esac
done
[ -f "$TPL" ] || { echo "Error: template missing: $TPL" >&2; exit 1; }

render() { sed -e "s|@HOME@|$home|g" -e "s|@BREW_PREFIX@|$brew_prefix|g" "$TPL"; }

if [ "$mode" = render ]; then render; exit $?; fi

APPDIR="$home/Library/Application Support/dv-sync-agents"
PLIST="$home/Library/LaunchAgents/$LABEL.plist"
LINK="$home/.local/bin/dv-update"
MARKER="$APPDIR/.dv-sync-installer"
DOMAIN="gui/$(id -u)"

[ "$(uname -s)" = Darwin ] || { echo "Error: the LaunchAgent is for the personal MacBook only (this is $(uname -s))" >&2; exit 1; }
for f in dv-sync-agents dv-update; do
  [ -x "$REPO/bin/$f" ] || { echo "Error: $REPO/bin/$f missing or not executable" >&2; exit 1; }
done
if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
  echo "[dry-run] would copy bin/dv-sync-agents and bin/dv-update to $APPDIR, link $LINK, write $PLIST and load $LABEL"
  exit 0
fi
for d in "$PLIST" "$APPDIR/dv-sync-agents" "$APPDIR/dv-update"; do
  if [ -L "$d" ]; then echo "Error: $d is a symlink; refusing to write over it" >&2; exit 1; fi
done
if [ -L "$APPDIR" ]; then echo "Error: $APPDIR is a symlink; refusing to write through it" >&2; exit 1; fi
OWNED=0
if [ -L "$MARKER" ]; then echo "Error: $MARKER is a symlink; refusing to trust it" >&2; exit 1; fi
if [ -e "$MARKER" ]; then
  if [ ! -f "$MARKER" ] || [ "$(cat "$MARKER")" != "dv-sync-agents-installer-v1" ]; then
    echo "Error: $MARKER is not this installer's ownership marker; refusing to use it" >&2; exit 1
  fi
  OWNED=1
fi
if [ "$OWNED" -eq 0 ]; then
  for d in "$APPDIR/dv-sync-agents" "$APPDIR/dv-update" "$PLIST" "$LINK"; do
    if [ -e "$d" ] || [ -L "$d" ]; then
      echo "Error: $d exists without this installer's ownership marker; refusing to overwrite it" >&2; exit 1
    fi
  done
fi
if [ -e "$LINK" ] || [ -L "$LINK" ]; then
  if [ ! -L "$LINK" ] || [ "$(readlink "$LINK")" != "$APPDIR/dv-update" ]; then
    echo "Error: $LINK exists and is not this installer's link; leaving it" >&2; exit 1
  fi
fi
for f in dv-sync-agents dv-update; do
  if [ -e "$APPDIR/$f" ]; then
    if [ ! -f "$APPDIR/$f" ] || ! cmp -s "$REPO/bin/$f" "$APPDIR/$f"; then
      echo "Error: $APPDIR/$f differs from what this installer would install; refusing to overwrite it" >&2; exit 1
    fi
    if [ ! -x "$APPDIR/$f" ]; then
      echo "Error: $APPDIR/$f is not executable; refusing to change its mode" >&2; exit 1
    fi
  fi
done
if [ -e "$PLIST" ]; then
  if [ ! -f "$PLIST" ]; then
    echo "Error: $PLIST exists and is not a regular file; refusing to overwrite it" >&2; exit 1
  fi
  if ! render | cmp -s - "$PLIST"; then
    echo "Error: $PLIST differs from what this installer would install; refusing to overwrite it" >&2; exit 1
  fi
fi

mkdir -p "$APPDIR" "$home/Library/LaunchAgents" "$home/Library/Logs" "$home/.local/bin" || exit 1
if [ ! -e "$MARKER" ]; then
  printf '%s\n' 'dv-sync-agents-installer-v1' > "$MARKER" || { echo "Error: cannot write $MARKER" >&2; exit 1; }
fi
for f in dv-sync-agents dv-update; do
  if [ ! -e "$APPDIR/$f" ]; then
    if ! { cp "$REPO/bin/$f" "$APPDIR/$f" && chmod 755 "$APPDIR/$f"; }; then echo "Error: cannot copy $f" >&2; exit 1; fi
  fi
done
if [ ! -e "$LINK" ] && [ ! -L "$LINK" ]; then
  ln -s "$APPDIR/dv-update" "$LINK" || exit 1
fi
if [ ! -e "$PLIST" ]; then
  render > "$PLIST" || { echo "Error: render failed" >&2; exit 1; }
fi
if command -v plutil >/dev/null 2>&1; then
  plutil -lint "$PLIST" >/dev/null || { echo "Error: rendered plist failed plutil -lint" >&2; exit 1; }
fi
"$LAUNCHCTL" bootout "$DOMAIN/$LABEL" 2>/dev/null || true
"$LAUNCHCTL" bootstrap "$DOMAIN" "$PLIST" || { echo "Error: launchctl bootstrap failed" >&2; exit 1; }
echo "installed $LABEL: runs now and daily at 09:17; log ~/Library/Logs/dv-sync.log; dv-update linked at $LINK"
