# Install pipeline and the server profile

Moved out of the always-loaded `CLAUDE.md` on 2026-10-22 (VIL-402), word for word except
for heading levels. `CLAUDE.md` keeps the one-line rules and points here.

## Install pipeline

`./install` runs Dotbot with the layered configs — `dotbot-conf/base.yaml` (shared)
then the platform layer (`dotbot-conf/darwin.yaml` or `dotbot-conf/linux.yaml`) — which
together:

1. Creates required directories under `~/.config/`
2. Writes `~/.zshenv` to set `ZDOTDIR=$HOME/.config/zsh`
3. Installs Oh My Zsh and plugins
4. Symlinks config files into `~/.config/`
5. Runs helper scripts: omz, brew, Brewfile, tmux, nvim, nvm, node (fonts install via Brewfile casks)

Helper scripts are in `helpers/`. Each is independently runnable.

On Windows, `install.ps1` replaces all of the above — see `docs/reference/windows.md`.

## Server profile (`hal`)

`DOTFILES_PROFILE=server ./install` sets up `hal`, a headless Mac mini (macOS 27, Apple
Silicon) reached over SSH for shell access and Screen Sharing for GUI-only steps. It runs as
`david`, hal's only account since the old `hal`
and `admin` accounts were removed on 2026-12-18. `david` owns Homebrew at `$BREW_PREFIX`
and runs hal's services ("Services under `david`", below). An unset profile or `desk` is the
normal install. Any other value fails before Dotbot runs, and so does `server` on anything but macOS.
`DOTFILES_PROFILE=server ./install --dry-run` previews it.

How it differs from a desk Mac:

- **Layers:** `base.yaml` runs with `--except clean`, then `dotbot-conf/server.yaml` runs in
  place of `darwin.yaml`. Dotbot's `clean` only removes dead links in `~` that resolve into
  this repo (`dotbot/src/dotbot/plugins/clean.py`, v1.24.1). hal also carries dangling links
  copied from the VPS, such as `~/personal`, and a first install has nothing to clean, so
  `clean` doesn't run there at all.
- **Packages:** `brew/Brewfile.server`, formulae plus `raycast` and two CLI-only casks (`vercel`, which
  Homebrew moved out of core, and `1password-cli`; CI allows exactly those three). Raycast uses
  `~/Applications` on the server. An old `vercel`/`vercel-cli` formula
  blocks that cask, so `helpers/migrate_vercel_cask.sh` swaps it first, on both profiles.
  On the desk profile, `helpers/migrate_tldr_tlrc.sh` likewise runs first: it unlinks the
  disabled `tldr` formula, links or installs `tlrc`, and only then uninstalls `tldr`
  (if `tlrc` fails it relinks `tldr`, says so when even that fails, and stops the install).
  On a Mac without the old formula, a `bin/tldr` that isn't `tlrc`'s is left alone, with a
  message, and the install carries on.
  Installed by `brew bundle` with
  `HOMEBREW_BUNDLE_NO_UPGRADE=1` and `HOMEBREW_NO_INSTALL_UPGRADE=1`, so installed formulae
  aren't upgraded under running services. A new formula can still upgrade a shared
  dependency it needs. The Homebrew network installer never runs: if brew is missing at
  the `BREW_PREFIX` location (`/opt/homebrew` on Apple Silicon), the wrapper stops before
  Dotbot runs, with nothing changed. No font casks. The container runtime (OrbStack) is installed
  out of band and is in no Brewfile.
- **Skipped:**
  - chsh.
  - The nvm, node, uv and Claude Code installers. node and uv come from the Brewfile, and
    Claude Code is installed separately on hal.
  - The Claude settings seed and the `~/.claude` links. Existing files stay in place. The old
    `hal` account's manually linked statusline and CLAUDE.md went with its home on 2026-12-18.
    `david` on hal has `autoCompactWindow` (which places the statusline's compaction
    marker) and `cleanupPeriodDays` (which keeps transcripts past 30 days). The server profile
    skips the settings seed, and the migration leaves an existing value alone, so set both by
    hand to match `claude/settings.json`: `autoCompactWindow` 600000 since 2026-11-11 (it was
    400000) and `cleanupPeriodDays` 3650.
  - The iTerm profile.
  - The `~/.config/nvim` link and the plugin bootstrap. Without the bootstrap, the first
    `nvim` would rewrite `nvim/lazy-lock.json`, so the server's nvim runs with no config. A
    link into this repo left by an earlier desk install is moved to `~/.config/nvim.pre-dotfiles`
    (`helpers/retire_desk_nvim_link.sh`); a real directory or a link elsewhere is left alone.
