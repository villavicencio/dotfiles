#!/usr/bin/env bash
#
# hal-as-hal-key-checks.sh — exercise helpers/add_hal_as_hal_key.sh on temp folders (VIL-700).
# Run by hand after changing the helper; not in CI.
#
#   ci/hal-as-hal-key-checks.sh   prints each case's output; exit 0 when every case behaves
#
# Nothing here reaches hal: the helper gets a fake ssh (HAL_AS_HAL_SSH) that runs the command
# under zsh, as hal's login shell does, in a temp "remote home" (FAKE_OLD_BASH=1 puts /bin first
# on its PATH, so the hal side runs in macOS's bash 3.2), a fake tailscale (HAL_AS_HAL_TAILSCALE) and a throwaway
# key (HAL_AS_HAL_PUBKEY). FAKE_SSHKEYGEN_FAIL=1 puts an ssh-keygen first on the fake remote's
# PATH that runs the real one FAKE_SSHKEYGEN_OK_CALLS times (default 0), then fails;
# FAKE_CMP_FAIL=1 does the same with a cmp that always fails, and FAKE_RM_FAIL=1 with an rm
# that always fails.
# hal-local mode (VIL-1392, the L cases) runs through runl, which always sets HOME to a temp
# "david home", HAL_AS_HAL_SUDO to a fake sudo, HAL_AS_HAL_SCUTIL to a fake scutil (prints
# FAKE_HOST, default hal; FAKE_SCUTIL_FAIL=1 makes it fail) and the account check's stand-in, so
# no case touches the real ~/.ssh or sudo. The fake sudo logs its arguments; `-k` drops its
# cached timestamp ($FAKE_SUDO_TS); `-v` passes on that timestamp, or else logs "prompted" and
# asks (FAKE_SUDO_DENY=1 refuses); and it runs `-H -u hal <command>` with HOME set to the same temp
# "remote home" the fake ssh uses, so the hal side runs in macOS's /bin/bash 3.2. It honours
# FAKE_SSHKEYGEN_FAIL like the fake ssh. It doesn't switch users, so L16 tests the ownership
# guard with HAL_AS_HAL_TEST_OWNER, which stands in for the file's owner on the hal side.
# Cases are eval'd strings, so shellcheck sees their variables as unused.
# shellcheck disable=SC2016,SC2034
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
HELPER="$REPO/helpers/add_hal_as_hal_key.sh"

T="$(mktemp -d)" || { echo "mktemp -d failed" >&2; exit 1; }
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/stub" "$T/badkeygen" "$T/badcmp" "$T/badrm" "$T/remote/.ssh"

printf '%s\n' '#!/bin/sh' \
  '# Fake ssh: take the host, run the command in $FAKE_REMOTE_HOME as if logged in there.' \
  '[ "$1" = hal-orca ] || { echo "fake ssh: unexpected host $1" >&2; exit 255; }' \
  'shift' \
  'if [ -n "${FAKE_SSHKEYGEN_FAIL:-}" ]; then PATH="$FAKE_BADKEYGEN:$PATH"; export PATH; fi' \
  'if [ -n "${FAKE_CMP_FAIL:-}" ]; then PATH="$FAKE_BADCMP:$PATH"; export PATH; fi' \
  'if [ -n "${FAKE_RM_FAIL:-}" ]; then PATH="$FAKE_BADRM:$PATH"; export PATH; fi' \
  'cd "$FAKE_REMOTE_HOME" || exit 255' \
  'if [ -n "${FAKE_OLD_BASH:-}" ]; then PATH="/bin:$PATH"; export PATH; fi' \
  'HOME=$FAKE_REMOTE_HOME exec /bin/zsh -f -c "$*"' > "$T/stub/ssh"
printf '%s\n' '#!/bin/sh' 'echo "100.64.0.7"' > "$T/stub/tailscale"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$T/stub/tailscale-none"
printf '%s\n' '#!/bin/sh' \
  'n=$(cat "$FAKE_KG_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$FAKE_KG_COUNT"' \
  '[ "$n" -le "${FAKE_SSHKEYGEN_OK_CALLS:-0}" ] && exec /usr/bin/ssh-keygen "$@"' \
  'echo "ssh-keygen: simulated failure" >&2; exit 1' > "$T/badkeygen/ssh-keygen"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$T/badcmp/cmp"
