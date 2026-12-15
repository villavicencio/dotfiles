# Keeping ~/.agents/skills/dv in step with Claude Code's dv plugin (VIL-1725)

FreeMilk reads skills from `~/.agents/skills/`, not Claude Code's plugin cache, so a hand copy of the
`dv` plugin goes stale at every dv release. `bin/dv-sync-agents` copies the release Claude Code has
installed into `~/.agents/skills/dv`. Personal MacBook only; `./install` and Dotbot never install or load it.

**What it does**
- Source: `~/.claude/plugins/installed_plugins.json`, entry `dv@villavicencio-skills` (user scope): its
  `installPath` and `version`. No fallback to the marketplace checkout; a missing entry or path exits 1.
- Skips (silent, no log line) when `~/.agents/skills/dv/.dv-sync` names the same version and the live tree's
  hash equals both the marker's `tree=` line and the source's. Edited or damaged copies are re-copied.
- Otherwise copies the whole plugin folder (`skills/` needs `scripts/` two levels up; `.in_use` excluded)
  into `~/.agents/skills/.dv-sync-staging`, checks `scripts/dv_latest_check.py`, every `skills/*/SKILL.md`
  `metadata.version`, no symlinks, then swaps it in. Any failure leaves the live copy as it was.
- An existing `dv` without `.dv-sync` is a hand copy: it moves to `~/.agents/dv-backups/dv.<YYYYmmdd-HHMMSS>`
  (outside `skills/`, so an app scanning that folder never sees a second dv). It is never deleted.
  Other folders in `~/.agents/skills/` (Orca's skills) are never touched.
- One run at a time: the lock `~/.agents/skills/.dv-sync.lock` is a hard link to the run's pid file, so it
  appears with its pid in one step. A run that finds a lock whose pid is missing, unreadable or alive exits 0
  and copies nothing; only a lock whose pid is provably dead is taken over (renamed away, then deleted, under
  `.dv-sync.takeover`). A run removes only the lock and staging folder it made.
- Logs one line per copy or failure to `~/Library/Logs/dv-sync.log`, plus the first line of
  `dv_latest_check.py` (needs `gh` and network; a failure is logged and keeps the copy). After a copy,
  open FreeMilk's Integrations > Codex Skills page to rescan.

**Install on the MacBook** (by hand, from a checkout on `master`):
`helpers/install_dv_sync_agents.sh` copies the scripts to `~/Library/Application Support/dv-sync-agents/`,
links `~/.local/bin/dv-update`, writes `~/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist`
(at load and daily 09:17 local) and loads it. Re-run it after changing the scripts.
`DOTFILES_DRY_RUN=1` previews; `--render` prints the plist.

**Remove:** `helpers/install_dv_sync_agents.sh --uninstall`. If the job is loaded it unloads it first and
stops with an error, removing nothing, if that fails (a job that is not loaded is fine). It then removes the
plist, the `~/.local/bin/dv-update` link only if it points at the installed copy, and the two installed
scripts, then `rmdir`s the application folder; anything else it finds is left and named. Install refuses to
run if that link points elsewhere or the application folder is a symlink. `~/.agents/skills/dv`, the backups
and the logs are never touched.

**dv-update** runs `claude plugin marketplace update villavicencio-skills` and
`claude plugin update dv@villavicencio-skills`, never stops on their exit codes (it reports whether the
installed version moved), then syncs.

Tests: `ci/dv-sync-agents-checks.sh` (fake HOME, stubbed freshness check, no network).
