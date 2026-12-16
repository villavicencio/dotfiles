#!/usr/bin/env bash
#
# dv-sync-agents-checks.sh — exercise bin/dv-sync-agents, bin/dv-update and
# helpers/install_dv_sync_agents.sh on temp folders (VIL-1725). Runs in install-matrix's linux
# leg and by hand; BSD and GNU tools both work.
#
#   ci/dv-sync-agents-checks.sh   exit 0 when every case behaves
#
# Every run gets a fake HOME under a temp dir with a fake installed_plugins.json and plugin
# tree, a stub for the freshness check (no network, no gh) and, for dv-update, a fake claude.
# Nothing here touches the real ~/.agents, ~/.claude, ~/Library or launchd.
# Cases are eval'd strings, so shellcheck sees their variables as unused.
# shellcheck disable=SC2016,SC2034
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SYNC="$REPO/bin/dv-sync-agents"
UPDATE="$REPO/bin/dv-update"
INSTALLER="$REPO/helpers/install_dv_sync_agents.sh"

T="$(mktemp -d)" || { echo "mktemp -d failed" >&2; exit 1; }
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT

pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1"; fi; }

STUB="$T/stub"; mkdir -p "$STUB"
printf '%s\n' '#!/bin/sh' 'echo "stub-check: ok $(basename "$2")"' > "$STUB/check"
printf '%s\n' '#!/bin/sh' 'echo "stub-check: no network" >&2; exit 3' > "$STUB/check-fail"
printf '%s\n' '#!/bin/sh' ': > "$HOLD_STARTED"' 'n=0' \
  'while [ ! -e "$HOLD_RELEASE" ] && [ "$n" -lt 400 ]; do sleep 0.05; n=$((n+1)); done' \
  '[ -e "$HOLD_RELEASE" ] || exit 98' 'echo "stub-check: ok $(basename "$2")"' > "$STUB/check-hold"
chmod +x "$STUB/check" "$STUB/check-fail" "$STUB/check-hold"

# mkplugin DIR VERSION: a plugin tree shaped like Claude Code's cache copy.
mkplugin() {
  local d="$1" v="$2" s
  mkdir -p "$d/.claude-plugin" "$d/scripts"
  : > "$d/.in_use"
  echo '{}' > "$d/.claude-plugin/plugin.json"
  echo "# stub $v" > "$d/scripts/dv_latest_check.py"
  for s in handoff pickup ticket; do
    mkdir -p "$d/skills/$s"
    printf -- '---\nname: %s\ndescription: "x: y"\nlicense: Apache-2.0\nmetadata:\n  author: villavicencio\n  version: "%s"\n---\n\n# %s\n' "$s" "$v" "$s" > "$d/skills/$s/SKILL.md"
  done
  chmod +x "$d/scripts/dv_latest_check.py"
}
# mkhome NAME VERSION: a fake HOME with one installed dv entry; sets H and SRC.
mkhome() {
  H="$T/$1"; SRC="$H/.claude/plugins/cache/villavicencio-skills/dv/$2"
  mkdir -p "$H/.claude/plugins" "$H/.agents/skills/orca-skill"
  echo "orca" > "$H/.agents/skills/orca-skill/SKILL.md"
  mkplugin "$SRC" "$2"
  printf '{"version":2,"plugins":{"dv@villavicencio-skills":[{"scope":"user","installPath":"%s","version":"%s","lastUpdated":"2026-12-14T00:00:00Z"}]}}\n' "$SRC" "$2" > "$H/.claude/plugins/installed_plugins.json"
}
# run: the sync under the fake HOME $H with the check stubbed; sets OUT and RC.
run() { OUT="$(HOME="$H" DV_SYNC_CHECK_CMD="$STUB/check" "$SYNC" 2>&1)"; RC=$?; }
tree() { (cd "$1" && find . -print | sort); }
siblings_ok() { [ "$(cat "$H/.agents/skills/orca-skill/SKILL.md")" = orca ]; }
wait_for_file() { # bound every background wait; return 1 if the file never appears
  local file="$1" n=0
  while [ ! -e "$file" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n+1)); done
  [ -e "$file" ]
}