printf '%s\n' '#!/bin/sh' 'echo "rm: simulated failure" >&2; exit 1' > "$T/badrm/rm"
printf '%s\n' '#!/bin/sh' \
  '# Fake sudo: log the call; -k drops the timestamp; -v uses it or prompts; -H -u hal runs as hal would.' \
  'echo "$*" >> "$FAKE_SUDO_LOG"' \
  'if [ "$*" = -k ]; then rm -f "$FAKE_SUDO_TS"; exit 0; fi' \
  'if [ "$*" = -v ] && [ -e "$FAKE_SUDO_TS" ]; then exit 0; fi' \
  'if [ "$*" = -v ]; then echo prompted >> "$FAKE_SUDO_LOG"; fi' \
  'if [ -n "${FAKE_SUDO_DENY:-}" ]; then echo "Sorry, try again." >&2; exit 1; fi' \
  'if [ "$*" = -v ]; then : > "$FAKE_SUDO_TS"; exit 0; fi' \
  '[ "$1" = -H ] && [ "$2" = -u ] && [ "$3" = hal ] || { echo "fake sudo: unexpected arguments $*" >&2; exit 1; }' \
  'shift 3' \
  'if [ -n "${FAKE_SSHKEYGEN_FAIL:-}" ]; then PATH="$FAKE_BADKEYGEN:$PATH"; export PATH; fi' \
  'HOME=$FAKE_REMOTE_HOME exec "$@"' > "$T/stub/sudo"
printf '%s\n' '#!/bin/sh' \
  '[ "$*" = "--get LocalHostName" ] || { echo "fake scutil: unexpected arguments $*" >&2; exit 2; }' \
  'if [ -n "${FAKE_SCUTIL_FAIL:-}" ]; then echo "scutil: simulated failure" >&2; exit 1; fi' \
  'echo "${FAKE_HOST-hal}"' > "$T/stub/scutil"
chmod 755 "$T/stub/"* "$T/badkeygen/ssh-keygen" "$T/badcmp/cmp" "$T/badrm/rm"
export FAKE_REMOTE_HOME="$T/remote" FAKE_BADKEYGEN="$T/badkeygen" FAKE_BADCMP="$T/badcmp" FAKE_BADRM="$T/badrm" FAKE_KG_COUNT="$T/kg.count" FAKE_SUDO_LOG="$T/sudo.log" FAKE_SUDO_TS="$T/sudo.ts"
export HAL_AS_HAL_SSH="$T/stub/ssh" HAL_AS_HAL_TAILSCALE="$T/stub/tailscale"

ssh-keygen -q -t ed25519 -N '' -C fake-orca -f "$T/orca" || exit 1
ssh-keygen -q -t ed25519 -N '' -C fake-main -f "$T/main" || exit 1
ssh-keygen -q -t rsa -b 2048 -N '' -C fake-rsa -f "$T/rsa" || exit 1
export HAL_AS_HAL_PUBKEY="$T/main.pub"
AK="$T/remote/.ssh/authorized_keys"
BODY=$(awk '{print $2}' "$T/main.pub")
PIN='from="100.64.0.7",no-agent-forwarding,no-X11-forwarding'
ORCA_LINE="$PIN $(cat "$T/orca.pub")"

reset_ak() { rm -f "$AK" "$AK".bak-*; printf '%s\n' "$ORCA_LINE" > "$AK"; chmod 600 "$AK"; }

pass=0; fail=0; OUT="$T/out"; RC=0
run() { "$@" > "$OUT" 2>&1; RC=$?; }
show() { sed -e "s|$BODY|<KEY BODY>|g" -e "s|$T|<tmp>|g" "$OUT" | sed 's/^/    /'; }
check() {
  local name=$1 cond=$2
  echo "== $name (exit $RC)"; show
  if eval "$cond"; then pass=$((pass+1)); echo "   ok"; else fail=$((fail+1)); echo "   FAIL: $cond"; fi
}
lines() { wc -l < "$AK" | tr -d ' '; }
hal_side() { "$T/stub/ssh" hal-orca bash -s -- "$@" < <(sed -n '/^_hal_side() {/,/^}/p' "$HELPER"; echo '_hal_side "$@"'); }
nobody_in_out() { ! grep -qF "$BODY" "$OUT"; }

