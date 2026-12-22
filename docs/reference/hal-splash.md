# hal Splash

Splash runs hal's local Qwen inference server on `127.0.0.1:8000`.

Everything runs as `david`, who owns `/opt/homebrew` and must stay logged in at hal's desktop. Install `brew/Brewfile.server` before installing or updating Splash.
`server/splash-up.sh` is a copy of the live `~/bin/splash-up.sh`; `server/dev.hal.splash.plist.in` is a template of the live `~/Library/LaunchAgents/dev.hal.splash.plist`. Change each tracked file together with its live counterpart; `./install` does not install the LaunchAgent.
The key must be on its own line in `~/.hermes/.env` as `SPLASH_API_KEY=value`, with no `export` and no trailing comment.

## Install by hand after a rebuild
From the dotfiles clone on hal, run this block as `david`; any failure stops it:
```sh
set -euo pipefail
mkdir -p "$HOME/bin" "$HOME/Library/LaunchAgents"
cp server/splash-up.sh "$HOME/bin/splash-up.sh"
chmod 700 "$HOME/bin/splash-up.sh"
sed "s|@HOME@|$HOME|g" server/dev.hal.splash.plist.in > "$HOME/Library/LaunchAgents/dev.hal.splash.plist"
job="gui/$(id -u)/dev.hal.splash"
if launchctl print "$job" >/dev/null 2>&1; then
  launchctl bootout "$job"
  deadline=$((SECONDS + 30))
  while launchctl print "$job" >/dev/null 2>&1; do
    [ "$SECONDS" -lt "$deadline" ] || { echo "Splash job did not unload within 30 seconds" >&2; exit 1; }
    sleep 1
  done
fi
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/dev.hal.splash.plist"
deadline=$((SECONDS + 1200))
until curl -fsS http://127.0.0.1:8000/health; do
  [ "$SECONDS" -lt "$deadline" ] || { echo "Splash did not become healthy within 20 minutes" >&2; exit 1; }
  sleep 10
done
```
The first start downloads the model; the health poll allows 20 minutes and uses HTTP failure handling.

## Update
First check that Qwen is idle, then run this block as `david`; launchd restarts the killed job:
```sh
set -euo pipefail
job="gui/$(id -u)/dev.hal.splash"
brew upgrade incoai/tap/splash && launchctl kill TERM "$job"
deadline=$((SECONDS + 1200))
until curl -fsS http://127.0.0.1:8000/health; do
  [ "$SECONDS" -lt "$deadline" ] || { echo "Splash did not become healthy within 20 minutes" >&2; exit 1; }
  sleep 10
done
```