# 1. First copy.
mkhome a 1.0.0
run
LIVE="$H/.agents/skills/dv"
ok "first copy exits 0" '[ $RC -eq 0 ]'
ok "first copy prints the rescan note" 'case "$OUT" in *"Codex Skills page to rescan"*) true ;; *) false ;; esac'
ok "scripts sit two levels above each skill" '[ -f "$LIVE/skills/handoff/../../scripts/dv_latest_check.py" ]'
ok "marker has version, source, time, tree" 'grep -q "^version=1.0.0$" "$LIVE/.dv-sync" && grep -q "^source=$SRC$" "$LIVE/.dv-sync" && grep -q "^synced_at=" "$LIVE/.dv-sync" && grep -q "^tree=[0-9a-f]\{64\}$" "$LIVE/.dv-sync"'
ok ".in_use is not copied" '[ ! -e "$LIVE/.in_use" ] && [ -e "$SRC/.in_use" ]'
ok "no symlinks in the copy" '[ -z "$(find "$LIVE" -type l)" ]'
ok "staging and aside are gone" '[ ! -e "$H/.agents/skills/.dv-sync-staging" ] && [ ! -e "$H/.agents/skills/.dv-sync-old" ]'
ok "log has the copy line and the stubbed check line" 'grep -q " copied dv 1.0.0 " "$H/Library/Logs/dv-sync.log" && grep -q "check: stub-check: ok handoff" "$H/Library/Logs/dv-sync.log"'
ok "sibling folder untouched" 'siblings_ok'

# 2. No-op on rerun.
before="$(tree "$LIVE")"; logsum="$(cksum < "$H/Library/Logs/dv-sync.log")"; msum="$(cksum < "$LIVE/.dv-sync")"
run
ok "rerun exits 0 and prints nothing" '[ $RC -eq 0 ] && [ -z "$OUT" ]'
ok "rerun leaves tree, log and marker unchanged" '[ "$(tree "$LIVE")" = "$before" ] && [ "$(cksum < "$H/Library/Logs/dv-sync.log")" = "$logsum" ] && [ "$(cksum < "$LIVE/.dv-sync")" = "$msum" ]'

# 3. A drifted copy (same version, edited file) is repaired.
echo "tampered" >> "$LIVE/skills/pickup/SKILL.md"
run
ok "drifted copy is re-copied" '[ $RC -eq 0 ] && ! grep -q tampered "$LIVE/skills/pickup/SKILL.md"'
ok "drift repair needs no backup (marked copy)" '[ ! -e "$H/.agents/dv-backups" ]'

# 4. A new release replaces the old one.
mkplugin "$T/a/.claude/plugins/cache/villavicencio-skills/dv/1.1.0" 1.1.0
SRC2="$T/a/.claude/plugins/cache/villavicencio-skills/dv/1.1.0"
printf '{"version":2,"plugins":{"dv@villavicencio-skills":[{"scope":"user","installPath":"%s","version":"1.1.0","lastUpdated":"2026-12-15T00:00:00Z"}]}}\n' "$SRC2" > "$H/.claude/plugins/installed_plugins.json"
run
ok "new release is copied" '[ $RC -eq 0 ] && grep -q "^version=1.1.0$" "$LIVE/.dv-sync" && grep -q "1.1.0" "$LIVE/skills/ticket/SKILL.md"'

# 5. A failing freshness check is logged and does not undo the copy.
mkhome b 1.0.0
OUT="$(HOME="$H" DV_SYNC_CHECK_CMD="$STUB/check-fail" "$SYNC" 2>&1)"; RC=$?
ok "failed check: exit 0, copy kept, failure logged" '[ $RC -eq 0 ] && [ -f "$H/.agents/skills/dv/.dv-sync" ] && grep -q "check failed (exit 3): stub-check: no network" "$H/Library/Logs/dv-sync.log"'

