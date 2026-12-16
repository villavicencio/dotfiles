# Keeping ~/.agents/skills/dv in step with Claude Code's dv plugin (VIL-1725)

FreeMilk reads skills from `~/.agents/skills/`, not Claude Code's plugin cache, so a hand copy of the
`dv` plugin goes stale at every dv release. `bin/dv-sync-agents` copies the release Claude Code has
installed into `~/.agents/skills/dv`. Personal MacBook only; `./install` and Dotbot never install or load it.

**What it does**
- Source: `~/.claude/plugins/installed_plugins.json`, entry `dv@villavicencio-skills` (user scope): its
  `installPath` and `version`. No fallback to the marketplace checkout; a missing entry or path exits 1.
- Skips (silent, no log line) when `~/.agents/skills/dv/.dv-sync` names the same version and the live tree's
  hash equals both the marker's `tree=` line and the source's. A changed, added or removed file, or a changed exec bit, triggers a re-copy; empty folders are not compared.
- Otherwise copies the whole plugin folder (`skills/` needs `scripts/` two levels up; `.in_use` excluded)
  into `~/.agents/skills/.dv-sync-staging`, checks `scripts/dv_latest_check.py`, every `skills/*/SKILL.md`
  `metadata.version`, no symlinks, then swaps it in. A failure before the swap leaves the live copy as it was; if the final rename fails the script tries to move the old copy back and does not check that it worked.
- An existing `dv` without `.dv-sync` is a hand copy: it moves to `~/.agents/dv-backups/dv.<YYYYmmdd-HHMMSS>`
  (outside `skills/`, so an app scanning that folder never sees a second dv). It is never deleted.
  Other folders in `~/.agents/skills/` (Orca's skills) are never touched.
- Every sync, whether started by the LaunchAgent or manually by `dv-update`, holds an advisory lock on
  `~/.agents/skills/.dv-sync.lock`. A concurrent run waits, then re-checks the live copy. The running
  process holds the lock through staging, promotion and cleanup; the kernel releases it on every exit,
  including a crash. The lock file stays in place and is never taken over or removed. Before creating the
  staging folder a run removes any existing `~/.agents/skills/.dv-sync-staging`; once staging exists, an
  EXIT trap removes it. A no-op exits before this cleanup is armed.
- Logs one line per copy or failure to `~/Library/Logs/dv-sync.log`, plus the first line of
  `dv_latest_check.py` (needs `gh` and network; a failure is logged and keeps the copy). After a copy,
  open FreeMilk's Integrations > Codex Skills page to rescan.

**Install on the MacBook** (by hand, from a checkout on `master`):
`helpers/install_dv_sync_agents.sh` copies the scripts to `~/Library/Application Support/dv-sync-agents/`,
links `~/.local/bin/dv-update`, writes `~/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist`
(at load and daily 09:17 local) and loads it. Re-running with matching files reloads the job without
replacing them. To install changed scripts, remove the old installation first.
`DOTFILES_DRY_RUN=1` previews; `--render` prints the plist.

**Remove** (by hand; there is no uninstall command). Paste this whole chain. If `bootout` or any guard
fails, the chain stops before any file is removed: inspect the failure and do not run the later commands
separately.

```sh
launchctl bootout "gui/$(id -u)/com.dvillavicencio.dv-sync-agents" &&
[ -f "$HOME/Library/Application Support/dv-sync-agents/.dv-sync-installer" ] && [ ! -L "$HOME/Library/Application Support/dv-sync-agents/.dv-sync-installer" ] &&
[ "$(cat "$HOME/Library/Application Support/dv-sync-agents/.dv-sync-installer")" = "dv-sync-agents-installer-v1" ] &&
[ -f "$HOME/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist" ] && [ ! -L "$HOME/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist" ] &&
[ -L "$HOME/.local/bin/dv-update" ] &&
[ "$(readlink "$HOME/.local/bin/dv-update")" = "$HOME/Library/Application Support/dv-sync-agents/dv-update" ] &&
[ -f "$HOME/Library/Application Support/dv-sync-agents/dv-sync-agents" ] && [ ! -L "$HOME/Library/Application Support/dv-sync-agents/dv-sync-agents" ] &&
[ -f "$HOME/Library/Application Support/dv-sync-agents/dv-update" ] && [ ! -L "$HOME/Library/Application Support/dv-sync-agents/dv-update" ] &&
rm "$HOME/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist" &&
rm "$HOME/.local/bin/dv-update" &&
rm "$HOME/Library/Application Support/dv-sync-agents/dv-sync-agents" "$HOME/Library/Application Support/dv-sync-agents/dv-update" "$HOME/Library/Application Support/dv-sync-agents/.dv-sync-installer" &&
rmdir "$HOME/Library/Application Support/dv-sync-agents"
```

`~/.agents/skills/dv`, the backups and the logs stay. The installer records its targets with
`~/Library/Application Support/dv-sync-agents/.dv-sync-installer`. It refuses any existing target without
that marker, a `~/.local/bin/dv-update` link pointing anywhere else, a symlinked application folder, a
matching script that is not executable, or an existing script or plist whose contents differ from what it
would install. Marked, matching files and an exact link are left in place; no existing file is overwritten.

**dv-update** runs `claude plugin marketplace update villavicencio-skills` and
`claude plugin update dv@villavicencio-skills`, never stops on their exit codes (it reports whether the
installed version moved), then syncs.

Tests: `ci/dv-sync-agents-checks.sh` (fake HOME, stubbed freshness check, no network).