# 1. clean add
reset_ak; run bash "$HELPER"
check "1 clean add" '[ $RC = 0 ] && [ "$(lines)" = 2 ] && tail -n 1 "$AK" | grep -q "^$PIN ssh-ed25519 $BODY mac-main-key hal-as-hal " && head -n 1 "$AK" | grep -qF "$ORCA_LINE" && ls "$AK".bak-* >/dev/null 2>&1 && nobody_in_out'

# 2. second run: present and correctly pinned
reset_ak; bash "$HELPER" >/dev/null 2>&1; h=$(shasum "$AK"); run bash "$HELPER"
check "2 second run" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "already present with the intended options" "$OUT"'

# 3. present with a different from=
reset_ak; printf '%s\n' "from=\"100.64.0.99\",no-agent-forwarding,no-X11-forwarding ssh-ed25519 $BODY old" >> "$AK"
h=$(shasum "$AK"); run bash "$HELPER"
check "3 present, other from=" '[ $RC = 3 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "options on hal: from=\"100.64.0.99\"" "$OUT" && grep -qF "intended:       $PIN" "$OUT" && nobody_in_out'

# 4. present with no options
reset_ak; printf '%s\n' "ssh-ed25519 $BODY old" >> "$AK"
h=$(shasum "$AK"); run bash "$HELPER"
check "4 present, no options" '[ $RC = 3 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "options on hal: (none)" "$OUT" && nobody_in_out'

# 5. authorized_keys without a trailing newline
rm -f "$AK" "$AK".bak-*; printf '%s' "$ORCA_LINE" > "$AK"; chmod 600 "$AK"; run bash "$HELPER"
check "5 no trailing newline" '[ $RC = 0 ] && [ "$(lines)" = 2 ] && [ "$(head -n 1 "$AK")" = "$ORCA_LINE" ] && tail -n 1 "$AK" | grep -q "^$PIN ssh-ed25519 $BODY mac-main-key hal-as-hal " && [ "$(ssh-keygen -lf "$AK" | wc -l | tr -d " ")" = 2 ] && nobody_in_out'

# 6. non-ed25519 input
reset_ak; h=$(shasum "$AK"); HAL_AS_HAL_PUBKEY="$T/rsa.pub" run bash "$HELPER"
check "6 non-ed25519 key" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "not an ed25519 public key" "$OUT"'

# 7. bad pin address reaching the hal side. The Mac side refuses it first; this calls the hal
# side directly. The value must be shell-safe: values reach hal as ssh arguments, which is why
# the Mac side checks them before sending.
reset_ak; h=$(shasum "$AK"); run hal_side '10.0.0' ssh-ed25519 "$BODY"
check "7 bad pin address (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "unexpected pin address" "$OUT"'
run hal_side 100.64.0.7 ssh-rsa "$BODY"
check "7b non-ed25519 type (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "not an ed25519 public key" "$OUT"'
run hal_side 100.64.0.7 ssh-ed25519 'AAAA@@@@'
check "7c bad key data (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "unexpected key data" "$OUT"'

# 8. no tailscale address
reset_ak; h=$(shasum "$AK"); HAL_AS_HAL_TAILSCALE="$T/stub/tailscale-none" run bash "$HELPER"
check "8 no tailscale address" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "nothing sent" "$OUT"'

# 9. ssh-keygen failing on hal, before anything is written
reset_ak; rm -f "$FAKE_KG_COUNT"; h=$(shasum "$AK"); FAKE_SSHKEYGEN_FAIL=1 run bash "$HELPER"
check "9 ssh-keygen fails on the new key" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "ssh-keygen can.t read the new key" "$OUT"'
reset_ak; rm -f "$FAKE_KG_COUNT"; h=$(shasum "$AK"); FAKE_SSHKEYGEN_FAIL=1 FAKE_SSHKEYGEN_OK_CALLS=1 run bash "$HELPER"
check "9a ssh-keygen fails reading authorized_keys" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "ssh-keygen can.t read .*authorized_keys; nothing changed" "$OUT"'

