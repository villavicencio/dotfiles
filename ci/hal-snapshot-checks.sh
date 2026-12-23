#!/usr/bin/env bash
# Exercise server/hal-snapshot.sh on scratch databases under macOS's /bin/bash; no network.
# Cases are eval'd strings, so shellcheck sees their variables as unused.
# shellcheck disable=SC2016,SC2034
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPT="$REPO/server/hal-snapshot.sh"
T="$(mktemp -d)" || { echo 'mktemp -d failed' >&2; exit 1; }
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
H=$T/home; SNAP=$H/snapshots; DB=$H/source.db; DB2=$H/other.db; CONFIG=$H/.config/hal-backup/databases
OUT=$T/out; MARK=$T/curl-called; pass=0; fail=0; RC=0; DATE=2026-12-19; SQLITE=/usr/bin/sqlite3
export HOME=$H HAL_SNAPSHOT_CONFIG=$T/inherited-config HAL_SNAPSHOT_SQLITE3=$T/inherited-sqlite
mkdir -p "$H/.config/hal-backup"
mkdb() { /usr/bin/sqlite3 -init /dev/null "$1" "CREATE TABLE sample(value TEXT); INSERT INTO sample VALUES ('$2');"; }
mkdb "$DB" scratch || exit 1
printf 'snapshot_folder=%s\ndatabase=%s\n' "$SNAP" "$DB" > "$CONFIG"
printf 'snapshot_folder=%s\ndatabase=%s\n' "$T/sentinel-snapshots" "$DB" > "$T/inherited-config"
printf '.headers on\n.mode json\n' > "$H/.sqliterc"
printf '#!/bin/sh\nprintf "called\\n" >> "$CURL_MARK"\n' > "$T/curl"; chmod 755 "$T/curl"
printf '#!/bin/bash\ncase " $* " in *" PRAGMA integrity_check; "*) exit 1 ;; esac\nexec /usr/bin/sqlite3 "$@"\n' > "$T/sqlite3"
printf '#!/bin/bash\ncase " $* " in *other*) exit 1 ;; esac\nexec /usr/bin/sqlite3 "$@"\n' > "$T/fail-other-sqlite3"
chmod 755 "$T/sqlite3" "$T/fail-other-sqlite3"
run() { env -i HOME="$H" PATH=/usr/bin:/bin CURL_MARK=$MARK HAL_SNAPSHOT_CONFIG="$CONFIG" HAL_SNAPSHOT_SQLITE3="$SQLITE" HAL_SNAPSHOT_CURL=$T/curl HAL_SNAPSHOT_DATE=$DATE /bin/bash "$SCRIPT" > "$OUT" 2>&1; RC=$?; }
check() {
  if eval "$2"; then pass=$((pass + 1)); echo "ok - $1"
  else fail=$((fail + 1)); echo "FAIL - $1 (exit $RC)"; sed "s|$T|<tmp>|g" "$OUT"; fi
}
names() { /bin/ls -1 "$SNAP" 2>/dev/null; }
contents() { /usr/bin/sqlite3 -init /dev/null -readonly "$1" 'PRAGMA integrity_check; SELECT value FROM sample;'; }

run
FINAL=$SNAP/source-$DATE.db
check 'one nonempty dated snapshot contains the source data' '[ $RC = 0 ] && [ -s "$FINAL" ] && [ "$(contents "$FINAL")" = "$(printf "ok\\nscratch")" ]'
check 'folder is 700 and snapshot is 600' '[ "$(/usr/bin/stat -f %Lp "$SNAP")" = 700 ] && [ "$(/usr/bin/stat -f %Lp "$FINAL")" = 600 ]'
check 'no ping, startup file, inherited override, or temporary file affects the run' '[ ! -e "$MARK" ] && [ ! -e "$T/sentinel-snapshots" ] && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ]'

for day in 20 21 22 23 24 25 26 27; do DATE=2026-12-$day; run; [ $RC = 0 ] || break; done
expected=$(printf 'source-2026-12-%s.db\n' 21 22 23 24 25 26 27)
actual=$(cd "$SNAP" && printf '%s\n' source-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db | LC_ALL=C sort)
check 'eight dates retain exactly the expected newest seven' '[ $RC = 0 ] && [ "$actual" = "$expected" ]'

before=$(names); cp "$SNAP/source-2026-12-27.db" "$T/existing.db"; DATE=2026-12-28
chmod 000 "$DB"; run; chmod 600 "$DB"
check 'unreadable database fails and removes nothing' '[ $RC != 0 ] && [ "$(names)" = "$before" ] && cmp -s "$T/existing.db" "$SNAP/source-2026-12-27.db" && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ]'
mv "$DB" "$DB.missing"; run
check 'missing database fails without creating a database or snapshot' '[ $RC != 0 ] && [ ! -e "$DB" ] && [ "$(names)" = "$before" ]'
mv "$DB.missing" "$DB"

