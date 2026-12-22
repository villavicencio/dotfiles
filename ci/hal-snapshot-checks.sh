#!/usr/bin/env bash
# Exercise server/hal-snapshot.sh on scratch databases under macOS's /bin/bash; no network.
# Cases are eval'd strings, so shellcheck sees their variables as unused.
# shellcheck disable=SC2016,SC2034
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCRIPT="$REPO/server/hal-snapshot.sh"
T="$(mktemp -d)" || { echo 'mktemp -d failed' >&2; exit 1; }
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
H=$T/home; SNAP=$H/snapshots; DB=$H/source.db; CONFIG=$H/.config/hal-backup/databases
OUT=$T/out; MARK=$T/curl-called; pass=0; fail=0; RC=0; DATE=2026-12-19
mkdir -p "$H/.config/hal-backup"
/usr/bin/sqlite3 "$DB" 'CREATE TABLE sample(value TEXT); INSERT INTO sample VALUES ("scratch");' || exit 1
printf 'snapshot_folder=%s\ndatabase=%s\n' "$SNAP" "$DB" > "$CONFIG"
printf '#!/bin/sh\nprintf "called\\n" >> "$CURL_MARK"\n' > "$T/curl"; chmod 755 "$T/curl"
printf '#!/bin/bash\ncase " $* " in *" PRAGMA integrity_check; "*) exit 1 ;; esac\nexec /usr/bin/sqlite3 "$@"\n' > "$T/sqlite3"; chmod 755 "$T/sqlite3"
run() { HOME=$H CURL_MARK=$MARK HAL_SNAPSHOT_CURL=$T/curl HAL_SNAPSHOT_DATE=$DATE /bin/bash "$SCRIPT" > "$OUT" 2>&1; RC=$?; }
check() {
  if eval "$2"; then pass=$((pass + 1)); echo "ok - $1"
  else fail=$((fail + 1)); echo "FAIL - $1 (exit $RC)"; sed "s|$T|<tmp>|g" "$OUT"; fi
}
names() { /bin/ls -1 "$SNAP" 2>/dev/null; }

run
FINAL=$SNAP/source-$DATE.db
check 'one dated snapshot passes integrity_check' '[ $RC = 0 ] && [ "$(/usr/bin/sqlite3 "$FINAL" "PRAGMA integrity_check;")" = ok ]'
check 'folder is 700 and snapshot is 600' '[ "$(/usr/bin/stat -f %Lp "$SNAP")" = 700 ] && [ "$(/usr/bin/stat -f %Lp "$FINAL")" = 600 ]'
check 'no ping URL sends no request and leaves no temporary file' '[ ! -e "$MARK" ] && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ]'

for day in 20 21 22 23 24 25 26 27; do DATE=2026-12-$day; run; [ $RC = 0 ] || break; done
touch "$SNAP/unrelated.db" "$SNAP/source-not-a-date.db"
check 'eight dates keep the newest seven and only matching names rotate' '[ $RC = 0 ] && [ -e "$SNAP/source-2026-12-27.db" ] && [ ! -e "$SNAP/source-2026-12-20.db" ] && [ "$(find "$SNAP" -name "source-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db" | wc -l | tr -d " ")" = 7 ] && [ -e "$SNAP/unrelated.db" ] && [ -e "$SNAP/source-not-a-date.db" ]'

before=$(names); cp "$SNAP/source-2026-12-27.db" "$T/existing.db"; DATE=2026-12-28
chmod 000 "$DB"; run; chmod 600 "$DB"
check 'unreadable database fails and removes nothing' '[ $RC != 0 ] && [ "$(names)" = "$before" ] && cmp -s "$T/existing.db" "$SNAP/source-2026-12-27.db" && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ]'
mv "$DB" "$DB.missing"; run
check 'missing database fails without creating a database or snapshot' '[ $RC != 0 ] && [ ! -e "$DB" ] && [ "$(names)" = "$before" ]'
mv "$DB.missing" "$DB"

printf 'ping_url=placeholder\n' >> "$CONFIG"
HOME=$H CURL_MARK=$MARK HAL_SNAPSHOT_CURL=$T/curl HAL_SNAPSHOT_SQLITE3=$T/sqlite3 HAL_SNAPSHOT_DATE=$DATE /bin/bash "$SCRIPT" > "$OUT" 2>&1; RC=$?
check 'integrity failure removes only its temporary file and sends no ping' '[ $RC != 0 ] && [ "$(names)" = "$before" ] && [ ! -e "$MARK" ] && [ -z "$(find "$SNAP" -name ".*.tmp.*" -print)" ]'
run
check 'successful run with a ping URL requests it once' '[ $RC = 0 ] && [ "$(wc -l < "$MARK" | tr -d " ")" = 1 ]'

sed "s|@HOME@|$H|g" "$REPO/server/dev.hal.snapshot.plist.in" > "$T/dev.hal.snapshot.plist"
check 'LaunchAgent template renders as a valid plist' 'plutil -lint -s "$T/dev.hal.snapshot.plist"'
echo "hal-snapshot checks: $pass passed, $fail failed"
[ "$fail" = 0 ]