# 9b. ssh-keygen failing when it re-reads the file after the append: exit 4, backup named
reset_ak; rm -f "$FAKE_KG_COUNT"; h=$(shasum < "$AK"); FAKE_SSHKEYGEN_FAIL=1 FAKE_SSHKEYGEN_OK_CALLS=2 run bash "$HELPER"
check "9b ssh-keygen fails after the append" '[ $RC = 4 ] && grep -q "Restore with: cp -p" "$OUT" && [ "$(shasum < "$AK".bak-*)" = "$h" ] && nobody_in_out'

# 10. dry run sends nothing
reset_ak; h=$(shasum "$AK"); DOTFILES_DRY_RUN=1 run bash "$HELPER"
check "10 dry run" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "^\[dry-run\]" "$OUT"'

# 11. the key twice, both lines correct: already present, nothing appended
reset_ak; printf '%s\n' "$PIN ssh-ed25519 $BODY a" "$PIN ssh-ed25519 $BODY b" >> "$AK"
h=$(shasum "$AK"); run bash "$HELPER"
check "11 two identical correct lines" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "already present with the intended options" "$OUT"'

# 12. correct line with tabs between options, type and body: found, nothing appended
reset_ak; printf '%s\t%s\t%s\t%s\n' "$PIN" ssh-ed25519 "$BODY" tabbed >> "$AK"
h=$(shasum "$AK"); run bash "$HELPER"
check "12 tab-separated existing line" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ]'

# 13. a .pub file without a trailing newline
reset_ak; printf '%s' "$(cat "$T/main.pub")" > "$T/main-nonl.pub"; HAL_AS_HAL_PUBKEY="$T/main-nonl.pub" run bash "$HELPER"
check "13 .pub without trailing newline" '[ $RC = 0 ] && [ "$(lines)" = 2 ]'

# 14. clean add with macOS's /bin/bash 3.2 on the hal side
reset_ak; FAKE_OLD_BASH=1 run bash "$HELPER"
check "14 hal side in /bin/bash 3.2" '[ $RC = 0 ] && [ "$(lines)" = 2 ] && tail -n 1 "$AK" | grep -q "^$PIN ssh-ed25519 $BODY mac-main-key hal-as-hal "'

# 15. backup names already taken: the test fixes the helper's backup timestamp, pre-creates
# that name and its ".1", and expects both kept as they were and a new ".2" made.
reset_ak; horig=$(shasum < "$AK"); TS=20000101-000000
for x in "" .1; do echo "older backup$x" > "$AK.bak-$TS$x"; done
hold=$(cat "$AK.bak-$TS" "$AK.bak-$TS.1" | shasum)
HAL_AS_HAL_TEST_BACKUP_TIME=$TS run bash "$HELPER"
check "15 backup name already taken" '[ $RC = 0 ] && [ "$(cat "$AK.bak-$TS" "$AK.bak-$TS.1" | shasum)" = "$hold" ] && grep -qx "backup: $AK.bak-$TS.2" "$OUT" && [ "$(shasum < "$AK.bak-$TS.2")" = "$horig" ] && [ "$(lines)" = 2 ]'

# 16. no backup can be made (the .ssh folder is read-only): refused, authorized_keys untouched
reset_ak; h=$(shasum "$AK"); chmod 500 "$T/remote/.ssh"
run bash "$HELPER"; chmod 700 "$T/remote/.ssh"
check "16 no backup possible" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "can.t create a new backup" "$OUT"'

# 17. the backup doesn't match (cmp fails): it is removed, authorized_keys untouched
reset_ak; h=$(shasum "$AK"); FAKE_CMP_FAIL=1 run bash "$HELPER"
check "17 backup doesn't match" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "couldn.t make a backup that matches" "$OUT" && ! ls "$AK".bak-* >/dev/null 2>&1'

# 18. the backup doesn't match and removing it fails too: refused, authorized_keys untouched,
# and the leftover file is named as one to remove by hand (MergeWren finding 564cb09#1 on PR 270)
reset_ak; h=$(shasum "$AK"); FAKE_CMP_FAIL=1 FAKE_RM_FAIL=1 run bash "$HELPER"
left=$(find "$T/remote/.ssh" -name "authorized_keys.bak-*" | head -n 1)
check "18 leftover backup named" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && [ -n "$left" ] && grep -qF "remove the incomplete copy $left" "$OUT" && grep -q "remove it by hand" "$OUT" && ! grep -q "nothing changed" "$OUT"'

