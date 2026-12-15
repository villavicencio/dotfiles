#!/usr/bin/env bash
#
# install_dv_sync_agents.sh — install the LaunchAgent that keeps ~/.agents/skills/dv in step
# with Claude Code's installed dv release (VIL-1725; docs/reference/dv-sync-agents.md).
#
# Personal MacBook only, run by hand: ./install and dotbot-conf/*.yaml don't call it.
#
#   install_dv_sync_agents.sh              install (or reinstall) and load the job
#   install_dv_sync_agents.sh --render     print the rendered plist to stdout, change nothing
#   install_dv_sync_agents.sh --uninstall  unload the job and remove what install made
#   --home PATH / --brew-prefix PATH       override $HOME / $BREW_PREFIX (absolute paths)
#
# Install, each step idempotent: copies bin/dv-sync-agents and bin/dv-update to
# ~/Library/Application Support/dv-sync-agents/ (the job runs from a copy, so a branch switch
# here can't break it), links ~/.local/bin/dv-update to that copy, writes
# ~/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist (runs at load and daily at
# 09:17 local time) and (re)loads it. Uninstall leaves ~/.agents/skills/dv, its backups and
# the logs alone. DOTFILES_DRY_RUN=1 prints what would happen and changes nothing.
# DV_SYNC_LAUNCHCTL overrides launchctl (for tests).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)" || { echo "Error: cannot resolve the repo path" >&2; exit 1; }
LABEL="com.dvillavicencio.dv-sync-agents"
TPL="$REPO/helpers/$LABEL.plist.in"
home="${HOME:-}"
brew_prefix="${BREW_PREFIX:-}"
mode=install
LAUNCHCTL="${DV_SYNC_LAUNCHCTL:-launchctl}"

usage_err() { echo "Error: $1" >&2; echo "usage: $0 [--render|--uninstall] [--home PATH] [--brew-prefix PATH]" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --render)      mode=render; shift ;;
    --uninstall)   mode=uninstall; shift ;;
    --home)        [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--home needs a path"; home="$2"; shift 2 ;;
    --brew-prefix) [ $# -ge 2 ] && [ -n "$2" ] || usage_err "--brew-prefix needs a path"; brew_prefix="$2"; shift 2 ;;
    -h|--help)     sed -n '2,19p' "$0"; exit 0 ;;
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
DOMAIN="gui/$(id -u)"

if [ "$mode" = uninstall ]; then
  if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
    echo "[dry-run] would unload $LABEL and remove $PLIST, $LINK and $APPDIR"
    exit 0
  fi
  # A job that is loaded must unload before anything is removed; one that isn't is fine.
  if "$LAUNCHCTL" print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    "$LAUNCHCTL" bootout "$DOMAIN/$LABEL" || { echo "Error: $LABEL is loaded and launchctl bootout failed; nothing removed" >&2; exit 1; }
  fi
  rm -f "$PLIST"
  if [ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$APPDIR/dv-update" ]; then
    rm -f "$LINK"
  elif [ -e "$LINK" ] || [ -L "$LINK" ]; then
    echo "left $LINK: it is not the link this installer made"
  fi
  if [ -L "$APPDIR" ]; then
    echo "left $APPDIR: it is a symlink"
  elif [ -d "$APPDIR" ]; then
    rm -f "$APPDIR/dv-sync-agents" "$APPDIR/dv-update"
    if ! rmdir "$APPDIR" 2>/dev/null; then
      echo "left $APPDIR: it holds other files: $(find "$APPDIR" -mindepth 1 -maxdepth 1 -exec basename {} \; | tr '\n' ' ')"
    fi
  fi
  echo "removed $LABEL (the copy in ~/.agents/skills/dv, its backups and the logs are left)"
  exit 0
fi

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
if [ -e "$LINK" ] || [ -L "$LINK" ]; then
  if [ ! -L "$LINK" ] || [ "$(readlink "$LINK")" != "$APPDIR/dv-update" ]; then
    echo "Error: $LINK exists and is not this installer's link; leaving it" >&2; exit 1
  fi
fi

mkdir -p "$APPDIR" "$home/Library/LaunchAgents" "$home/Library/Logs" "$home/.local/bin" || exit 1
for f in dv-sync-agents dv-update; do
  if ! { cp "$REPO/bin/$f" "$APPDIR/$f" && chmod 755 "$APPDIR/$f"; }; then echo "Error: cannot copy $f" >&2; exit 1; fi
done
ln -sfn "$APPDIR/dv-update" "$LINK" || exit 1
render > "$PLIST" || { echo "Error: render failed" >&2; exit 1; }
if command -v plutil >/dev/null 2>&1; then
  plutil -lint "$PLIST" >/dev/null || { echo "Error: rendered plist failed plutil -lint" >&2; exit 1; }
fi
"$LAUNCHCTL" bootout "$DOMAIN/$LABEL" 2>/dev/null || true
"$LAUNCHCTL" bootstrap "$DOMAIN" "$PLIST" || { echo "Error: launchctl bootstrap failed" >&2; exit 1; }
echo "installed $LABEL: runs now and daily at 09:17; log ~/Library/Logs/dv-sync.log; dv-update linked at $LINK"