# 6. Refusals leave the live copy untouched.
refuse() { # name: setup runs after a good first copy; the second run must fail and change nothing
  local name="$1"; shift
  mkhome "r-$name" 1.0.0; run
  local LV="$H/.agents/skills/dv" snap logn
  snap="$(tree "$LV")|$(cat "$LV/.dv-sync")"; logn="$(wc -l < "$H/Library/Logs/dv-sync.log")"
  "$@"
  run
  ok "refuse $name: non-zero with one line" '[ $RC -ne 0 ] && [ "$(printf "%s\n" "$OUT" | wc -l)" -eq 1 ]'
  ok "refuse $name: live copy untouched" '[ "$(tree "$LV")|$(cat "$LV/.dv-sync")" = "$snap" ] && [ ! -e "$H/.agents/skills/.dv-sync-staging" ]'
  ok "refuse $name: failure logged" '[ "$(wc -l < "$H/Library/Logs/dv-sync.log")" -gt "$logn" ] && tail -n1 "$H/Library/Logs/dv-sync.log" | grep -q FAILED'
  ok "refuse $name: sibling untouched" 'siblings_ok'
}
newrelease() { # point the fake install at a new version 2.0.0 tree, then let the caller break it
  NEW="$H/.claude/plugins/cache/villavicencio-skills/dv/2.0.0"; mkplugin "$NEW" 2.0.0
  printf '{"version":2,"plugins":{"dv@villavicencio-skills":[{"scope":"user","installPath":"%s","version":"2.0.0","lastUpdated":"2026-12-15T00:00:00Z"}]}}\n' "$NEW" > "$H/.claude/plugins/installed_plugins.json"
}
no_entry()   { echo '{"version":2,"plugins":{}}' > "$H/.claude/plugins/installed_plugins.json"; }
no_file()    { rm -f "$H/.claude/plugins/installed_plugins.json"; }
bad_json()   { echo 'not json' > "$H/.claude/plugins/installed_plugins.json"; }
no_path()    { newrelease; rm -rf "$NEW"; }
bad_version(){ newrelease; sed -i.bak 's/version: "2.0.0"/version: "1.9.9"/' "$NEW/skills/pickup/SKILL.md"; rm -f "$NEW/skills/pickup/SKILL.md.bak"; }
src_symlink(){ newrelease; ln -s /etc "$NEW/skills/evil"; }
file_symlink(){ newrelease; ln -s ../../scripts/dv_latest_check.py "$NEW/skills/handoff/link.md"; }
no_checker() { newrelease; rm "$NEW/scripts/dv_latest_check.py"; }
refuse "missing-entry" no_entry
refuse "missing-file" no_file
refuse "unreadable-json" bad_json
refuse "missing-installpath" no_path
refuse "wrong-skill-version" bad_version
refuse "symlinked-dir-in-source" src_symlink
refuse "symlinked-file-in-source" file_symlink
refuse "missing-checker" no_checker

# 7. A hand copy (no marker) is moved to a dated backup, never deleted.
mkhome c 1.0.0
mkdir -p "$H/.agents/skills/dv/skills/old"; echo "hand" > "$H/.agents/skills/dv/skills/old/SKILL.md"
run
BK="$(find "$H/.agents/dv-backups" -mindepth 1 -maxdepth 1 -name 'dv.*' | head -n1)"
ok "hand copy: sync succeeds, marker written" '[ $RC -eq 0 ] && [ -f "$H/.agents/skills/dv/.dv-sync" ]'
ok "hand copy: moved to dv-backups/dv.<date> with its content" '[ -n "$BK" ] && [ "$(cat "$BK/skills/old/SKILL.md")" = hand ]'
ok "hand copy: backup is outside ~/.agents/skills" 'case "$BK" in "$H/.agents/skills/"*) false ;; *) true ;; esac'
ok "hand copy: new copy has no leftovers of the old one" '[ ! -e "$H/.agents/skills/dv/skills/old" ]'
ok "hand copy: log names the backup" 'grep -q "unmarked copy moved to $H/.agents/dv-backups/dv\." "$H/Library/Logs/dv-sync.log"'
ok "hand copy: sibling untouched" 'siblings_ok'
# A symlinked target is refused, not followed.
mkhome d 1.0.0; mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" "$H/.agents/skills/dv"
run
ok "symlinked target refused" '[ $RC -ne 0 ] && [ -z "$(ls -A "$T/elsewhere")" ]'

# 8. dv-update: fake claude exits non-zero ("already current"); the sync still runs.
mkhome e 1.0.0
FB="$T/fakebin"; mkdir -p "$FB"
printf '%s\n' '#!/bin/sh' 'echo "claude $*" >> "$CLAUDE_LOG"' 'case "$2" in update) exit 1 ;; esac' 'exit 0' > "$FB/claude"; chmod +x "$FB/claude"
CLAUDE_LOG="$T/claude.log"; export CLAUDE_LOG
OUT="$(HOME="$H" PATH="$FB:$PATH" DV_SYNC_CHECK_CMD="$STUB/check" "$UPDATE" 2>&1)"; RC=$?
ok "dv-update: runs both claude commands in order" '[ "$(cat "$CLAUDE_LOG")" = "claude plugin marketplace update villavicencio-skills
claude plugin update dv@villavicencio-skills" ]'
ok "dv-update: update exit 1 with the version unchanged does not stop the sync" '[ $RC -eq 0 ] && [ -f "$H/.agents/skills/dv/.dv-sync" ]'
ok "dv-update: says what it saw and prints the rescan note" 'case "$OUT" in *"treating dv as current"*"Codex Skills page to rescan"*) true ;; *) false ;; esac'
OUT="$(HOME="$H" PATH="$FB:$PATH" DV_SYNC_CHECK_CMD="$STUB/check" "$UPDATE" 2>&1)"
ok "dv-update: second run adds only claude's own notes (no copy)" 'case "$OUT" in *"copied dv"*) false ;; *) true ;; esac'
# Without claude on PATH the sync still runs.
mkhome f 1.0.0
OUT="$(HOME="$H" PATH="/usr/bin:/bin" DV_SYNC_CHECK_CMD="$STUB/check" "$UPDATE" 2>&1)"; RC=$?
ok "dv-update: no claude, still syncs" '[ $RC -eq 0 ] && [ -f "$H/.agents/skills/dv/.dv-sync" ]'