# hal-local mode (VIL-1392). runl always runs the helper with the temp david home, the fake
# sudo, and stand-ins for the host and account checks (hal and david unless a case sets them).
DHOME="$T/david"; LKEY="$DHOME/.ssh/hal-as-hal"
LPIN='from="127.0.0.1,::1",no-agent-forwarding,no-X11-forwarding'
MAC_LINE="$PIN ssh-ed25519 $BODY mac-main-key hal-as-hal 2026-01-01"
reset_local() { reset_ak; printf '%s\n' "$MAC_LINE" >> "$AK"; rm -rf "$DHOME"; mkdir -p "$DHOME/.ssh"; chmod 700 "$DHOME/.ssh"; : > "$FAKE_SUDO_LOG"; rm -f "$FAKE_SUDO_TS"; }
runl() { run env HOME="$DHOME" HAL_AS_HAL_SUDO="$T/stub/sudo" HAL_AS_HAL_SCUTIL="$T/stub/scutil" HAL_AS_HAL_TEST_USER="${HAL_AS_HAL_TEST_USER-david}" bash "$HELPER" hal-local; }
lbody() { awk '{print $2}' "$LKEY.pub" 2>/dev/null; }
mkkey() { ssh-keygen -q -t ed25519 -N "${1:-}" -C fake-local -f "$LKEY"; }
nosudo() { [ ! -s "$FAKE_SUDO_LOG" ]; }
nokey() { ! [ -e "$LKEY" ] && ! [ -e "$LKEY.pub" ]; }
block() { grep -qx "Host hal-as-hal" "$OUT" && grep -qx "    HostName 127.0.0.1" "$OUT" && grep -qx "    User hal" "$OUT" && grep -qx "    IdentityFile ~/.ssh/hal-as-hal" "$OUT" && grep -qx "    IdentitiesOnly yes" "$OUT"; }

# L1. clean add: key made (600, no passphrase), line appended after the orca and Mac lines with
# the localhost pin, sudo asked first, block printed
reset_local; runl; LB=$(lbody)
check "L1 hal-local clean add" '[ $RC = 0 ] && [ -n "$LB" ] && [ "$(lines)" = 3 ] && [ "$(head -n 1 "$AK")" = "$ORCA_LINE" ] && [ "$(sed -n 2p "$AK")" = "$MAC_LINE" ] && [ "$(tail -n 1 "$AK" | cut -d" " -f1-5)" = "$LPIN ssh-ed25519 $LB hal-local-key hal-as-hal" ] && [ "$(/usr/bin/stat -f %Lp "$LKEY")" = 600 ] && ssh-keygen -y -P "" -f "$LKEY" >/dev/null 2>&1 && [ "$(sed -n 1p "$FAKE_SUDO_LOG")" = -k ] && [ "$(sed -n 2p "$FAKE_SUDO_LOG")" = -v ] && grep -qxF -- "-H -u hal /bin/bash -s -- 127.0.0.1,::1 ssh-ed25519 $LB local" "$FAKE_SUDO_LOG" && ls "$AK".bak-* >/dev/null 2>&1 && block && ! grep -qF "$LB" "$OUT"'

# L2. second run: key reused, nothing appended, block printed again
h=$(shasum "$AK"); hk=$(cat "$LKEY" "$LKEY.pub" | shasum); : > "$FAKE_SUDO_LOG"; runl
check "L2 hal-local second run" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ] && [ "$(cat "$LKEY" "$LKEY.pub" | shasum)" = "$hk" ] && grep -q "already present with the intended options" "$OUT" && block'

# L3. the key is there with the tailnet pin: exit 3, nothing changed, no block
reset_local; mkkey; LB=$(lbody); printf '%s\n' "$PIN ssh-ed25519 $LB old" >> "$AK"
h=$(shasum "$AK"); runl
check "L3 hal-local key present, tailnet pin" '[ $RC = 3 ] && [ "$(shasum "$AK")" = "$h" ] && grep -qF "options on hal: $PIN" "$OUT" && grep -qF "intended:       $LPIN" "$OUT" && ! grep -qx "Host hal-as-hal" "$OUT"'

