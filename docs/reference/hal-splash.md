# hal Splash

Splash serves Muse Glimmer 1.5 by default on `127.0.0.1:8000`.
The Qwen Lead name, slot and `local_qwen` routing key keep their existing names.

Everything runs as `david`, who owns Homebrew's folder (`brew --prefix`) and must stay logged in at hal's desktop. Install `brew/Brewfile.server` before installing or updating Splash.
`server/splash-up.sh` is a copy of the live `~/bin/splash-up.sh`; `server/dev.hal.splash.plist.in` is a template of the live `~/Library/LaunchAgents/dev.hal.splash.plist`. Change each tracked file together with its live counterpart; `./install` does not install the LaunchAgent.
The key must be on its own line in `~/.hermes/.env` as `SPLASH_API_KEY=value`, with no `export` and no trailing comment.

## Install by hand after a rebuild
From the dotfiles clone on hal, run this block as `david`; any failure stops it:
```sh
set -euo pipefail
mkdir -p "$HOME/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
stage="$(mktemp -d)"
cp server/splash-up.sh "$stage/splash-up.sh"
sed "s|@HOME@|$HOME|g" server/dev.hal.splash.plist.in > "$stage/dev.hal.splash.plist"
plutil -lint "$stage/dev.hal.splash.plist"
for live in "$HOME/bin/splash-up.sh" "$HOME/Library/LaunchAgents/dev.hal.splash.plist"; do
  [ ! -e "$live" ] || cp "$live" "$live.bak"
done
cp "$stage/splash-up.sh" "$HOME/bin/splash-up.sh"
chmod 700 "$HOME/bin/splash-up.sh"
cp "$stage/dev.hal.splash.plist" "$HOME/Library/LaunchAgents/dev.hal.splash.plist"
job="gui/$(id -u)/dev.hal.splash"
if launchctl print "$job" >/dev/null 2>&1; then
  launchctl bootout "$job"
  deadline=$((SECONDS + 30))
  while launchctl print "$job" >/dev/null 2>&1; do
    [ "$SECONDS" -lt "$deadline" ] || { echo "Splash job did not unload within 30 seconds" >&2; exit 1; }; sleep 1
  done
fi
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/dev.hal.splash.plist"
deadline=$((SECONDS + 1200))
until curl -fsS http://127.0.0.1:8000/health; do
  [ "$SECONDS" -lt "$deadline" ] || { echo "Splash did not become healthy within 20 minutes" >&2; exit 1; }; sleep 10
done
```
Restore an existing installation by copying each `.bak` over its original path and reloading the job. The first start downloads the model; the health poll allows 20 minutes.

## Switch models

Run as `david` after local jobs have finished. Both choices retain the other model's served names as aliases.

- Back to Qwen: `echo qwen > ~/.config/hal-splash-model && launchctl kickstart -k gui/$(id -u)/dev.hal.splash`
- Muse Glimmer again: `rm ~/.config/hal-splash-model && launchctl kickstart -k gui/$(id -u)/dev.hal.splash`

## Update
First check that Splash is idle, then run this block as `david`; launchd restarts the killed job:
```sh
set -euo pipefail
brew upgrade incoai/tap/splash
job="gui/$(id -u)/dev.hal.splash"
old_pid="$(launchctl print "$job" | sed -n 's/^[[:space:]]*pid = \([0-9][0-9]*\).*/\1/p')"
[ -n "$old_pid" ] || { echo "Splash has no running pid" >&2; exit 1; }
launchctl kill TERM "$job"
new_pid=""; deadline=$((SECONDS + 60))
while [ -z "$new_pid" ] || [ "$new_pid" = "$old_pid" ]; do
  [ "$SECONDS" -lt "$deadline" ] || { echo "Splash did not get a new pid within 60 seconds" >&2; exit 1; }; sleep 1
  new_pid="$(launchctl print "$job" 2>/dev/null | sed -n 's/^[[:space:]]*pid = \([0-9][0-9]*\).*/\1/p' || true)"
done
deadline=$((SECONDS + 1200))
until curl -fsS http://127.0.0.1:8000/health; do
  [ "$SECONDS" -lt "$deadline" ] || { echo "Splash did not become healthy within 20 minutes" >&2; exit 1; }; sleep 10
done
```