printf 'ping_url=placeholder\n' >> "$CONFIG"
SQLITE=$T/sqlite3 run
check 'integrity failure removes only its temporary file and sends no ping' '[ $RC != 0 ] && [ "$(names)" = "$before" ] && [ ! -e "$MARK" ] && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ]'
SQLITE=/usr/bin/sqlite3 run
check 'successful retry reuses no partial file and requests one ping' '[ $RC = 0 ] && [ -s "$SNAP/source-2026-12-28.db" ] && [ "$(wc -l < "$MARK" | tr -d " ")" = 1 ]'
run
check 'same-day retry verifies the owned copy and succeeds again' '[ $RC = 0 ] && [ "$(wc -l < "$MARK" | tr -d " ")" = 2 ]'

mkdb "$DB2" other; printf 'database=%s\n' "$DB2" >> "$CONFIG"
mkdb "$SNAP/source-2020-01-01.db" unmanaged; cp "$SNAP/source-2020-01-01.db" "$T/unmanaged.db"; DATE=2026-12-29; run
check 'two sources publish and an unrelated dated file survives rotation' '[ $RC = 0 ] && [ "$(contents "$SNAP/other-2026-12-29.db")" = "$(printf "ok\\nother")" ] && cmp -s "$T/unmanaged.db" "$SNAP/source-2020-01-01.db"'

DATE=2026-12-30; SQLITE=$T/fail-other-sqlite3 run
check 'second-source failure publishes nothing and sends no ping' '[ $RC != 0 ] && [ ! -e "$SNAP/source-2026-12-30.db" ] && [ ! -e "$SNAP/other-2026-12-30.db" ] && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ] && [ "$(wc -l < "$MARK" | tr -d " ")" = 3 ]'
SQLITE=/usr/bin/sqlite3 run
check 'retry after second-source failure publishes both copies' '[ $RC = 0 ] && [ -s "$SNAP/source-2026-12-30.db" ] && [ -s "$SNAP/other-2026-12-30.db" ]'

mkdir -p "$H/copy"; mkdb "$H/copy/Source.db" duplicate; printf 'database=%s\n' "$H/copy/Source.db" >> "$CONFIG"; DATE=2026-12-31; run
check 'case-insensitive duplicate snapshot names fail before publication' '[ $RC != 0 ] && [ ! -e "$SNAP/source-2026-12-31.db" ] && [ ! -e "$SNAP/other-2026-12-31.db" ]'
cp "$CONFIG" "$T/config.saved"; printf 'snapshot_folder=%s\ndatabase=%s\n' "$SNAP" "$SNAP/source-2020-01-01.db" > "$CONFIG"; DATE=2027-01-01; run
check 'dated live source inside the destination is rejected and preserved' '[ $RC != 0 ] && cmp -s "$T/unmanaged.db" "$SNAP/source-2020-01-01.db"'
mv "$T/config.saved" "$CONFIG"

before=$(names); cp "$SNAP/source-2026-12-30.db" "$T/empty-existing.db"; pings=$(wc -l < "$MARK" | tr -d ' ')
printf 'snapshot_folder=%s\ndatabase=%s\nping_url=placeholder\n' "$SNAP" "$DB" > "$CONFIG"; : > "$DB"; DATE=2027-01-02; run
check 'emptied source fails without changing snapshots or sending a ping' '[ $RC != 0 ] && [ "$(names)" = "$before" ] && cmp -s "$T/empty-existing.db" "$SNAP/source-2026-12-30.db" && [ "$(wc -l < "$MARK" | tr -d " ")" = "$pings" ]'

mkdir -p "$T/case/CaseDest"; mkdb "$T/case/CaseDest/inside.db" inside; chmod 750 "$T/case/CaseDest"; cp "$T/case/CaseDest/inside.db" "$T/case-source.db"
printf 'snapshot_folder=%s\ndatabase=%s\n' "$T/case/casedest" "$T/case/CaseDest/inside.db" > "$T/case-config"; CONFIG=$T/case-config; DATE=2027-01-03
if [ -d "$T/case/casedest" ]; then
  run
  check 'case-aliased destination fails before changing source or folder mode' '[ $RC != 0 ] && cmp -s "$T/case-source.db" "$T/case/CaseDest/inside.db" && [ "$(/usr/bin/stat -f %Lp "$T/case/CaseDest")" = 750 ]'
else
  echo 'skip - case-aliased destination check (case-sensitive test volume)'
fi

sed "s|@HOME@|$H|g" "$REPO/server/dev.hal.snapshot.plist.in" > "$T/dev.hal.snapshot.plist"
check 'LaunchAgent template renders as a valid plist' 'plutil -lint -s "$T/dev.hal.snapshot.plist"'
echo "hal-snapshot checks: $pass passed, $fail failed"
[ "$fail" = 0 ]
