# hal Splash

Splash runs hal's local Qwen inference server on `127.0.0.1:8000`.

- `brew/Brewfile.server` installs the trusted `incoai/tap/splash` formula on macOS 26+.
- `server/splash-up.sh` starts Qwen and reads `SPLASH_API_KEY` from `~/.hermes/.env` at run time.
- `server/dev.hal.splash.plist` is the launchd job that keeps Splash running.

The tracked script and plist are copies of hal's live `~/bin/splash-up.sh` and `~/Library/LaunchAgents/dev.hal.splash.plist`, not installer inputs; `./install` does not install the LaunchAgent. Change both copies together.

## Install by hand after a rebuild
From the dotfiles clone on hal, copy both files and set the script mode:
```sh
cp server/splash-up.sh ~/bin/splash-up.sh
cp server/dev.hal.splash.plist ~/Library/LaunchAgents/dev.hal.splash.plist
chmod 700 ~/bin/splash-up.sh
```
Ensure `SPLASH_API_KEY` is present in `~/.hermes/.env`, then load and check the job:
```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.hal.splash.plist
curl http://127.0.0.1:8000/health
```
The first start downloads the model, so health can take a while to become ready.

## Update
First check that Qwen is idle. Upgrade Splash and terminate its job; launchd restarts it:
```sh
brew upgrade incoai/tap/splash
launchctl kill TERM gui/$(id -u)/dev.hal.splash
```
