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
- One run at a time: a `mkdir` lock, `~/.agents/skills/.dv-sync.lock`, removed when the run ends. A fresh
  lock means another run is working: this run logs that and exits 0, copying nothing. A lock older than
  30 minutes (by mtime) is taken to be left by a dead run: it is removed, the log says so, and the run goes
  on. Two runs that find the same stale lock together could still overlap. Failing to create the lock
  for any other reason is an error (exit 1, one log line). A run removes the lock and the staging folder it
  made at exit; at start it clears a leftover staging folder.
- Logs one line per copy or failure to `~/Library/Logs/dv-sync.log`, plus the first line of
  `dv_latest_check.py` (needs `gh` and network; a failure is logged and keeps the copy). After a copy,
  open FreeMilk's Integrations > Codex Skills page to rescan.

**Install on the MacBook** (by hand, from a checkout on `master`):
`helpers/install_dv_sync_agents.sh` copies the scripts to `~/Library/Application Support/dv-sync-agents/`,
links `~/.local/bin/dv-update`, writes `~/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist`
(at load and daily 09:17 local) and loads it. Re-run it after changing the scripts.
`DOTFILES_DRY_RUN=1` previews; `--render` prints the plist.

**Remove** (by hand; there is no uninstall command):
1. `launchctl bootout gui/$(id -u)/com.dvillavicencio.dv-sync-agents`
2. `rm ~/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist`
3. `rm ~/.local/bin/dv-update` (check first that it is a link into the folder below)
4. `rm "$HOME/Library/Application Support/dv-sync-agents/"{dv-sync-agents,dv-update}`, then `rmdir` that folder.

`~/.agents/skills/dv`, the backups and the logs stay. Install refuses to run if `~/.local/bin/dv-update` is a
link pointing anywhere else or the application folder is a symlink; it overwrites the two scripts there.

**dv-update** runs `claude plugin marketplace update villavicencio-skills` and
`claude plugin update dv@villavicencio-skills`, never stops on their exit codes (it reports whether the
installed version moved), then syncs.

Tests: `ci/dv-sync-agents-checks.sh` (fake HOME, stubbed freshness check, no network).
