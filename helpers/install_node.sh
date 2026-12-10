#!/bin/bash
# fail-fast so a broken `nvm install` / `npm install -g` cannot fall through
# to the symlink refresh below — stale links into a non-existent node tree
# would otherwise look like a successful install to Dotbot.
set -eo pipefail

. ./zsh/zshenv

# Dry-run guard sits after zshenv (so $NODE_VERSION interpolates) but before
# NVM sourcing, so `./install --dry-run` on a fresh machine without NVM yet
# doesn't error on a missing nvm.sh before printing the preview.
if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
  echo "[dry-run] would nvm install $NODE_VERSION + refresh ~/.local/bin symlinks"
  exit 0
fi

. $NVM_DIR/nvm.sh

current_version=$(nvm current)

nvm install $NODE_VERSION
nvm alias default $NODE_VERSION

# Migrate global packages only from a different, previously active version.
# When node was already at the pinned version, `nvm install` just re-activates
# it, and `nvm reinstall-packages` then refuses to copy from the active version
# ("Can not reinstall packages from the current version of node", exit 2),
# which failed the whole step under `set -e`. `none` (no node before this run)
# has nothing to migrate either. The comparison is nvm's own: the version
# active before the install against the one active after it. Both read
# `system` when ~/.local/bin/node (the symlink made below) is ahead of nvm's
# bin on PATH, and nvm refuses that the same way, so compare what `nvm current`
# reports instead of resolving $NODE_VERSION.
active_version=$(nvm current)
if [ "$current_version" = "none" ] || [ "$current_version" = "$active_version" ]; then
  echo "no global packages to migrate (node before: $current_version, now: $active_version)"
else
  nvm reinstall-packages "$current_version"
fi
nvm install-latest-npm

sed 's/#.*//' npm/npm-requirements.txt | xargs npm install -g

# Refresh ~/.local/bin/{node,npm,npx} symlinks pointing at the managed NVM
# version. Non-zsh subshells (Claude Code plugin hooks, Starship custom modules,
# any tool shelling out via /bin/sh or bash) never run zshrc and therefore miss
# NVM's lazy loader — they fall back to whatever bare `node` resolves to on the
# base PATH. Seeding ~/.local/bin (ahead of /usr/local/bin via zshenv's
# LOCAL_SHARE_BIN) with the correct binaries is the defensive mitigation.
# Pinned to NODE_VERSION so every install_node.sh run refreshes these to match.
NODE_BIN="$NVM_DIR/versions/node/v$NODE_VERSION/bin"
LOCAL_BIN="$HOME/.local/bin"
mkdir -p "$LOCAL_BIN"
for bin in node npm npx; do
  ln -sf "$NODE_BIN/$bin" "$LOCAL_BIN/$bin"
done