- **Kept:** Oh My Zsh, the shared zsh, git and tmux configs, the pre-commit hook, and the
  Codex `AGENTS.md` link. TPM installs the plugins against a private, throwaway tmux socket.
  Its `install_plugins` reads the plugin list from whatever tmux server is current, so a
  server hal already runs without this config would make it abort ("Tmux Plugin Manager not
  configured") and fail the install.
- **Overlays**, linked only under this profile (the tmux one by `base.yaml`, ahead of TPM;
  the others by `server.yaml`):

  | Link | Source | Effect |
  |---|---|---|
  | `~/.config/zsh/.zprofile` | `zsh/zprofile.server` | With `ZDOTDIR` set, zsh no longer reads `~/.zprofile` or `~/.zshrc`. This file carries what hal's own versions did: brew shellenv, OrbStack's `init.zsh`, and `~/.lmstudio/bin`, each only if present. hal's `~/.zprofile` and `~/.zshrc` are left untouched. After shellenv it re-applies `zsh/zshenv`'s PATH order, which shellenv's prepend and macOS's `/etc/zprofile` (`path_helper`) undo in every login shell. |
  | `~/.config/git/gitconfig.platform` | `git/gitconfig.server` | Resets the credential helpers (osxkeychain and GCM can't work over SSH) to `/opt/homebrew/bin/gh` for github.com and gist.github.com, and sets `core.pager = less -FRX`. |
  | `~/.config/tmux/local.conf` | `tmux/local.server.conf` | Sets `@continuum-boot off`. It is linked before the TPM step starts a tmux server, so tmux-continuum never loads with boot on and never writes `~/Library/LaunchAgents/Tmux.Start.plist`, which opens iTerm at login. A regular `local.conf` already there is renamed to `local.conf.dotbot-backup.<timestamp>` first (Dotbot's `backup`). If the link still isn't in place, `install_tmux.sh` fails without starting tmux. |

- **`~/.zshenv`:** a `~/.zshenv` this install didn't write is kept as
  `~/.zshenv.pre-dotfiles` before being replaced. A regular file is copied there, and a
  symlink is moved there as a link.
- **GitHub over HTTPS only:** `david` on hal has no github.com in `~/.ssh/known_hosts`
  (checked 2026-10-23), so `git clone git@github.com:…` fails with "Host key verification
  failed". Clone with `gh repo clone <owner>/<repo>` or an `https://github.com/…` URL. Every
  clone there already uses HTTPS: the dotfiles clone, `david`'s `~/Projects/hal-bench`, and
  the skills clone. The pilot's git calls also
  authenticate over HTTPS with its own token. Keep HTTPS as the convention rather than adding
  GitHub's host key.

Verify with `ci/server-profile-checks.sh static` locally. CI's `macos-server` job runs the
profile in a simulated hal home and checks the pre-existing files, the shell chain, git, and
that no LaunchAgent was added. It also checks that a second run changes nothing.

### Services under `david`

Moved from the former `hal` account on 2026-12-17 between 15:52 and 15:57 PT. MergeWren,
LM Studio and the OrbStack watchdog are LaunchAgents in `david`'s desktop session, and the
Obscura container runs in `david`'s OrbStack, so all of them start only once `david` is logged
in. macOS auto-logs in as `david` after a boot, and that desktop session stays signed in
because logging it out stops these services. Homebrew moved by ownership only. The old `hal`
and `admin` accounts and their homes were removed on 2026-12-18.

| Service | Under `david` | Data and sign-ins |
|---|---|---|
| MergeWren watcher and console | `com.mergewren.watch` (`watch --send`) and `com.mergewren.console` (127.0.0.1:9130, the tailnet-only Tailscale route on 8444) from `~/Projects/review-stack` | `var/` copied with the watcher idle; `main` fast-forwarded from the old account's clone, which can sit ahead of GitHub by the watcher's ledger commits; `CODEX_HOME=~/.codex-mergewren` and `~/.codex-local-review`, each a fresh Codex sign-in; `gh`; pinned `gitleaks`, `shellcheck`, `actionlint` and `ocr` in `~/.local/bin` |
| LM Studio | `dev.hal.lmstudio`, rendered from `server/dev.hal.lmstudio.plist.in`, running `~/bin/lms-up.sh` (`*:1234`) | `~/.lmstudio` copied from the old account, with its home directory replaced by `david`'s in the settings, indexes and two backend venvs; models stay in `/Users/Shared/models` (group `hal-ai`); API tokens unchanged |
| OrbStack and Obscura | OrbStack started headless (`orbctl start`); `dev.hal.container-watchdog` restarts it; container `browse-gateway-http` on 127.0.0.1:8080, created by browse-gateway's `scripts/deploy/launch-http.sh` with `~/browse-gateway-deploy.env` | Same image id, loaded from the old account's OrbStack; `~/vault` and `~/.hermes/.openclaw-shim/{.browse-gateway-env,consumers.json}` copied owner-only, with the vault path line rewritten |
| Homebrew | `$BREW_PREFIX` owned by `david:staff` | — |

### Nightly SQLite snapshots

`server/hal-snapshot.sh` reads `~/.config/hal-backup/databases`, copies each configured
SQLite database with `.backup`, and checks every copy before publishing any of them as
`<name>-<YYYY-MM-DD>.db`. After every database succeeds, it keeps the newest seven dated
copies of each. Its private manifest records the source and filename of every copy it may
rotate; matching files it did not create are left alone. The folder and manifest are only
accessible by their owner, and copies are mode 600. Missing or unreadable sources fail
without creating an empty database or rotating old copies.

The LaunchAgent runs at 03:17 local time every day and logs to
`~/Library/Logs/hal-snapshot.log`. `./install` does not install these files.

The machine-local configuration is one `key=value` per line. Paths are absolute; repeat
`database` for more than one source. Use a dedicated destination containing no sources.
Source basenames may contain only letters, digits, dots, underscores and hyphens, cannot
start with a dot, and must produce unique snapshot names case-insensitively after a trailing
`.db` is stripped. Blank lines and lines starting with `#` are ignored. With no `ping_url`,
the job makes no notification request.

```
snapshot_folder=/absolute/path/to/snapshots
database=/absolute/path/to/source.db
# ping_url=<optional notification URL>
```

A same-day rerun checks and reuses copies already recorded in the manifest, so a failed
second source, rotation or notification can be fixed and retried. An existing dated file not
recorded for that source is never adopted or overwritten.

For a first install, use the merged files in `~/Projects/Personal/dotfiles` as `david`:

1. Check `git -C ~/Projects/Personal/dotfiles branch --show-current` prints `master`, pull
   with `git -C ~/Projects/Personal/dotfiles pull --ff-only`, and compare `git -C
   ~/Projects/Personal/dotfiles rev-parse HEAD` with the merge commit.
2. Confirm the destination script, plist and job do not already exist. Create `~/bin`,
   `~/Library/LaunchAgents` and `~/.config/hal-backup`; make the last one mode 700.
3. Copy `server/hal-snapshot.sh` to `~/bin/hal-snapshot.sh` with mode 755. Create the
   configuration with the machine's real paths and make it mode 600.
4. Replace each `@HOME@` in `server/dev.hal.snapshot.plist.in` with `$HOME`, write
   `~/Library/LaunchAgents/dev.hal.snapshot.plist.new`, run `plutil -lint` on that named
   file, then rename it to `dev.hal.snapshot.plist` without replacing an existing file.
5. Run `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.hal.snapshot.plist`.
   `launchctl print gui/$(id -u)/dev.hal.snapshot` must succeed.
6. Run `launchctl kickstart gui/$(id -u)/dev.hal.snapshot`. For up to five minutes, check
   the job's `last exit code`: stop on a nonzero result and wait while it is still running;
   it must finish at 0. Require the dated copy to exist and be nonempty before running
   `sqlite3 <snapshot> 'PRAGMA integrity_check;'` (expect `ok`) and a `SELECT count(*)`
   against a known source table (expect the source's count).

Run `ci/hal-snapshot-checks.sh` after changing the script or plist. It pins every job to
scratch databases, configuration and executables in a temporary folder, and stubs the
notification command, so it never uses the live database or network.

### LM Studio start-up files on hal (VIL-1065)

Three files decide which LM Studio models hal keeps in memory. They run from outside this
repo and nothing installs them: `./install` and `dotbot-conf/*.yaml` don't touch them. The repo
holds a copy of each (the plists as they ran on 2026-12-13; the script as changed for VIL-539), so a change to them is a reviewed diff.

| Tracked file | Live path on hal | Notes |
|---|---|---|
| `server/lms-up.sh` | `/Users/<account>/bin/lms-up.sh` (account `david`) | The tracked copy is what hal should run. It uses `$HOME`. |
| `server/dev.hal.lmstudio.plist.in` | `/Users/<account>/Library/LaunchAgents/dev.hal.lmstudio.plist` | Template: `@HOME@` and `@BREW_PREFIX@` stand for the home directory and Homebrew prefix. |
| `server/dev.hal.wired-limit.plist` | `/Library/LaunchDaemons/dev.hal.wired-limit.plist` | Byte for byte. It has no path to fill in. |

`helpers/render_hal_lmstudio.sh` fills in the template. With no arguments it prints the
LaunchAgent to stdout. With `--out DIR` it writes both plists into `DIR`. It installs and
loads nothing, and `DOTFILES_DRY_RUN=1` stops `--out` writing. It exits non-zero on a bad
argument or a failed write; `--help` lists the rules.

To compare a tracked file with hal's live one, render it and `cmp` the result against the
live file, locally on hal or over `ssh hal`. Rendered with `HOME=/Users/<account>` (account
`david`) and `BREW_PREFIX` set to hal's Homebrew prefix, the output is byte-identical to the live plists.
`server/lms-up.sh` was byte-identical to the live script when it was first tracked
(2026-12-13). The tracked copy is what hal should run. A `cmp` difference is drift made on
hal and never tracked, or a reviewed change not yet deployed. The 27B-on-demand change
(VIL-539) merged as `f70c3a2` and was deployed on 2026-12-13 (see the steps below).

#### Activation steps

Historical record: these steps ran on hal on 2026-12-13 at 21:04 PT (2026-12-14 05:04 UTC), as `hal` over `ssh hal-as-hal`.
The backup is `~/bin/lms-up.sh.bak.5Vf4BR` (the old baseline, sha256 starting `9839fbd0`).
The live file's sha256 starts `19110e4f`, the same as `server/lms-up.sh` at `f70c3a2`. The
script first ran at the LM Studio restart on 2026-12-14 08:35 PT (16:35 UTC), under "Trial
results" below.

**Deploy `lms-up.sh`.** Take the merged file from `origin/master`, not from a branch.

1. Back up the live file to a copy whose name can't collide, so no deploy overwrites an
   earlier backup, and check it: `BAK=$(mktemp ~/bin/lms-up.sh.bak.XXXXXX)`, then
   `cp -p ~/bin/lms-up.sh "$BAK" && cmp ~/bin/lms-up.sh "$BAK"` (no output). Note `$BAK`.
2. Write the merged file, from `git show origin/master:server/lms-up.sh` in `david`'s
   dotfiles clone. Copy it to `~/bin/lms-up.sh.new`, not over the live file.
3. On the staged copy, run `chmod 755 ~/bin/lms-up.sh.new`, `bash -n ~/bin/lms-up.sh.new`
   and `cmp` against the merged file (no output from either). If a check fails, delete the
   staged copy and stop; the live file is untouched.
4. Rename it into place: `mv ~/bin/lms-up.sh.new ~/bin/lms-up.sh`.

There is no reload. The script runs only when the LaunchAgent starts (at the next login of
`david`'s console session, or when David kickstarts it), so the deploy changes nothing in the running
server. A 27B instance pinned by the old script
stays loaded, and keeps its old identifier and settings, until it is unloaded. (On
2026-12-13 27B was already unloaded, so nothing needed unloading.) To switch
it to on-demand, David waits for 27B requests to drain, finds the instance with `lms ps`,
and unloads it with `lms unload <27B-identifier>` (check the argument against
`lms unload --help`). Then `lms ps` lists only 35B, and the next request naming
`qwen/qwen3.8-27b` loads it on demand. To roll back, copy the backup over
`~/bin/lms-up.sh` and run `cmp` against the backup.

**Reload a plist** (`dev.hal.lmstudio` or `dev.hal.wired-limit`)
([VIL-1665](https://linear.app/villavicencio/issue/VIL-1665)). Use this only to load a
changed tracked plist, and only after `plutil -lint` passes on the staged copy. A change to
`lms-up.sh` needs no reload, because the script runs the next time the LaunchAgent starts.
Neither script below has been run on hal yet (see "Not yet verified" after them). The first
run is the verification run: if the render matches the live plist (`cmp`), it reloads
identical content.

What a reload does to the running server, from `launchctl print` on hal (2026-12-15):
the LaunchAgent job is `not running` (it exited 0) and its plist sets
`AbandonProcessGroup`, so `launchctl bootout` removes the job's definition and stops no
process. The LM Studio daemon and the loaded 35B model are not children of the job
(`lmstudio-up.log` shows `The daemon is already running` on earlier starts). Expect no
downtime from `bootout`. `bootstrap` runs `lms-up.sh` at once (`RunAtLoad`): it should find the
daemon up and 35B loaded and finish in seconds, with 35B never unloaded. The wired-limit
daemon is a one-shot `sysctl`; `bootout` doesn't undo a `sysctl` that already ran, and
`bootstrap` sets the same value again. All of this is expected, not observed (below).

Which account does which step:

- The plist is rendered from the tracked template by `helpers/render_hal_lmstudio.sh`. That
  helper runs no git and writes only into the staging directory. Update `david`'s clone first:
  `git -C ~/Projects/Personal/dotfiles pull --ff-only`. Note the commit
  (`git -C ~/Projects/Personal/dotfiles rev-parse --short HEAD`) and check it holds the change
  being deployed. The server's `~/.config/zsh/.zshrc` links into the same clone.
- The LaunchAgent script runs as `david`, locally on hal or over `ssh hal`. hal's environment
  already sets `BREW_PREFIX` (the render stops without it, before anything live changes).
- The LaunchDaemon script needs `sudo`, which agents don't have; David runs it on hal.

**Reload the LaunchAgent (as `david`).** Save the script to a file on hal and run it with
`bash`. It stops at the first failed step. Nothing live changes until the staged plist
passes `plutil -lint` and the backup passes `cmp`. A failure after that point restores the
backup and runs the same checks on it.

```bash
set -u
DOTFILES=$(cd "$(dirname "$(readlink ~/.config/zsh/.zshrc)")/.." && pwd) || exit 1
: "${BREW_PREFIX:?set the Homebrew prefix of hal}"
LIVE=$HOME/Library/LaunchAgents/dev.hal.lmstudio.plist
JOB=gui/$(id -u)/dev.hal.lmstudio
LMS=$HOME/.lmstudio/bin/lms
MODEL=qwen3.6-35b-a3b    # the --identifier in server/lms-up.sh
run() { echo "+ $*"; "$@"; }
gone() { launchctl print "$JOB" >/dev/null 2>&1; [ $? -eq 113 ]; }  # 113: no such service
bounce() {  # unload the job if it is loaded, wait until it is gone, load it from $LIVE
  gone || run launchctl bootout "$JOB" || return 1
  n=0
  until gone; do   # at most 15 x 2 s = 30 s
    n=$((n+1)); [ "$n" -lt 15 ] || { echo "job still loaded after 30 s" >&2; return 1; }
    sleep 2
  done
  run launchctl bootstrap "${JOB%/*}" "$LIVE"
}
limit_of() {  # the iogpu.wired_limit_mb a wired-limit plist sets, e.g. 57344
  plutil -extract ProgramArguments.1 raw -o - "$1" |
    sed -n 's/^iogpu\.wired_limit_mb=\([0-9][0-9]*\)$/\1/p'
}
check() {  # the job is loaded, lms-up.sh exited 0, 35B is loaded, the limit is $WANT_MB
  n=0
  while :; do   # at most 90 x 2 s = 180 s: "still running" waits, a failure stops
    out=$(launchctl print "$JOB" 2>&1) || { echo "check: job not loaded" >&2; return 1; }
    code=$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*last exit code = //p')
    case $code in
      0) break ;;
      ""|"(never exited)") ;;   # lms-up.sh has not finished yet
      *) echo "check: lms-up.sh exited with $code" >&2; return 1 ;;
    esac
    n=$((n+1)); [ "$n" -lt 90 ] || { echo "check: lms-up.sh not finished after 180 s" >&2; return 1; }
    sleep 2
  done
  "$LMS" ps | grep -q "^$MODEL " || { echo "check: $MODEL is not loaded" >&2; return 1; }
  [ "$(sysctl -n iogpu.wired_limit_mb)" = "$WANT_MB" ] ||
    { echo "check: iogpu.wired_limit_mb is not $WANT_MB" >&2; return 1; }
  launchctl print "$JOB" >/dev/null && "$LMS" ps
}
apply() {
  run cp "$STAGE/dev.hal.lmstudio.plist" "$LIVE.new" &&
  run cmp "$STAGE/dev.hal.lmstudio.plist" "$LIVE.new" &&
  run mv "$LIVE.new" "$LIVE" && bounce && check
}
restore() {
  run rm -f "$LIVE.new" &&
  run cp -p "$BAK" "$LIVE.new" && run cmp "$BAK" "$LIVE.new" &&
  run mv "$LIVE.new" "$LIVE" && bounce && check
}

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/dev.hal.lmstudio.XXXXXX") || exit 1
BAK=$(mktemp "$HOME/bin/dev.hal.lmstudio.plist.bak.XXXXXX") || exit 1
"$DOTFILES/helpers/render_hal_lmstudio.sh" --out "$STAGE" || exit 1
plutil -lint "$STAGE/dev.hal.lmstudio.plist" || exit 1      # before anything live changes
WANT_MB=$(limit_of "$STAGE/dev.hal.wired-limit.plist")
[ -n "$WANT_MB" ] && [ "$(sysctl -n iogpu.wired_limit_mb)" = "$WANT_MB" ] ||
  { echo "hal's wired limit is not the tracked $WANT_MB; fix that first" >&2; exit 1; }
{ run cp -p "$LIVE" "$BAK" && run cmp "$LIVE" "$BAK"; } ||
  { echo "backup failed; nothing live changed" >&2; exit 1; }
echo "staged: $STAGE   backup: $BAK"

if apply; then echo "reloaded; the backup is kept at $BAK"; exit 0; fi
echo "reload failed; restoring $BAK" >&2
if restore; then echo "rolled back: the old plist is loaded and passes the checks" >&2; exit 1; fi
{
  echo "ROLLBACK FAILED. Check what hal has now:"
  cmp -s "$LIVE" "$BAK" && echo "  the live plist IS the backup" ||
    echo "  the live plist is NOT the backup"
  gone && echo "  the job is NOT loaded: hal has no start job" || echo "  the job is loaded"
  echo "Recover by hand (the backup is a good copy of the old plist):"
  echo "  1. cp -p $BAK $LIVE.new && cmp $BAK $LIVE.new && mv $LIVE.new $LIVE"
  echo "  2. if the job is loaded (launchctl print $JOB exits 0): launchctl bootout $JOB"
  echo "  3. launchctl print $JOB must now exit 113 (no such service); rerun step 3 until it does"
  echo "  4. launchctl bootstrap ${JOB%/*} $LIVE"
  echo "  5. launchctl print $JOB shows last exit code = 0, then $LMS ps lists 35B"
  echo "     (if not, run ~/bin/lms-up.sh)"
} >&2
exit 2
```

The script exits 0 after a good reload, 1 if it stopped with nothing live changed or rolled
back cleanly, and 2 if the rollback failed too. It leaves the staging directory and the
backup in place; nothing deletes them. Removing them is a separate decision for David.

**Reload the LaunchDaemon (David, as `david`).** Same order, same stops. It needs a clone
that `david` can read (check below), `sudo` for every step that writes `/Library` or calls
`launchctl`, and `root:wheel` mode 644 on the live plist (launchd refuses a daemon plist with
other ownership, so the copy uses `install`, not `cp`). Save it to a file and run it with
`bash`.

```bash
set -u
DOTFILES=${DOTFILES:-/Users/david/Projects/Personal/dotfiles}   # david's clone
BREW_PREFIX=${BREW_PREFIX:-$(brew --prefix 2>/dev/null)}; export BREW_PREFIX
[ -n "$BREW_PREFIX" ] || { echo "brew is not on PATH; set BREW_PREFIX" >&2; exit 1; }
[ -x "$DOTFILES/helpers/render_hal_lmstudio.sh" ] || { echo "david cannot read the clone" >&2; exit 1; }
LIVE=/Library/LaunchDaemons/dev.hal.wired-limit.plist
JOB=system/dev.hal.wired-limit
run() { echo "+ $*"; "$@"; }
gone() { launchctl print "$JOB" >/dev/null 2>&1; [ $? -eq 113 ]; }  # 113: no such service
bounce() {
  gone || run sudo launchctl bootout "$JOB" || return 1
  n=0
  until gone; do   # at most 15 x 2 s = 30 s
    n=$((n+1)); [ "$n" -lt 15 ] || { echo "job still loaded after 30 s" >&2; return 1; }
    sleep 2
  done
  run sudo launchctl bootstrap system "$LIVE"
}
limit_of() {  # the iogpu.wired_limit_mb a wired-limit plist sets, e.g. 57344
  plutil -extract ProgramArguments.1 raw -o - "$1" |
    sed -n 's/^iogpu\.wired_limit_mb=\([0-9][0-9]*\)$/\1/p'
}
check() {  # $1: the one-shot sysctl job exited 0 and the wired limit is $1
  n=0
  while :; do   # at most 30 x 2 s = 60 s: "not finished" waits, a failure stops
    out=$(launchctl print "$JOB" 2>&1) || { echo "check: job not loaded" >&2; return 1; }
    code=$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*last exit code = //p')
    case $code in
      0) break ;;
      ""|"(never exited)") ;;   # the job has not finished yet
      *) echo "check: the sysctl job exited with $code" >&2; return 1 ;;
    esac
    n=$((n+1)); [ "$n" -lt 30 ] || { echo "check: sysctl job not finished after 60 s" >&2; return 1; }
    sleep 2
  done
  [ "$(sysctl -n iogpu.wired_limit_mb)" = "$1" ] ||
    { echo "check: iogpu.wired_limit_mb is not $1" >&2; return 1; }
  sysctl iogpu.wired_limit_mb
}
apply() {
  run sudo install -m 644 -o root -g wheel "$STAGE/dev.hal.wired-limit.plist" "$LIVE.new" &&
  run cmp "$STAGE/dev.hal.wired-limit.plist" "$LIVE.new" &&
  run sudo mv "$LIVE.new" "$LIVE" && bounce && check "$WANT_MB"
}
restore() {
  run sudo rm -f "$LIVE.new" &&
  run sudo install -m 644 -o root -g wheel "$BAK" "$LIVE.new" && run cmp "$BAK" "$LIVE.new" &&
  run sudo mv "$LIVE.new" "$LIVE" && bounce && check "$OLD_MB"
}

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/dev.hal.wired-limit.XXXXXX") || exit 1
BAK=$(mktemp "$HOME/dev.hal.wired-limit.plist.bak.XXXXXX") || exit 1
"$DOTFILES/helpers/render_hal_lmstudio.sh" --out "$STAGE" || exit 1
plutil -lint "$STAGE/dev.hal.wired-limit.plist" || exit 1   # before anything live changes
WANT_MB=$(limit_of "$STAGE/dev.hal.wired-limit.plist")   # the limit the new plist sets
OLD_MB=$(limit_of "$LIVE")                                # the limit the live plist sets
[ -n "$WANT_MB" ] && [ -n "$OLD_MB" ] || { echo "no wired limit in a plist" >&2; exit 1; }
sudo -v || exit 1
{ run cp "$LIVE" "$BAK" && run cmp "$LIVE" "$BAK"; } ||
  { echo "backup failed; nothing live changed" >&2; exit 1; }
echo "staged: $STAGE   backup: $BAK   limit: $OLD_MB -> $WANT_MB"

if apply; then echo "reloaded; the backup is kept at $BAK"; exit 0; fi
echo "reload failed; restoring $BAK" >&2
if restore; then echo "rolled back: the old plist is loaded and passes the checks" >&2; exit 1; fi
{
  echo "ROLLBACK FAILED. Check what hal has now:"
  cmp -s "$LIVE" "$BAK" && echo "  the live plist IS the backup" ||
    echo "  the live plist is NOT the backup"
  gone && echo "  the job is NOT loaded: the limit is not set at the next boot" ||
    echo "  the job is loaded"
  echo "  current limit: $(sysctl -n iogpu.wired_limit_mb)"
  echo "Recover by hand (the backup is a good copy of the old plist):"
  echo "  1. sudo install -m 644 -o root -g wheel $BAK $LIVE.new && cmp $BAK $LIVE.new &&"
  echo "     sudo mv $LIVE.new $LIVE"
  echo "  2. if the job is loaded (launchctl print $JOB exits 0): sudo launchctl bootout $JOB"
  echo "  3. launchctl print $JOB must now exit 113 (no such service); rerun step 3 until it does"
  echo "  4. sudo launchctl bootstrap system $LIVE"
  echo "  5. launchctl print $JOB shows last exit code = 0, then sysctl -n iogpu.wired_limit_mb is $OLD_MB"
  echo "  or set the limit now: sudo sysctl iogpu.wired_limit_mb=$OLD_MB"
} >&2
exit 2
```

After the daemon reload, run `~/.lmstudio/bin/lms ps` as `david` and check it still lists 35B.
The daemon doesn't touch LM Studio, which is why its script makes no `lms` call.

**Failure paths the scripts close.**

- A missing `BREW_PREFIX` or clone, a bad render, or a plist that fails `plutil -lint` stops
  the script before anything live changes. So does a wired limit on hal that differs from the
  tracked plist's (the LaunchAgent script) and a wired-limit plist that sets no limit (the
  LaunchDaemon script).
- A backup that fails or differs (`cmp`) stops before the live plist is touched. Its name
  comes from `mktemp`, so no earlier backup is overwritten.
- The new plist reaches the live path by a copy (`cp`; `sudo install` for the daemon), `cmp`
  and `mv` of a `.new` file in the same directory, so the live path never holds a half-written
  file.
- `bootout` is followed by a bounded wait (30 s) until `launchctl print` exits 113 ("no such
  service"). A failed `bootout`, or a job still loaded at the deadline, is a failure and
  starts the rollback.
- After `bootstrap`, the LaunchAgent check waits up to 180 s for `lms-up.sh` to finish and
  tells "not yet" (the job has not exited) from an error (it exited non-zero, or the job is
  gone). It then checks `lms ps` for 35B and `sysctl iogpu.wired_limit_mb`. It does not read
  `lms ps` while the job is still running, so a slow load doesn't trigger a rollback.
  The daemon check waits up to 60 s for its one-shot `sysctl` job to exit 0 before it reads
  the limit, so a failed job can't pass on an unchanged value.
- The rollback restores the backup (checked with `cmp`), boots out whatever is loaded, waits
  until it is gone, bootstraps the backup and runs the same checks. If any of that fails, the
  script prints the state (is the live plist the backup, is the job loaded) and the exact
  commands to recover by hand, and exits 2.

**Not yet verified.** The `launchctl` forms were checked against `man launchctl` on hal
and never run, and neither script has run on hal.

- Does `lms server start` succeed when the server is already running? hal's log shows it
  succeeding with the daemon already up, not with the server up. If it fails, `lms-up.sh` retries
  five times (about 75 s) and exits 1, and the check reports `lms-up.sh exited with 1`
  although 35B is still serving; the rollback then fails the same way. Read
  `~/Library/Logs/lmstudio-up.log` before treating that as damage.
- That `bootout` leaves the daemon and the 35B model running, and that `bootstrap` then
  leaves 35B loaded. That no request fails is expected from the points above and was not
  observed. Before the first run, check the server log shows no inference request in flight
  (clients that poll `/api/v1/models` and are rejected don't count).
- That the account running the daemon script can read the clone (the script stops at its clone check if not), and
  that the wired limit stays set across the daemon's `bootout`.

### LM Studio residency policy and trial (VIL-539)

hal runs two LM Studio models. Residency is decided in
[VIL-539](https://linear.app/villavicencio/issue/VIL-539): 35B stays pinned, 27B loads
on demand. David operates production LM Studio. The trial ran from 2026-12-13 to 2026-12-15;
its results and the decisions it settled are below.

| Model | How it loads | Settings |
|---|---|---|
| `qwen3.6-35b-a3b` | Pinned at login by `lms-up.sh` | Context 262144 (observed), parallel 2, no TTL |
| `qwen/qwen3.8-27b` | On demand (JIT), on the first request that names it | Context 233984, parallel 4, TTL 3600 s |

#### Policy

- **35B.** `lms-up.sh` loads it only if `lms ps` doesn't list it, with `--parallel 2` and
  `-c 131072`. An already-loaded 35B is accepted as is, whatever its settings: the check is
  presence only. MLX ignores `-c` and fits the context itself, so the observed context is
  262144.
- **27B.** The script no longer loads it. LM Studio's global JIT setting loads it when a
  request names `qwen/qwen3.8-27b` and unloads it after 3600 s with no request.
  The JIT settings are `jitModelTTL.enabled` true, `ttlSeconds` 3600 and
  `unloadPreviousJITModelOnLoad` true.
- **Measured on 2026-12-13.** A request naming `qwen/qwen3.8-27b` on the Anthropic
  Messages route cold-loaded it in about 25 s to first token, under the identifier
  `qwen/qwen3.8-27b`. LM Studio fitted the context to 233984 and set parallel 4, not the 2
  the old pinned load used. It unloaded 3600 s after its last request, and the server log
  said `Unloading model qwen/qwen3.8-27b due to TTL expiration.`
- **The short name falls back silently.** A request naming `qwen3.8-27b`, the old
  identifier, while 27B isn't loaded was answered by 35B with no error. Every caller
  must use `qwen/qwen3.8-27b`.
- **Callers** ([VIL-1636](https://linear.app/villavicencio/issue/VIL-1636)). The overnight
  pilot and Hermes delegation (Atlas's profile) name `qwen/qwen3.8-27b`. At hal-pilot
  `b47127d`, `runner.py` sets `WORKER_MODEL = "qwen/qwen3.8-27b"` and its preflight
  requires exactly that ID in `GET /v1/models`. Atlas uses 35B. See
  [Hermes commands](hermes-commands.md).

The vendor documents catalog visibility for downloaded models with JIT enabled, idle
expiry for JIT instances, and auto-eviction scoped to JIT instances.
Sources checked 2026-12-07 01:31 UTC (December 6 PT).
[JIT and model listing](https://lmstudio.ai/docs/developer/core/headless),
[Idle TTL and Auto-Evict](https://lmstudio.ai/docs/developer/core/ttl-and-auto-evict),
[Server settings](https://lmstudio.ai/docs/developer/core/server/settings),
[Anthropic Messages](https://lmstudio.ai/docs/developer/anthropic-compat/messages).

#### Memory gate for 27B requests

This is the gate the final 27B checks used (2026-12-14 08:42 PT onward). Earlier checks used
the earlier gates described below. Use it for any deliberate 27B load on hal.

- **Before a request that loads 27B** (27B isn't in `lms ps`): `kern.memorystatus_vm_pressure_level`
  is 1 (normal), and free plus inactive pages add up to at least 20 GB (pages times 16 KB).
- **Before a request to an already loaded 27B:** pressure is 1 and swap free is at least
  300 MB. It needs no new memory.
- **Abort:** if pressure reaches 2 (warn) or swap free falls under 300 MB, unload only 27B
  (`lms unload qwen/qwen3.8-27b`). Never touch 35B.

Why inactive pages count: they are file cache the system can reclaim. After the LM Studio
restart below, free pages alone sat near 0.3 GB while about 27 GB was inactive and
`memory_pressure` reported 89% free. Free pages alone understate the headroom.

The 20 GB floor is not proven safe. The 08:33 PT load below passed a gate of pressure 1 and
20.9 GB free, and pressure read 2 right after, so it was aborted. The load that passed the
final gate had 28.4 GB free plus inactive and stayed at pressure 1. Treat 20 GB as a minimum
and the abort as the safeguard.

Why swap free is not the gate: it measures spare room in swap files macOS has already sized,
not free RAM. After the `fseventsd` restart below, macOS shrank the swap files (total 21504,
14336, 12288, then 8192 MB) while old pages stayed in them. Swap free stayed near 1 GB (979 MB)
with about 23 GB of RAM free. The first gate (swap free above about 4 GB) could not pass.
The second (free RAM of at least 20 GB, 2026-12-14 08:32 PT / 16:32 UTC) passed before the
restart but the load still tripped pressure 2, and after the restart free pages alone could
not reach 20 GB. Inactive pages were added at 08:42 PT / 16:42 UTC. Swap free stays only
as the abort limit.

#### Trial results

All times are 2026-12-14 unless marked. hal runs PT as PST (UTC-8). Figures come from
[VIL-539](https://linear.app/villavicencio/issue/VIL-539)'s comment thread, except where a
line says it was read on hal on 2026-12-15.

- **First live checks stopped at the memory limit** (2026-12-13 21:04-21:12 PT,
  05:04-05:12 UTC). Swap was 16649 of 17408 MB used, and pressure went to warn at 05:07:24 UTC, before 27B loaded.
  A 35B request took 35.73 s to first token (3.35 s on 2026-12-13). 27B cold-loaded in 19.99 s
  to first token. Swap free fell to 285 MB at 05:08:09 UTC, so only 27B was unloaded at
  05:08:10 UTC. The warm, renewal and expiry checks did not run.
- **`fseventsd` held about 21.5 GB.** PID 111 (root, running since the 2026-11-11 boot) was
  21.5 GB resident. Logging `david` out of the console at 07:42 PT (15:42 UTC) did not
  recover memory: pressure stayed at 2 and swap stayed near 11.4 of 12.3 GB. David then
  restarted `fseventsd` (`sudo killall fseventsd`, the command as relayed; the ticket records
  only the result). The new PID 80457 started at 08:28:57 PT (16:28:57 UTC) at 8-9 MB
  resident, and pressure read 1 at every sample from 16:29:19 to 16:31:39 UTC. The cause of
  the growth is not known; the ticket calls it a probable leak.
- **A 27B load under the second gate was aborted** (08:33 PT / 16:33 UTC). The load
  passed the gate (pressure 1, 20.9 GB free) and answered in 9.67 s to first token, but pressure read 2 at 16:33:13 UTC.
  27B was unloaded at 16:33:51 UTC. Swap held at 7213 of 8192 MB.
- **LM Studio restart** (08:35 PT / 16:35 UTC, David's one approved restart). It ran through
  the LaunchAgent, so the new `lms-up.sh` ran for the first time: `lms daemon down` as `hal`,
  then `launchctl kickstart gui/$(id -u)/dev.hal.lmstudio`. The script loaded 35B only (parallel 2,
  no TTL) in 7.28 s, with no retry. A 35B request then took 0.31 s to first token, against
  35.73 s under pressure the night before. After it: swap 4507 of 6144 MB used (down from
  7213 of 8192 MB), pressure 1, compressor stored 428,657 pages (down from 1,351,050). The
  roughly 20 GB `node` helper is the 35B model's host process, not a leak.
- **27B checks under the final gate** (all four passed):

| Check | Time (PT / UTC) | Result |
|---|---|---|
| Cold load | 08:42:52 / 16:42:52 | Gate: pressure 1, 28.4 GB free plus inactive. First token +11.10 s. No abort. |
| Warm | 08:43:24 / 16:43:24 | First token +0.62 s. 27B at context 233984, parallel 4, TTL 60m / 1h. |
| Renewal | 08:53:31 / 16:53:31 | TTL read 50m before the request and 60m after. First token +0.65 s. |
| Expiry | 09:53:31 / 17:53:31 | Server log: `Unloading model qwen/qwen3.8-27b due to TTL expiration.` Exactly 3600 s after the renewal, so the TTL counts from the last request. |
| Pilot preflight after expiry | 09:53:33 / 17:53:33 | `GET /v1/models` lists `qwen/qwen3.8-27b` while it is unloaded, so the preflight is true. |
| 35B after expiry | 09:53:33 / 17:53:33 | HTTP 200, first token +2.32 s, answered by `qwen3.6-35b-a3b`. |

  The abort guard wrote no stop line. The 2.32 s is slower than the 0.31 s after the restart, and its cause is not
  explained; the per-process figure below does not account for it.
- **Cold-load first-token times so far:** 25.35 s (2026-12-13 11:40 PT, swap heavy),
  19.99 s (2026-12-13 21:07 PT, under pressure), 9.67 s (16:33 UTC) and 11.10 s (16:42 UTC,
  after the restart). They were not run as a controlled series.
- **Per-process `CMPRS` in `top` is unreliable for the model.** At 09:54:33 PT (17:54:33 UTC)
  `top` showed the 35B helper (PID 89126) at 20G MEM and 20G CMPRS. The whole system's
  compressor stored about 5.6 GB (343,442 pages) in about 2.7 GB, and swap used was 4324 MB.
  So 20 GB of that helper's memory cannot be in the compressor or in swap. Judge the model's
  memory by system-wide compressor pages, swap used and the pressure level.
- **Axiom's LM Studio token and a second restart** (2026-12-15 09:02 PT). It was
  reported that the axiom LM Studio API token was removed and LM Studio was restarted through
  the LaunchAgent, and that 35B then answered in 1.8 s. Not re-run here. On
  hal, read 2026-12-15 09:06 PT: the backup `permissions-store.json.pre-axiom-removal-20261215-090250`
  exists in `/Users/<account>/.lmstudio/.internal/`, and the server log has a 35B `Loading model`
  line at 09:02:56 PT.

#### 24-hour sampler

`/Users/<account>/runs/vil539/sampler.sh` (account `hal`, in no repo) wrote one sample an hour to
`sampler-20261214.log` beside it: 25 samples, from 2026-12-14 08:41:54 PT (16:41:54 UTC)
to 2026-12-15 08:42:08 PT (16:42:08 UTC). Re-read from the log on 2026-12-15 09:06 PT:

- Pressure level is 1 (normal) in all 25 samples.
- Swap used: 4507.38 MB in sample 1 and 3643.62 MB in sample 25. Swap total was 6144 MB in
  sample 1 and 5120 MB from sample 2. It never rose from one sample to the next.
- Wired pages: 230127 to 276860 pages, about 3.5 to 4.2 GiB, in every sample. 35B is
  20.43 GB in `lms ps`.
- `lms ps` lists only `qwen3.6-35b-a3b` (20.43 GB, context 262144, parallel 2, no TTL) in
  every sample, except sample 2 (09:41 PT), which also lists 27B with TTL `12m / 1h` from the
  live checks.
- The console line is `hal console 2026-11-11 09:42` and nothing else, in all 25.
- Memory free was 89-92% except 62% in sample 2 (27B loaded) and 77% in samples 20-22
  (03:42, 04:42 and 05:42 PT on 2026-12-15). In those three the compressor stored about
  825,000 pages at ratio 1.17-1.18, and it was back to about 190,000 pages by sample 23.
  LM Studio's server log shows no inference request between 03:42 and 05:42 PT, only the
  sampler's own `lms` calls and unauthenticated `GET /api/v1/models` polls. The cause of
  the dip was not identified, and the overnight pilot's own log was not readable.
- **It was a nearly idle day, not a heavy load.** After the live checks ended (09:54 PT on
  2026-12-14) the server log has one inference request before the last sample (06:38:22 PT,
  35B) and one more at 09:02:10 PT, after it. So the end-swap-no-higher result
  below was not tested under normal pilot and agent load.

#### Console sessions

`david` is hal's only account. macOS auto-logs in as `david` after a boot, and that desktop
session stays signed in (David, 2026-12-21): MergeWren, LM Studio and the OrbStack watchdog
are LaunchAgents in it, so logging out stops them. `who | grep console` should list only `david`.

#### `iogpu.wired_limit_mb`

`iogpu.wired_limit_mb` is 57344 (56 GB), read on 2026-11-24 and 2026-12-13 and again on
2026-12-15 at 09:06 PT. It was not changed. The ticket records no separate review of it. The
25 samples do not show whether the limit binds: MLX weights are not counted as wired, and no
GPU allocation measurement was taken.
A new value would go in `/Library/LaunchDaemons/dev.hal.wired-limit.plist`, not only in a
one-off `sysctl`.

#### Done means of VIL-539

| Done means | Verdict | Evidence |
|---|---|---|
| Wired memory is at least the resident model's size in every sample | Not met | Wired was about 3.5-4.2 GiB in all 25 samples against 20.43 GB for 35B. MLX weights are not counted as wired, so this target cannot be met with 35B as it runs. |
| Swap used in the last sample is no higher than in the first | Met | 3643.62 MB in sample 25, 4507.38 MB in sample 1. Caveat: a nearly idle day, see "24-hour sampler". Sample 1 was taken after the `fseventsd` and LM Studio restarts, not at the 2026-11-24 level of 19.9 GB. |
| `who \| grep console` lists only the accounts this doc names, each with its reason | Met | Only `hal` on 2026-12-15 09:06 PT, and in all 25 samples. The policy at that time named `hal`, `david` and `admin`, each with its reason. |
| `who \| grep -c '^admin .*console'` prints 0 | Met | Printed 0 on 2026-12-15 at 09:06 PT. |
| `grep -n "lms-up" docs/reference/install-and-server.md` on `master` prints lines in a section that records the resident model, TTLs, `iogpu.wired_limit_mb` and the console sessions | Met when this change is on `master` | It prints lines in "LM Studio residency policy and trial", whose subsections hold all four. |

#### Checks not run

These were in the original plan and did not happen: a request still in progress when the
TTL expires (whether it finishes); a controlled series of repeated cold starts; and timeout
and retry behavior. No change to the 3600 s TTL is proposed.

[VIL-1116](https://linear.app/villavicencio/issue/VIL-1116) remains Backlog.
Its future shared pilot/bench lock and before/after residency restoration are
separate work. Coordinate the trial away from bench activity. A future bench
restore should preserve the boot pin and on-demand policy, including the
prior 27B residency and expiry behavior.

#### 27B-only rollback

On failure to discover, cold-load, preserve context, serve callers, or expire
as planned, David stops the trial and waits for 27B requests to drain. Then:

1. Restore the backup `lms-up.sh` (the copy `$BAK` from "Deploy `lms-up.sh`"). It
   pins 27B under the old identifier `qwen3.8-27b`, which current callers don't use. To keep
   the qualified ID after a fresh login, change that load line's identifier to
   `qwen/qwen3.8-27b` (an unverified edit), and check `lms ps` after the next login.
2. In the running server, unload any JIT instance of 27B and load it pinned:
   `lms load qwen/qwen3.8-27b --identifier qwen/qwen3.8-27b -c 233984 --parallel 2 -y`
   with no TTL. This exact command is unverified. The tested restore on 2026-12-13 used
   the identifier `qwen3.8-27b`, before callers moved to `qwen/qwen3.8-27b`.
3. Verify the API ID, context 233984, parallelism 2, no TTL, the pilot preflight, and a
   short pilot-path request. Check 35B is still pinned and reachable through its normal
   route.

This uses the running LM Studio server and does not rerun the startup script.

### Reaching hal as `hal` (VIL-700)

**History only:** `hal` was the service account until 2026-12-17 and was deleted with its home on 2026-12-18; the aliases, setup and rollback steps below record VIL-700, while current sessions run as `david`, locally on hal or with `ssh hal` from the personal Mac.

| Alias | Logs in as | Key | Use |
|---|---|---|---|
| `hal` | `david` | the Mac's main key, `~/.ssh/id_ed25519` | Anything done as `david`, including `david`'s dotfiles clone |
| `hal-as-hal` on the Mac (after "Setup on the personal Mac") | `hal` | the Mac's main key | Claude and Codex sessions that run their own SSH commands as `hal`; David too |
| `hal-as-hal` on hal, as `david` (after "Setup on hal") | `hal` | `david`'s `~/.ssh/hal-as-hal` on hal, which `hal` accepts only from 127.0.0.1 and ::1 | The same, for sessions on hal (they run as `david`) |
| `hal-orca` | `hal` | `~/.ssh/hal-orca` | Orca's `hal-orca` environment only (its server on hal runs as `hal`) |
| `hal-svc` | `david` | the Mac's main key | Orca on the MacBook connecting to hal's Orca server; keep it in the MacBook's SSH settings |

`hal-as-hal` exists only where its setup below has been done: on the personal Mac, or on hal
as `david`. Until then the alias is missing there, and that machine's key is not on `hal`'s
`authorized_keys`.

`hal-svc` is also the name of an Orca environment, which is a different thing: the one the
`atlas` launcher opens its tabs on (`docs/reference/hermes-commands.md`). Those
tabs log in as `david` and run Atlas's tmux session as `david`, with no `sudo`
(`zsh/functions/atlas.sh`).

Rules:

- A Claude or Codex session that runs its own SSH commands as `hal` uses `hal-as-hal`, on the
  Mac and on hal alike. Never `hal-orca`, which is Orca's key; leave `hal-svc` to the MacBook
  Orca app.
- David's `atlas` launcher opens an Orca tab on the `hal-svc` environment, which logs in as
  `david`, and runs Atlas there as `david` with no `sudo` (`zsh/functions/atlas.sh`,
  `docs/reference/hermes-commands.md`; VIL-1812).
- A Claude Code session also needs a permission rule for the alias (step 4 on the Mac, step 6
  on hal).
- `hal-as-hal` is a full shell as `hal`. Read before you write, and avoid installs and
  service restarts while the overnight pilot uses the local models (the window is in
  `docs/reference/hermes-commands.md`, "The 27B is shared").

#### Setup on the personal Mac

The key is pinned to the Mac's tailnet address. Do the steps in
order; nothing here exists until you do it. Before step 1, check on the Mac that
`ssh -o BatchMode=yes hal-orca 'id -un'` prints `hal`, that `tailscale ip -4` prints an
address, and that `~/.ssh/id_ed25519.pub` exists.

1. **Add the Mac's main public key to `hal`'s `~/.ssh/authorized_keys`.** David runs this by
   hand on the personal Mac, in a terminal, as his own account; an agent session doesn't. It
   reaches hal as `hal` over `hal-orca`, because until this key is in, that is the only login
   as `hal` that needs no password. This is the one use of `hal-orca` outside Orca. No
   password is expected. If the ssh agent has dropped Orca's key, ssh asks for the `hal-orca`
   key's passphrase, not a hal account password.

   From the dotfiles checkout on the Mac, run `bash helpers/add_hal_as_hal_key.sh`. It sends
   only the key's type and base64 body, never the private key, and pins the new line to the
   Mac's tailnet IPv4 address, read from `tailscale ip -4` when it runs, with the same options
   as the `hal-orca` line. It refuses anything that isn't an ed25519 public key or a
   dotted-quad address. Only on a run that is about to append, it first makes a new backup
   (never overwriting an older one) and makes sure the file ends in a newline.
   After writing, it checks that the new line is the last line and that `ssh-keygen` reads it
   as one more key, then prints the options it wrote and the fingerprints now on hal. The key's
   comment becomes `mac-main-key hal-as-hal <date>`.

   If the key is already on hal, the script changes nothing. With exactly the intended
   options it exits 0. With any other options, or none, it prints that line's options next
   to the intended ones and exits 3; changing or removing that line is David's decision.
   Exit 1 means it refused, or a check failed before `authorized_keys` was changed. Exit 4
   means the write or a check after it failed; it names the backup to restore.

   Any other exit code means ssh or the shell on hal failed. The code doesn't tell you the
   state of the file, and neither does whether a backup exists. Look at the file instead.
   This lists its fingerprints and the options of any `mac-main-key hal-as-hal` line, without
   the key itself:

   ```bash
   ssh hal-orca 'ssh-keygen -lf ~/.ssh/authorized_keys; awk "/mac-main-key hal-as-hal/ { i = index(\$0, \"ssh-ed25519 \"); print (i > 1 ? substr(\$0, 1, i - 2) : \"(no options)\") }" ~/.ssh/authorized_keys'
   ```

   If the run made a backup, compare the file with the newest
   `~/.ssh/authorized_keys.bak-*`. Running the script again is safe: it adds the key only
   when it's missing, and it refuses a line with other options. `DOTFILES_DRY_RUN=1` prints
   what it would do and sends nothing. After changing the script, run
   `ci/hal-as-hal-key-checks.sh`.

2. **Add the alias to the Mac's `~/.ssh/config`**, above `Host *`. Edit the file on the Mac as
   your own account; no password. Host aliases are machine-local in this repo, so the block
   is not tracked:

   ```
   Host hal-as-hal
       HostName <hal's tailnet name: the HostName of the Host hal block>
       User hal
       IdentityFile ~/.ssh/id_ed25519
       IdentitiesOnly yes
       ServerAliveInterval 30
       ServerAliveCountMax 3
   ```

3. **Check it** on the Mac: `ssh -o BatchMode=yes hal-as-hal 'id -un'` prints `hal`. It logs
   in as `hal` with the main key and never asks for a password; BatchMode makes it fail
   instead. An authentication failure means step 1 is missing, or the connection didn't come
   from the pinned tailnet IPv4 address (see below). "Could not resolve hostname hal-as-hal"
   means step 2 is missing.

4. **Claude Code only:** add `Bash(ssh hal-as-hal:*)` to `~/.claude/settings.json` on the Mac.
   Agents can't write that file; David adds the rule. The file and the rule are Claude
   Code's; a Codex session follows its own approval settings.

#### Setup on hal

A Claude or Codex session on hal runs as `david` (VIL-1392). Its `hal-as-hal` uses a key of
its own, `david`'s `~/.ssh/hal-as-hal` on hal. The key's line in `hal`'s `authorized_keys`
starts with `from="127.0.0.1,::1",no-agent-forwarding,no-X11-forwarding`. The key has no
passphrase, so a session can use it with no one there to type one. The pin limits direct
connections with the key to ones that come from hal itself (127.0.0.1 or ::1); it checks where
a connection comes from, not where the key is. Once it's in, anything running as `david` on hal can act as `hal` without a password.
That is David's choice (2026-12-02): a full shell, not a forced command or a sudoers line. The
Mac's `hal-as-hal` is separate and doesn't change.

Do the steps in order, on hal as `david`; nothing here exists until you do it. Before step 1,
bring `david`'s dotfiles clone on hal to a `master` with this script's `hal-local` mode: first
check that `git -C ~/Projects/Personal/dotfiles branch --show-current` prints `master`, then
pull (from the Mac: `ssh hal 'git -C ~/Projects/Personal/dotfiles pull --ff-only'`).

1. **Create the key and add it to `hal`'s `~/.ssh/authorized_keys`.** David runs this by hand,
   on hal as `david`, in a terminal with a tty (for example `ssh -t hal` from the Mac); an
   agent session doesn't. sudo asks for David's password:

   ```bash
   bash ~/Projects/Personal/dotfiles/helpers/add_hal_as_hal_key.sh hal-local
   ```

   It refuses unless the machine's LocalHostName is `hal` (`scutil --get LocalHostName`) and
   the account is `david`. After those checks and the key checks below, it runs `sudo -k`, so
   sudo drops any cached credential, then `sudo -v`, so sudo asks for the password every time;
   it creates nothing until sudo accepts it. The one exception is a sudo policy that needs no
   password (NOPASSWD). If neither half of `~/.ssh/hal-as-hal` exists, it creates the key
   (ed25519, no passphrase). If both exist, it uses them when the public half matches the private one; it
   refuses one half alone, a pair that doesn't match, and a key with a passphrase. Then it
   appends the public half to `hal`'s `~/.ssh/authorized_keys` as `hal` (`sudo -H -u hal`), the
   same way the Mac's step 1 does: it checks the pin is exactly `127.0.0.1,::1`, refuses an
   `authorized_keys` that is a symbolic link or that `hal` doesn't own, makes a new
   backup before appending, never rewrites or removes an existing line, and checks the file after
   writing. The comment is `hal-local-key hal-as-hal <date>`. It prints the block for step 2;
   it never writes `~/.ssh/config`.

   The exit codes are the Mac's step 1's. 0: added, or already there with exactly the
   intended options. 1: refused (here also: not on hal as `david`, or sudo refused), or a
   check failed before `authorized_keys` was changed; a key this run created stays, and a
   rerun uses it. 3: the key is there with other options, or none; nothing changed, and that
   line is David's decision. 4: the write or a check after it failed; it names the backup to
   restore. Any other code means sudo or the shell failed; look at the file. This lists its
   fingerprints and the options of the `hal-local-key hal-as-hal` line:

   ```bash
   cd / && sudo -H -u hal /bin/bash -c 'ssh-keygen -lf ~/.ssh/authorized_keys; grep "hal-local-key hal-as-hal" ~/.ssh/authorized_keys | cut -d" " -f1'
   ```

   `DOTFILES_DRY_RUN=1` runs the host, account and key checks, prints what it would do and the
   block for step 2, and changes nothing (no sudo). Running the script again is safe. After
   changing it, run `ci/hal-as-hal-key-checks.sh`.

2. **Add the alias to `david`'s `~/.ssh/config` on hal**, above any `Host *` block, as the
   script printed it. Edit the file as `david`; no password. It is not tracked:

   ```
   Host hal-as-hal
       HostName 127.0.0.1
       User hal
       IdentityFile ~/.ssh/hal-as-hal
       IdentitiesOnly yes
   ```

3. **Accept hal's host key for 127.0.0.1 once**, if `david`'s `~/.ssh/known_hosts` doesn't
   have it: run `ssh hal-as-hal 'id -un'` without BatchMode, compare the fingerprint ssh shows
   with the one of the same type that
   `for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$f"; done` prints, and answer
   `yes` only if they match. If ssh doesn't ask, the key is known already.

4. **Check it** on hal as `david`: `ssh -o BatchMode=yes hal-as-hal 'id -un'` prints `hal`,
   and `ssh hal-as-hal 'grep "hal-local-key hal-as-hal" ~/.ssh/authorized_keys | cut -d" " -f1'`
   prints `from="127.0.0.1,::1",no-agent-forwarding,no-X11-forwarding`. "Host key verification
   failed" means step 3 is missing; "Permission denied (publickey)" means step 1 is missing or
   the connection didn't come from 127.0.0.1 or ::1; "Could not resolve hostname hal-as-hal"
   means step 2 is missing.

5. **Show that the pin refuses the key from anywhere else.** On hal, offer only this key to
   hal's tailnet name (the HostName of the Mac's `Host hal` block) instead of 127.0.0.1:

   ```bash
   ssh -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes -o HostKeyAlias=127.0.0.1 -i ~/.ssh/hal-as-hal hal@<hal's tailnet name> true
   ```

   It must fail with `Permission denied (publickey…)`: the connection now comes from hal's
   tailnet address, which the pin doesn't list. `-F /dev/null` leaves out `david`'s ssh config,
   so no other key or proxy comes into it, and `-i` with `IdentitiesOnly` offers only this key.
   `HostKeyAlias` checks hal's host key against the one step 3 accepted (the same sshd), so a
   host key error can't stand in for the refusal; any other error proves nothing. If it logs
   in, the pin isn't working: revoke the key (below). The private key never leaves hal.

6. **Claude Code only:** add `Bash(ssh hal-as-hal:*)` to `david`'s `~/.claude/settings.json` on
   hal. Agents can't write that file; David adds the rule. A Codex session follows its own
   approval settings.

#### What hal looks like after the setup

- sshd lets `hal` in by public key only (`Match User hal` → `AuthenticationMethods publickey`
  in `/etc/ssh/sshd_config.d/200-hal.conf`). There is no `AllowUsers` line. This is already
  so; neither setup changes it.
- `hal`'s `~/.ssh/authorized_keys` has one line per key. The `hal-orca` line and the Mac's
  main key's line are each pinned to the Mac's tailnet IPv4 address with
  `from="<that address>",no-agent-forwarding,no-X11-forwarding`. The `hal-orca` line is there
  already; the Mac's step 1 adds the main key's line with the same options. hal's step 1 adds
  the line for `david`'s key on hal, pinned with `from="127.0.0.1,::1",no-agent-forwarding,no-X11-forwarding`.
- The Mac's pin is IPv4 only. If ssh from the Mac ever reaches hal over the tailnet's IPv6
  address, hal refuses both of the Mac's keys.

#### Revoking hal's `hal-as-hal` key

This section doesn't revoke the Mac's main key (its `mac-main-key hal-as-hal` line in `hal`'s
authorized_keys); a later ticket documents that.

In `david`'s own shell on hal, run `sudo -u hal -e ~hal/.ssh/authorized_keys` (David's
password), delete every line that carries the key's marker, `hal-local-key hal-as-hal`, and
save. Deleting every such line also removes the line of an older key the helper added before a
replacement. Leave every other line as it is. sudoedit (`sudo -e`) edits a copy and copies it
back over the file only if you changed and saved it; quit without saving and the file stays as
it was. That is the safety net, so there is no separate backup.

The proof offers only this key:
`ssh -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes -i ~/.ssh/hal-as-hal hal@127.0.0.1 true`
fails with `Permission denied (publickey…)`. Run it in `david`'s own shell on hal, before you
delete `~/.ssh/hal-as-hal` (without the key file, ssh has no key to offer and can fail the same
way). Any other failure proves nothing: "Connection refused", "Host key verification failed" or
a timeout mean ssh never got as far as offering the key. If it logs in, some line still holds
this exact key: find it by the key's base64 body (the second field of its `.pub`) and delete it.

After the proof, deleting the key files and the alias block is tidying up: without its line,
the key opens nothing.

### One dotfiles clone on hal (VIL-700)

**History only:** the `hal` account, its home and its clone were removed on 2026-12-18; the shared-clone and rollback steps below record VIL-700, while `david` now owns and pulls the only dotfiles clone.

After the move:

- `david` owns the one clone. `hal`'s 24 dotfiles links (`LINKS` in
  `helpers/hal_shared_clone.sh`) and `hal`'s `~/.claude/CLAUDE.md` point into it; the file
  CLAUDE.md replaced is `~/.claude/CLAUDE.md.pre-vil700`. One link,
  `~/.config/herdr/config.toml`, stays dead: `herdr/` is gone from the repo.
- Pull as `david` only: `ssh hal 'git -C ~/Projects/Personal/dotfiles pull --ff-only'`. Don't
  run git in that clone as `hal`, and don't give `hal` a `safe.directory` entry for it.
- `hal` gets into `david`'s home through one ACL entry on that folder, `user:hal allow search`,
  and reads the clone through its group and other permissions (`hal` is in `david`'s group,
  `staff`). It can also read whatever else in `david`'s home is open to that group or to all
  accounts. Before adding the entry, step 2 closes four paths
  David chose (2026-11-16): `~/.claude/file-history`, `~/.claude/shell-snapshots` and
  `~/scratch` to mode 700, `~/env.sh` to 600. The mode each had before step 2 first changed
  it goes to `~/.vil-700-modes-before-acl`. Nothing else is closed (`~/.cache`, `~/.local` and
  `~/.agents` stay as they are, by David's choice); step 2 prints the top level of what stays
  open to `hal`, judged by group and other mode bits alone.
- `hal` can search `david`'s home but not list it. Under `NO_CASE_GLOB` (set in `zsh/zshrc`)
  zsh lists every directory on a pattern's path, so an absolute glob through `david`'s home
  finds nothing for `hal` ("no matches found"). `zsh/functions.sh` turns `CASE_GLOB` back on
  while it lists its files, and step 5 runs `zsh/functions.sh` as `hal` with `zshrc`'s glob options and checks that it
  defines functions from that folder.
- Anything that runs as `david`, the overnight pilot included, can change files `hal` runs.
  David chose this layout knowing that; Atlas's hourly check is the alarm for it.
- Don't run `DOTFILES_PROFILE=server ./install` as `hal` from `david`'s clone until VIL-736:
  it writes into the repo.
- A dotfiles link added to the repo after the move is made by hand as `hal`, pointing at the
  same file in `david`'s clone; nothing on hal creates it until the server install can run as
  `hal` (VIL-736). `~/.local/bin/model-credit` is the first (VIL-1037): as `hal`,
  `ln -s ~david/Projects/Personal/dotfiles/bin/model-credit ~/.local/bin/model-credit`.
  `LINKS` in `helpers/hal_shared_clone.sh` stays the move's inventory of the 24 links it made;
  a link added afterwards doesn't go into it.
- `hal`'s old clone moves to `~/Projects/Personal/dotfiles.pre-vil700` after one night
  (step 7). Nothing deletes it.

**Atlas's hourly check.** Hermes cron job `637debb93470` runs
`~/.hermes/scripts/dotfiles-sync-check.sh` as `hal` and sends what it prints to David's Slack
DM; empty output sends nothing, and a non-zero exit sends an error alert. Step 3 makes that
file a copy of `helpers/hal_dotfiles_sync_check.sh` (Hermes refuses a script that resolves
outside `~/.hermes/scripts`) and keeps the original beside it as
`dotfiles-sync-check.sh.pre-vil700`; the job itself doesn't change. The check watches the
clone `hal`'s `~/.config/zsh/.zshrc` link points into, without running git in it, and reports
when:

- the clone is behind GitHub's master, or on a commit that isn't on master;
- a tracked file outside submodules differs from the repo at the commit the clone is on (at
  master, if that commit isn't on master), in content or executable bit, or is missing, unreadable, or a link where the repo has a file.
  This is the tamper alarm: `hal` runs these files, and anything running as `david` can change
  them;
- the clone has files, outside `.git` and submodules, that commit doesn't;
- the installed check isn't master's copy; the report gives the command (step 3 again, once
  `david`'s clone is on master).

It doesn't print a report identical to the last one it recorded. It exits 1 when it can't
check or can't write its state file; its last line says why. `DOTFILES_DRY_RUN=1` fetches
nothing and writes no state.

**The move.** Run the steps in order, from the dotfiles checkout on the personal Mac. Avoid
the overnight pilot's window for steps 1 to 4 (`docs/reference/hermes-commands.md`, "The 27B
is shared").

| # | Runs as | Command | Exit 0 means |
|---|---|---|---|
| 1 | David, on the Mac | `bash helpers/hal_shared_clone_sync.sh` | both clones are on the commit GitHub's master had when it started |
| 2 | `david` | `ssh hal 'bash ~/Projects/Personal/dotfiles/helpers/hal_shared_clone.sh acl'` | each of the four paths is missing or closed (its mode 700 or 600, and no ACL entry on it that allows anything), and `user:hal allow search` is the only entry for `hal` on `david`'s home |
| 3 | `hal` | `ssh hal-as-hal 'bash ~david/Projects/Personal/dotfiles/helpers/hal_shared_clone.sh sync-check'` | the installed check is an executable copy of the shared clone's, and the original is kept as `dotfiles-sync-check.sh.pre-vil700` |
| 4 | `hal` | the same, with `relink` | the 24 links and `~/.claude/CLAUDE.md` point into `david`'s clone, and `CLAUDE.md.pre-vil700` is a file |
| 5 | `hal` | the same, with `verify` | step 4's state; step 3's, for the clone as it is now; each linked file is readable (the herdr link aside); the scan of `hal`'s home finds no other symlink to the old clone or a path inside it; and `zsh/functions.sh`, run as `hal` with `zshrc`'s glob options, defines a function from `zsh/functions` |
| 6 | | one night of Atlas's check | |
| 7 | `hal` | the same, with `retire-old-clone` | `hal`'s clone is at `~/Projects/Personal/dotfiles.pre-vil700` |

Step 2 refuses, changing nothing, if one of the four paths is a link or has an ACL entry that
allows access: it doesn't remove entries it didn't add. The scan in step 5 (and in step 7,
which runs step 5's checks before moving anything) skips `Library`, `Desktop`, `Documents`,
`Downloads`, `Movies`, `Music` and `Pictures`, which macOS closes to ssh sessions, and
`.Trash`. It stays on the home's own disk, matches a symlink only when its target, as written, is
the old clone's full path or a path inside it (a relative link isn't caught), and doesn't look inside files.

Exit codes, for every step: 0 as in the table (each step of `helpers/hal_shared_clone.sh`
but `verify` says `done already` when it was in that state before the run). 1: not in that
state; the step either refused, changing nothing, or failed partway, and its messages say what it changed. Running it again is safe, or undo it as below.
2: a step name the script doesn't know. Any other code means ssh or the shell failed; to see
where things stand, run `verify` or the step with `DOTFILES_DRY_RUN=1`. That runs a step's
checks, changes nothing, and exits 0 when the step is done or its checks pass, 1 when they
don't (a real run can still fail where the checks don't look: a write, or for step 1 a clone that
can't be fast-forwarded). For step 1 it goes in front of the command; for the others, inside the quotes:
`ssh hal-as-hal 'DOTFILES_DRY_RUN=1 bash ~david/Projects/Personal/dotfiles/helpers/hal_shared_clone.sh relink'`.

Undoing, newest step first. Each is a step of `helpers/hal_shared_clone.sh`, run as `hal` like
step 3 unless it says `david`. None compares the two clones, so a pull as `david` since the
move doesn't stop one.

- Step 7: `restore-old-clone`. Exit 0: `hal`'s clone is back at `~/Projects/Personal/dotfiles`.
- Step 4: `relink-rollback` (after `restore-old-clone`, if step 7 ran) points the links back
  and puts `CLAUDE.md.pre-vil700` back. Exit 0: the 24 links point into `hal`'s clone, and
  `~/.claude/CLAUDE.md` is a file.
- Step 3: `sync-check-rollback`, optional, since the new check works with either clone. It
  refuses while `hal`'s `.zshrc` link points anywhere but `hal`'s own clone, because the
  original check runs git in the clone the links point into. Exit 0: the installed check is
  the original.
- Step 2: `acl-rollback`, as `david`
  (`ssh hal 'bash ~/Projects/Personal/dotfiles/helpers/hal_shared_clone.sh acl-rollback'`),
  only after `relink-rollback`: removing the entry while `hal`'s links point into `david`'s
  clone breaks `hal`'s shell and git, and as `david` the step can't see those links. Exit 0:
  `david`'s home has no entry for `hal`, and each path step 2 changed that was still at its
  closed mode is back at its recorded mode (a path without a record, such as one step 2
  found already closed, stays as it is).
- Step 1: nothing to undo.

After changing any of the three scripts, run `ci/hal-shared-clone-checks.sh`.

### Hermes turns interrupted by a host reboot

On hal the `dev.hal.hermes-boot-recovery` LaunchAgent runs as david when automatic
login starts the GUI session. It waits for the default Hermes gateway and its session
store to be ready on the new boot. It reads the admissions database and acknowledges
only `unknown` admissions from older gateway owners, using `hermes sessions discard
--yes` with explicit admission IDs. If another gateway process has already restarted
during this boot before the first recovery scan, its lost turns can be included too.
Started, queued and already settled admissions are left alone. The lost input is
never replayed.

The completion stamp and pending notices live in the owner-only
`~/.local/state/hal-hermes-boot-recovery/` directory. The Orca automation
“Report Hermes turns lost on hal reboot” checks for pending notices and posts each
affected session title to Infrastructure Home, asking David to resend his last
request. If a post is delayed, the notice remains on disk. A boot with no unfinished
work and no old unknown admissions creates no new notices. Reconciling unfinished work
can create a notice without a new discard. Earlier unacknowledged notices survive the reboot.

For the next authorized reboot, verify `david` owns the console after automatic login,
then check the job's exit and run
`/usr/bin/python3 ~/.local/bin/hal-hermes-boot-recovery.py --verified` from the
post-boot check. Successful verification means the recovery pass finished on the
current boot. Test the lost-turn branch only with a separate temporary HOME containing
a synthetic default gateway status and admissions database under `.hermes/`, a stub
`.local/bin/hermes` and its own recovery state directory. Selecting another Hermes
profile under david's live HOME does not isolate this job. Never run the mutation test
against the live database.

### Orca and Obscura after power loss

On hal, david auto-logs in after macOS boots. The `dev.hal.orcad` LaunchAgent watches
`~/.orca-remote/orcad-active.json`. While `~/.orca-remote/.orcad-activation-transaction` exists, it waits:
pre-boot transactions are abandoned; a same-boot one defers startup until its newest timestamp is 24 hours
old, even if an updater still runs. It logs wait start/end once and rechecks before moving stale files,
publishing markers and starting Orca; checks do not lock, so an update starting between a check and a write
or start is missed.

When a healthy same-user Orca listens only on `127.0.0.1`, the launcher reads only `boundEndpoint` and
optional `health.pid` from `.orcad-readiness` (never printed; pairing secrets), requires a matching
same-user `orcad.js` `127.0.0.1` listener, and runs tailnet-only
`tailscale serve --bg --tcp=6801 tcp://127.0.0.1:<port>` (or
`/Applications/Tailscale.app/Contents/MacOS/Tailscale` when `tailscale` is off the job PATH). It runs
`tailscale serve --tcp=6801 off` for a same-user Orca on `*:6801` or before starting Orca. Serve runs only
when the wanted route differs from the last set; the last is unknown at job start, so the first pass
corrects a stale route. Failures and timeouts are logged once and retried later, never blocking Orca
startup; `off` with no route succeeds. Before a route or starting Orca, one occupancy check requires `lsof`
success, probes `127.0.0.1` for listeners hidden from it, allows a verified loopback Orca on 6801, and waits
for any other listener on 6801. A same-user Orca on `0.0.0.0:6801` is left alone. After winning Orca's
profile lock and passing these checks, a replacement archives old markers and refused owner-only
dead-process sockets in `~/.orca-remote/stale-startup-*`.

For `server/orcad-start.py` changes, run `ci/orcad-start-checks.sh`; CI's `macos-server` job runs it too.

To stage the job on hal as david from the Dotfiles checkout:

```sh
(
  set -eu
  umask 077
  mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
  agent="$HOME/Library/LaunchAgents/dev.hal.orcad.plist"
  bin="$HOME/.local/bin/hal-orcad-start.py"
  brew_prefix=$(brew --prefix)
  staged_agent= staged_bin=
  trap 'rm -f "$staged_agent" "$staged_bin"' EXIT
  [ ! -d "$agent" ] && [ ! -d "$bin" ] || { echo "Refusing a directory destination" >&2; exit 1; }
  staged_agent=$(mktemp "$agent.XXXXXX")
  staged_bin=$(mktemp "$bin.XXXXXX")
  install -m 700 server/orcad-start.py "$staged_bin"
  sed -e "s|__HOME__|$HOME|g" -e "s|__BREW_PREFIX__|$brew_prefix|g"     server/dev.hal.orcad.plist.in > "$staged_agent"
  plutil -lint "$staged_agent"
  mv "$staged_bin" "$bin"
  mv "$staged_agent" "$agent"
  domain="gui/$(id -u)"
  rc=0
  launchctl print "$domain/dev.hal.orcad" >/dev/null 2>&1 || rc=$?
  case $rc in
    0) ;;
    113) launchctl bootstrap "$domain" "$agent" ;;
    *) echo "Cannot determine whether dev.hal.orcad is loaded (status $rc)" >&2; exit "$rc" ;;
  esac
)
```

Staging a newer copy leaves the running process in place. To replace only a waiting job process,
confirm its log ends on the transaction wait message and its job PID has no `orcad.js` child,
then run `launchctl kickstart -k "gui/$(id -u)/dev.hal.orcad"`; otherwise the next login uses it.

Check the job with `launchctl print "gui/$(id -u)/dev.hal.orcad"` and its log at
`~/Library/Logs/orcad-start.log`. Before a managed Orca update that stops or replaces the server,
unload the supervisor and wait until launchd has removed it:

```sh
domain="gui/$(id -u)"
job="$domain/dev.hal.orcad"
launchctl bootout "$job" || { echo "Could not unload $job" >&2; exit 1; }
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  rc=0
  launchctl print "$job" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 113 ] && break
  [ "$rc" -eq 0 ] || { echo "Cannot inspect $job (status $rc)" >&2; exit 1; }
  sleep 1
done
[ "$rc" -eq 113 ] || { echo "$job is still loaded after 10 seconds" >&2; exit 1; }
```

Run the managed update only after that check. If the update or its health check fails, leave this
supervisor unloaded, restore the known-good managed Orca build with Orca's own installer, and check
its health before continuing. Once a build is healthy, run `launchctl bootstrap "$domain"
"$HOME/Library/LaunchAgents/dev.hal.orcad.plist"` and check the job log.

The Obscura container uses a private temporary filesystem for its disposable artifact capture
directory. The runtime takes its normal exclusive lock inside that mount. A new container start
gets an empty mount, so a stale lock from an unclean exit cannot carry over. When recreating hal's
container, carry forward this Docker argument:

```sh
--tmpfs /var/lib/browse-gateway/artifacts:rw,noexec,nosuid,nodev,size=128m,mode=0700,uid=0,gid=0
```

Keep the separate consumers and credential vault bind mounts. Check `docker inspect
browse-gateway-http` for the mount and use `hermes mcp test browse-gateway` to verify authenticated
tool discovery. For a host reboot check, observe hal from another machine and confirm the MacBook's
Orca client connects. On hal, run `/usr/sbin/lsof -nP -iTCP:6801 -sTCP:LISTEN -Fp -Ft -Fn` and check:
- launcher-started wildcard Orca: log says `Orca listening on 0.0.0.0:6801 as PID N`, N is the job's `orcad.js` child and owns `tIPv4` `n*:6801`;
- existing wildcard Orca: another parent's same-user `orcad.js` owns `n*:6801`, with no start line in this boot's log;
- routed loopback Orca: `Tailscale serve status` (app binary) forwards 6801 to `tcp://127.0.0.1:<port>`, a same-user `orcad.js` owns that `127.0.0.1:<port>` from `.orcad-readiness`, nothing owns `*:6801`, and the MacBook client connects.
