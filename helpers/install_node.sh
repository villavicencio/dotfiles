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

# The version global packages are migrated from: the one active before this
# run. `nvm current` says `system` whenever the first `node` on PATH is outside
# $NVM_DIR, and that includes ~/.local/bin/node, the symlink this script makes
# into an nvm tree (zshenv puts ~/.local/bin ahead of nvm's bin). So ask that
# node where its binary really is, and name the nvm version when it is one.
previous_version=$(nvm current)
if [ "$previous_version" = "system" ]; then
  nvm_versions_dir="$(cd "$NVM_DIR" && pwd -P)/versions/node"
  if ! node_exec=$(node -p 'process.execPath'); then
    echo "install_node: nvm reports a system node ($(command -v node || echo 'not on PATH')), but it could not be run to find where it lives; not guessing which version to migrate global packages from" >&2
    exit 1
  fi
  case "$node_exec" in
    "$nvm_versions_dir"/v*/bin/node)
      previous_version=${node_exec#"$nvm_versions_dir"/}
      previous_version=${previous_version%%/*}
      ;;
  esac
fi

# A run whose migration failed leaves the version it was migrating from in this
# file, and the next run migrates from it again. Without it a retry can start
# on the pinned version (`nvm install` creates the default alias itself when
# there is none) and take the skip branch below. A recorded version that is no
# longer installed is dropped, with a warning, so it cannot fail every run.
pending_migration="$NVM_DIR/.install-node-migrate-from"
if [ -s "$pending_migration" ]; then
  recorded_version=$(cat "$pending_migration")
  if [ "$recorded_version" = "system" ] || [ "$(nvm version "$recorded_version" || true)" != "N/A" ]; then
    echo "resuming the global-package migration from $recorded_version"
    previous_version=$recorded_version
  else
    echo "install_node: dropping the recorded migration source $recorded_version: it is no longer installed" >&2
  fi
fi
if [ "$previous_version" != "none" ]; then
  printf '%s\n' "$previous_version" > "$pending_migration"
fi

nvm install $NODE_VERSION
target_version=$(nvm version "$NODE_VERSION")

# Put the pinned tree first on PATH, ahead of ~/.local/bin, whose symlinks still
# point at the previous version until the end of this script. Every npm call
# below then installs into the pinned version, and `nvm current` reports it.
export PATH="$NVM_DIR/versions/node/$target_version/bin:$PATH"
hash -r

# Migrate global packages only when a different version was active before.
# `nvm reinstall-packages` refuses to copy from the active version ("Can not
# reinstall packages from the current version of node", exit 2), which failed
# this step under `set -e` on every re-run with node already at the pin.
# `none` (no node before this run) has nothing to migrate either.
if [ "$previous_version" = "none" ] || [ "$previous_version" = "$target_version" ]; then
  echo "no global packages to migrate (node before: $previous_version, pinned: $target_version)"
else
  nvm reinstall-packages "$previous_version"
fi
rm -f "$pending_migration"

# Move the default alias only after the migration: nvm.sh activates the default
# when it is sourced, so a run that fails above starts the next one on the
# previous version again and repeats the migration instead of skipping it.
nvm alias default $NODE_VERSION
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