# 8b. All sync invocations share one entry point. Hold the first run in its post-copy check,
# then start a second against a newer release: the second must not finish until the first exits.
mkhome concurrent 1.0.0
HOLD_STARTED="$T/check-started"; HOLD_RELEASE="$T/check-release"
A_RC="$T/concurrent-a.rc"; B_RC="$T/concurrent-b.rc"; B_STARTED="$T/concurrent-b.started"
(
  HOME="$H" DV_SYNC_CHECK_CMD="$STUB/check-hold" HOLD_STARTED="$HOLD_STARTED" HOLD_RELEASE="$HOLD_RELEASE" \
    "$SYNC" > "$T/concurrent-a.out" 2>&1
  echo $? > "$A_RC"
) &
A_PID=$!
ok "concurrent syncs: first run reaches its post-copy check" 'wait_for_file "$HOLD_STARTED"'
newrelease
(
  : > "$B_STARTED"
  HOME="$H" DV_SYNC_CHECK_CMD="$STUB/check" "$SYNC" > "$T/concurrent-b.out" 2>&1
  echo $? > "$B_RC"
) &
B_PID=$!
ok "concurrent syncs: second run starts" 'wait_for_file "$B_STARTED"'
second_early=no; n=0
while [ "$n" -lt 40 ]; do
  if [ -e "$B_RC" ]; then second_early=yes; break; fi
  sleep 0.05; n=$((n+1))
done
: > "$HOLD_RELEASE"
ok "concurrent syncs: both runs finish within the deadline" 'wait_for_file "$A_RC" && wait_for_file "$B_RC"'
[ -e "$A_RC" ] || kill "$A_PID" 2>/dev/null || true
[ -e "$B_RC" ] || kill "$B_PID" 2>/dev/null || true
wait "$A_PID" 2>/dev/null || true
wait "$B_PID" 2>/dev/null || true
ok "concurrent syncs: second waits for the first run" '[ "$second_early" = no ]'
ok "concurrent syncs: both runs succeed" '[ -f "$A_RC" ] && [ -f "$B_RC" ] && [ "$(cat "$A_RC")" = 0 ] && [ "$(cat "$B_RC")" = 0 ]'
ok "concurrent syncs: newer release wins after serialization" 'grep -q "^version=2.0.0$" "$H/.agents/skills/dv/.dv-sync"'