# L4. the key is there pinned to 127.0.0.1 only: the pin must be exactly 127.0.0.1,::1
reset_local; mkkey; LB=$(lbody); printf '%s\n' "from=\"127.0.0.1\",no-agent-forwarding,no-X11-forwarding ssh-ed25519 $LB old" >> "$AK"
h=$(shasum "$AK"); runl
check "L4 hal-local key present, pin without ::1" '[ $RC = 3 ] && [ "$(shasum "$AK")" = "$h" ] && grep -qF "options on hal: from=\"127.0.0.1\",no-agent" "$OUT"'

# L5. dry run: checks only, no sudo, no key, block printed
reset_local; h=$(shasum "$AK"); DOTFILES_DRY_RUN=1 runl
check "L5 hal-local dry run" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ] && nokey && nosudo && grep -q "^\[dry-run\] would create .*hal-as-hal (ed25519, no passphrase)" "$OUT" && grep -qF "options from=\"127.0.0.1,::1\",no-agent-forwarding,no-X11-forwarding" "$OUT" && block'
reset_local; mkkey; hk=$(cat "$LKEY" "$LKEY.pub" | shasum); h=$(shasum "$AK"); DOTFILES_DRY_RUN=1 runl
check "L5b hal-local dry run, key there" '[ $RC = 0 ] && [ "$(shasum "$AK")" = "$h" ] && [ "$(cat "$LKEY" "$LKEY.pub" | shasum)" = "$hk" ] && nosudo && grep -q "^\[dry-run\] would use the existing" "$OUT"'

# L6. not hal, or not david: refused before anything, dry run included
reset_local; h=$(shasum "$AK"); FAKE_HOST=elsewhere runl
check "L6 hal-local off hal: refused" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nokey && nosudo && grep -q "runs only on hal as david" "$OUT"'
HAL_AS_HAL_TEST_USER=hal runl
check "L6b hal-local as another account: refused" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nokey && nosudo && grep -q "runs only on hal as david" "$OUT"'
FAKE_HOST=elsewhere DOTFILES_DRY_RUN=1 runl
check "L6c hal-local dry run off hal: refused" '[ $RC = 1 ] && nokey && nosudo && ! grep -q "dry-run" "$OUT"'
FAKE_SCUTIL_FAIL=1 runl
check "L6d hal-local host check fails: said so, refused" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nokey && nosudo && grep -q "the host check failed (.*scutil --get LocalHostName exited 1)" "$OUT" && grep -q "simulated failure" "$OUT" && ! grep -q "runs only on hal" "$OUT"'

# L7. sudo refuses: no key created, nothing changed
reset_local; h=$(shasum "$AK"); FAKE_SUDO_DENY=1 runl
check "L7 hal-local sudo refused" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nokey && grep -q "sudo didn.t authenticate; nothing changed" "$OUT"'

# L8. only one half of the key: refused, the half left as it was
reset_local; mkkey; rm -f "$LKEY.pub"; h=$(shasum "$AK"); hk=$(shasum < "$LKEY"); runl
check "L8 hal-local private half only" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && [ "$(shasum < "$LKEY")" = "$hk" ] && ! [ -e "$LKEY.pub" ] && nosudo && grep -q "only one of" "$OUT"'
reset_local; mkkey; rm -f "$LKEY"; runl
check "L8b hal-local public half only" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && ! [ -e "$LKEY" ] && nosudo && grep -q "only one of" "$OUT"'

# L9. halves that don't match (an old .pub left next to a new key): refused
reset_local; mkkey; cp "$T/main.pub" "$LKEY.pub"; h=$(shasum "$AK"); runl
check "L9 hal-local halves don't match" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nosudo && grep -q "doesn.t match" "$OUT"'

# L10. a key with a passphrase: refused (sessions couldn't use it)
reset_local; mkkey not-empty; h=$(shasum "$AK"); runl
check "L10 hal-local key with a passphrase" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nosudo && grep -q "with no passphrase" "$OUT"'

# L11. an RSA key at that path: refused
reset_local; cp "$T/rsa" "$LKEY"; cp "$T/rsa.pub" "$LKEY.pub"; h=$(shasum "$AK"); runl
check "L11 hal-local non-ed25519 key" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && nosudo && grep -q "not an ed25519 public key" "$OUT"'

