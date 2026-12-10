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
   Note: don't set `CLOUDSDK_PYTHON=/usr/bin/python3` here, and remove that line from an
   existing `~/env.sh`. The system Python is 3.9, which gcloud refuses to run on, and
   `~/env.sh` is sourced after `zsh/zshenv`, so the line overrides the interpreter `zshenv`
   picks (the first of `python3.11`, `python3.12`, `python3.13`, `python3.14` on PATH; gcloud
   also supports 3.10, which `zshenv` does not pick, so set `CLOUDSDK_PYTHON` to it yourself
   if that is the only one installed). After removing it, run
   `unset CLOUDSDK_PYTHON && exec zsh`: a shell started from the old one inherits the old
   value.

   The old line was there because the corporate proxy intercepts SSL and Homebrew Python
   does not trust its CA. Give gcloud the CA through its own config instead. The last command
   sets the active gcloud configuration only, so run it once per gcloud configuration you use
   (with only the default configuration, that is once). The export goes to a `.new` file first, so a
   failed export leaves an existing bundle and the gcloud setting as they were:
   ```bash
   mkdir -p ~/.config/ssl
   security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain /Library/Keychains/System.keychain > ~/.config/ssl/combined-ca-bundle.pem.new \
     && grep -q 'BEGIN CERTIFICATE' ~/.config/ssl/combined-ca-bundle.pem.new \
     && mv ~/.config/ssl/combined-ca-bundle.pem.new ~/.config/ssl/combined-ca-bundle.pem \
     && gcloud config set core/custom_ca_certs_file ~/.config/ssl/combined-ca-bundle.pem
   ```
   The bundle and the gcloud setting are machine-local; don't commit the bundle. Verified on
   the work Mac on 2026-12-10 (details:
   `docs/solutions/cross-machine/corporate-mac-ssl-and-tooling-setup.md`).
8. Add GitHub domains to `/etc/hosts` (Tailscale MagicDNS intercepts DNS):
   ```
   140.82.114.4    github.com
   140.82.114.10   codeload.github.com
   185.199.108.133 objects.githubusercontent.com
   185.199.108.133 raw.githubusercontent.com
   ```