# 9. The installer: render everywhere; dry run and install on macOS only (it refuses other systems), under a fake HOME with a stub launchctl.
PL="$("$INSTALLER" --home /home/x --brew-prefix /brew --render)"
ok "render fills both placeholders" 'case "$PL" in *@HOME@*|*@BREW_PREFIX@*) false ;; *"/home/x/Library/Application Support/dv-sync-agents/dv-sync-agents"*"/brew/bin"*) true ;; *) false ;; esac'
ok "render sets RunAtLoad, a daily calendar entry and a quiet job" 'case "$PL" in *RunAtLoad*StartCalendarInterval*DV_SYNC_QUIET*|*DV_SYNC_QUIET*RunAtLoad*StartCalendarInterval*) true ;; *) false ;; esac'
ok "render refuses a relative home" '! "$INSTALLER" --home rel --brew-prefix /brew --render >/dev/null 2>&1'
mkhome g 1.0.0
if [ "$(uname -s)" = Darwin ]; then
  OUT="$(DOTFILES_DRY_RUN=1 "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "installer dry run changes nothing" '[ $RC -eq 0 ] && [ ! -e "$H/Library/LaunchAgents" ] && [ ! -e "$H/.local" ]'
  printf '%s\n' '#!/bin/sh' 'echo "launchctl $*" >> "$LAUNCHCTL_LOG"' \
    'case "$1" in' \
    '  print) [ -f "$LOADED" ] ;;' \
    '  bootstrap) : > "$LOADED" ;;' \
    '  bootout) [ -z "${BOOTOUT_FAIL:-}" ] || exit 5; rm -f "$LOADED" ;;' \
    'esac' > "$STUB/launchctl"; chmod +x "$STUB/launchctl"
  LAUNCHCTL_LOG="$T/launchctl.log"; LOADED="$T/loaded"; export LAUNCHCTL_LOG LOADED
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  P="$H/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist"
  ok "installer: writes a plist that plutil accepts" '[ $RC -eq 0 ] && plutil -lint "$P" >/dev/null'
  ok "installer: copies both scripts and links dv-update" '[ -x "$H/Library/Application Support/dv-sync-agents/dv-sync-agents" ] && [ -L "$H/.local/bin/dv-update" ]'
  ok "installer: bootstraps the job" 'grep -q "bootstrap gui/.* $P" "$LAUNCHCTL_LOG"'
  AD="$H/Library/Application Support/dv-sync-agents"
  sums="$(cksum < "$AD/dv-sync-agents")|$(cksum < "$AD/dv-update")|$(cksum < "$P")"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "installer: rerun leaves matching files unchanged" '[ $RC -eq 0 ] && [ "$sums" = "$(cksum < "$AD/dv-sync-agents")|$(cksum < "$AD/dv-update")|$(cksum < "$P")" ]'
  cp "$P" "$T/plist-good"; plist_sum="$(cksum < "$P")"; script_sum="$(cksum < "$AD/dv-sync-agents")"; echo foreign >> "$P"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "install refuses a marked plist whose content changed" '[ $RC -ne 0 ] && tail -n1 "$P" | grep -q foreign && [ "$script_sum" = "$(cksum < "$AD/dv-sync-agents")" ]'
  cp "$T/plist-good" "$P"; echo foreign >> "$AD/dv-update"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "install refuses a marked script whose content changed" '[ $RC -ne 0 ] && tail -n1 "$AD/dv-update" | grep -q foreign && [ "$plist_sum" = "$(cksum < "$P")" ]'
  # Ownership: unowned files, a foreign link and a symlinked application folder are refused before writes.
  mkhome j 1.0.0; AD="$H/Library/Application Support/dv-sync-agents"; mkdir -p "$AD"; cp "$REPO/bin/dv-update" "$AD/dv-update"; chmod +x "$AD/dv-update"; rm -f "$LOADED"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "install refuses an unowned matching script and writes nothing" '[ $RC -ne 0 ] && cmp -s "$REPO/bin/dv-update" "$AD/dv-update" && [ ! -e "$AD/dv-sync-agents" ] && [ ! -e "$AD/.dv-sync-installer" ] && [ ! -e "$H/Library/LaunchAgents" ] && [ ! -e "$H/.local/bin/dv-update" ] && [ ! -e "$LOADED" ]'
  mkhome k 1.0.0; AD="$H/Library/Application Support/dv-sync-agents"; P="$H/Library/LaunchAgents/com.dvillavicencio.dv-sync-agents.plist"; mkdir -p "$H/Library/LaunchAgents"; echo foreign > "$P"; rm -f "$LOADED"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "install refuses an unowned plist and writes nothing" '[ $RC -ne 0 ] && [ "$(cat "$P")" = foreign ] && [ ! -e "$AD" ] && [ ! -e "$H/.local/bin/dv-update" ] && [ ! -e "$LOADED" ]'
  mkhome h 1.0.0; AD="$H/Library/Application Support/dv-sync-agents"; mkdir -p "$H/.local/bin"; ln -s /somewhere/else "$H/.local/bin/dv-update"; rm -f "$LOADED"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "install refuses a link pointing elsewhere, writes nothing" '[ $RC -ne 0 ] && [ "$(readlink "$H/.local/bin/dv-update")" = /somewhere/else ] && [ ! -e "$AD" ] && [ ! -e "$H/Library/LaunchAgents" ] && [ ! -e "$LOADED" ]'
  mkhome i 1.0.0; AD="$H/Library/Application Support/dv-sync-agents"; mkdir -p "$H/Library/Application Support" "$T/appdir-target"; ln -s "$T/appdir-target" "$AD"
  OUT="$(DV_SYNC_LAUNCHCTL="$STUB/launchctl" "$INSTALLER" --home "$H" --brew-prefix /brew 2>&1)"; RC=$?
  ok "install refuses a symlinked application folder" '[ $RC -ne 0 ] && [ -z "$(ls -A "$T/appdir-target")" ] && [ ! -e "$H/Library/LaunchAgents" ]'
fi

echo "dv-sync-agents-checks: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