# L12. the hal side's pin checks are exact per mode, called directly
reset_ak; h=$(shasum "$AK")
run hal_side '127.0.0.1' ssh-ed25519 "$BODY" local
check "L12 local pin without ::1 (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "unexpected pin address" "$OUT"'
run hal_side 100.64.0.7 ssh-ed25519 "$BODY" local
check "L12b tailnet pin in local mode (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "unexpected pin address" "$OUT"'
run hal_side '127.0.0.1,::1' ssh-ed25519 "$BODY"
check "L12c localhost pin in Mac mode (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "unexpected pin address" "$OUT"'
run hal_side '127.0.0.1,::1' ssh-ed25519 "$BODY" other
check "L12d unknown mode (hal side)" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "unknown mode" "$OUT"'

# L13. ssh-keygen fails re-reading the file after the append, through sudo: exit 4, backup named
# The restore hint goes through sudo as hal, with both paths quoted.
reset_local; rm -f "$FAKE_KG_COUNT"; h=$(shasum < "$AK"); FAKE_SSHKEYGEN_FAIL=1 FAKE_SSHKEYGEN_OK_CALLS=2 runl
L13HINT="Restore with: sudo -u hal cp -p '$(ls "$AK".bak-* 2>/dev/null | head -n 1)' '$AK'"
check "L13 hal-local check after the append fails" '[ $RC = 4 ] && grep -qF "$L13HINT" "$OUT" && [ "$(shasum < "$AK".bak-*)" = "$h" ] && ! grep -qx "Host hal-as-hal" "$OUT"'

# L14. david has no ~/.ssh yet: made with mode 700, then the clean add
reset_local; rm -rf "$DHOME/.ssh"; runl
check "L14 hal-local makes ~/.ssh" '[ $RC = 0 ] && [ "$(/usr/bin/stat -f %Lp "$DHOME/.ssh")" = 700 ] && [ "$(lines)" = 3 ] && [ -f "$LKEY" ]'

# L15. any other argument: usage, Mac mode doesn't run
reset_ak; : > "$FAKE_SUDO_LOG"; h=$(shasum "$AK"); run env HOME="$DHOME" HAL_AS_HAL_SUDO="$T/stub/sudo" bash "$HELPER" hal-locl
check "L15 unknown argument" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "^usage:" "$OUT" && nosudo'
run env HOME="$DHOME" HAL_AS_HAL_SUDO="$T/stub/sudo" bash "$HELPER" hal-local extra
check "L15b extra argument" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "^usage:" "$OUT" && nosudo'

# L16. hal's authorized_keys is owned by another account (the owner stands in through
# HAL_AS_HAL_TEST_OWNER; no link): refused before any backup or write
reset_local; h=$(shasum "$AK"); HAL_AS_HAL_TEST_OWNER=someone-else runl
check "L16 hal-local refuses a file it doesn't own" '[ $RC = 1 ] && [ "$(shasum "$AK")" = "$h" ] && grep -q "authorized_keys is owned by someone-else, not $(id -un); nothing changed" "$OUT" && ! ls "$AK".bak-* >/dev/null 2>&1'

# L17. hal's authorized_keys is a link to another file hal owns, with keys in it: refused before
# any backup or write; the other file is left as it was
reset_local; mv "$AK" "$T/remote/.ssh/other_keys"; ln -s other_keys "$AK"; ho=$(shasum < "$T/remote/.ssh/other_keys"); runl
check "L17 hal-local refuses a symbolic link" '[ $RC = 1 ] && [ -L "$AK" ] && [ "$(shasum < "$T/remote/.ssh/other_keys")" = "$ho" ] && grep -q "authorized_keys is a symbolic link; nothing changed" "$OUT" && ! ls "$AK".bak-* >/dev/null 2>&1'
rm -f "$AK" "$T/remote/.ssh/other_keys"

# L18. a cached sudo timestamp is dropped first: sudo -k, then sudo -v, which has to prompt
reset_local; : > "$FAKE_SUDO_TS"; runl
check "L18 hal-local drops a cached sudo timestamp" '[ $RC = 0 ] && [ "$(sed -n 1p "$FAKE_SUDO_LOG")" = -k ] && [ "$(sed -n 2p "$FAKE_SUDO_LOG")" = -v ] && [ "$(sed -n 3p "$FAKE_SUDO_LOG")" = prompted ] && [ "$(lines)" = 3 ]'

echo "passed $pass, failed $fail"
[ "$fail" = 0 ]
