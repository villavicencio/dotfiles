#!/usr/bin/env bash
# Install hal's OpenCode phone-route LaunchAgent. Run on hal as david.
set -euo pipefail

[ "$(scutil --get LocalHostName)" = hal ] || { echo 'Error: run on hal' >&2; exit 1; }
[ "$(id -un)" = david ] || { echo 'Error: run as david' >&2; exit 1; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BREW_PREFIX=${BREW_PREFIX:-$(brew --prefix 2>/dev/null)}
[ -x "$BREW_PREFIX/bin/opencode" ] && [ -x "$BREW_PREFIX/bin/jq" ] || { echo 'Error: opencode and jq are required' >&2; exit 1; }
SCRIPT="$HOME/bin/opencode-route.sh"
PLIST="$HOME/Library/LaunchAgents/dev.hal.opencode-route.plist"
if [ "${DOTFILES_DRY_RUN:-0}" = 1 ]; then
  echo "[dry-run] would install $SCRIPT and load $PLIST"
  exit 0
fi
mkdir -p "$HOME/bin" "${PLIST%/*}"
install -m 755 "$ROOT/server/opencode-route.sh" "$SCRIPT"
sed -e "s|@HOME@|$HOME|g" -e "s|@BREW_PREFIX@|$BREW_PREFIX|g" \
  "$ROOT/server/dev.hal.opencode-route.plist.in" >"$PLIST.new"
plutil -lint "$PLIST.new" >/dev/null
mv "$PLIST.new" "$PLIST"
DOMAIN="gui/$(id -u)"
launchctl bootout "$DOMAIN/dev.hal.opencode-route" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"
