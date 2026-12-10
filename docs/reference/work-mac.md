# Work Mac

Moved out of the always-loaded `CLAUDE.md` on 2026-10-22 (VIL-402), word for word except
for heading levels. `CLAUDE.md` keeps the one-line rules and points here.

## Setting up the work Mac

1. Clone this repo (recommended: `~/Projects/Personal/dotfiles`)
2. Verify architecture: `uname -m` must print `arm64` (check iTerm2 is not set to "Open using Rosetta")
3. Set the local origin before installing, so the work-only Maccy cask is selected:
   ```bash
   git remote set-url origin git@github-work:villavicencio/dotfiles.git
   ```
   The `github-work` alias avoids Tailscale MagicDNS routing GitHub SSH through the home Mac.
4. Run `./install`
5. Clear stale completions: `rm ~/.zcompdump && exec zsh`
6. Create `~/.gitconfig.local`:
   ```ini
   [user]
       email = <your-work-email>
   ```
7. Create `~/env.sh` with required corporate Vertex AI overrides:
   ```bash
   export GOOGLE_APPLICATION_CREDENTIALS=~/Downloads/<service-account-key>.json
   export ANTHROPIC_VERTEX_PROJECT_ID=<corp-gcp-project>
   export CLAUDE_CODE_USE_VERTEX=1
   export CLOUD_ML_REGION=us-east5
   ```
   Note: don't set `CLOUDSDK_PYTHON=/usr/bin/python3` here any more, and remove that line from
   an existing `~/env.sh`. The system Python is 3.9, which gcloud now refuses to run on, and
   `~/env.sh` is sourced after `zsh/zshenv`, so the line overrides the interpreter `zshenv`
   picks (the first of `python3.11` to `python3.14` on PATH). The line was there because the
   corporate proxy's SSL interception broke Homebrew Python while the system Python trusted
   the corporate CA through the Keychain. Whether gcloud on a Homebrew Python gets through
   the proxy has not been tested on the work Mac. After removing the line, run
   `unset CLOUDSDK_PYTHON && exec zsh` (a shell started from the old one inherits the old
   value), confirm `echo $CLOUDSDK_PYTHON` no longer prints `/usr/bin/python3`, then check
   one network call, such as `gcloud projects list`.
8. Add GitHub domains to `/etc/hosts` (Tailscale MagicDNS intercepts DNS):
   ```
   140.82.114.4    github.com
   140.82.114.10   codeload.github.com
   185.199.108.133 objects.githubusercontent.com
   185.199.108.133 raw.githubusercontent.com
   ```
