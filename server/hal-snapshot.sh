#!/bin/bash
# Snapshot each configured SQLite database, verify it, and keep the newest seven copies.
set -u
umask 077
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
shopt -s nullglob

CONFIG=${HAL_SNAPSHOT_CONFIG:-$HOME/.config/hal-backup/databases}
TODAY=${HAL_SNAPSHOT_DATE:-$(/bin/date +%F)}
SQLITE3=${HAL_SNAPSHOT_SQLITE3:-/usr/bin/sqlite3}
CURL=${HAL_SNAPSHOT_CURL:-/usr/bin/curl}
tmp=

fail() { printf 'hal-snapshot: %s\n' "$*" >&2; exit 1; }
cleanup() {
  if [ -n "$tmp" ]; then /bin/rm -f -- "$tmp" "$tmp-wal" "$tmp-shm"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

[ -r "$CONFIG" ] || fail 'configuration is missing or unreadable'
case $TODAY in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
  *) fail 'invalid snapshot date' ;;
esac

snapshot_folder=; folder_seen=; ping_url=; ping_seen=; databases=(); line_number=0
while IFS= read -r line || [ -n "$line" ]; do
  line_number=$((line_number + 1))
  case $line in ''|'#'*) continue ;; *=*) key=${line%%=*}; value=${line#*=} ;;
    *) fail "invalid configuration on line $line_number" ;;
  esac
  case $key in
    database) [ -n "$value" ] || fail "empty database on line $line_number"; databases+=("$value") ;;
    snapshot_folder)
      [ -z "$folder_seen" ] || fail 'duplicate snapshot_folder'
      [ -n "$value" ] || fail 'empty snapshot_folder'; snapshot_folder=$value; folder_seen=1 ;;
    ping_url)
      [ -z "$ping_seen" ] || fail 'duplicate ping_url'; ping_url=$value; ping_seen=1 ;;
    *) fail "unknown configuration key on line $line_number" ;;
  esac
done < "$CONFIG"

[ "${#databases[@]}" -gt 0 ] || fail 'no databases configured'
[ -n "$snapshot_folder" ] || fail 'snapshot_folder is not configured'
case $snapshot_folder in /) fail 'snapshot_folder cannot be the root folder' ;; /*) ;; *) fail 'snapshot_folder must be absolute' ;; esac
/bin/mkdir -p "$snapshot_folder" || fail 'cannot create snapshot folder'
/bin/chmod 700 "$snapshot_folder" || fail 'cannot secure snapshot folder'

index=0
for db in "${databases[@]}"; do
  index=$((index + 1))
  case $db in /*) ;; *) fail "database entry $index must be absolute" ;; esac
  [ -f "$db" ] && [ -r "$db" ] || fail "database entry $index is missing or unreadable"
  name=${db##*/}; name=${name%.db}
  case $name in ''|.*|*[!A-Za-z0-9._-]*) fail "database entry $index has an unsupported filename" ;; esac
  final=$snapshot_folder/$name-$TODAY.db
  [ ! -e "$final" ] || fail "snapshot for database entry $index already exists"
  tmp=$(/usr/bin/mktemp "$snapshot_folder/.${name}-${TODAY}.tmp.XXXXXX") || fail 'cannot create temporary snapshot'
  escaped=${tmp//\\/\\\\}; escaped=${escaped//\"/\\\"}
  "$SQLITE3" -bail -readonly "$db" ".backup \"$escaped\"" >/dev/null || fail "backup failed for database entry $index"
  check=$("$SQLITE3" -bail "$tmp" 'PRAGMA integrity_check;') || fail "integrity check failed for database entry $index"
  [ "$check" = ok ] || fail "integrity check failed for database entry $index"
  /bin/chmod 600 "$tmp" || fail 'cannot secure temporary snapshot'
  /bin/mv -n "$tmp" "$final" || fail 'cannot rename temporary snapshot'
  [ ! -e "$tmp" ] || fail "snapshot for database entry $index already exists"
  tmp=
done

# No existing copy is removed until every new copy has passed its integrity check.
for db in "${databases[@]}"; do
  name=${db##*/}; name=${name%.db}
  snapshots=("$snapshot_folder/${name}"-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db)
  total=${#snapshots[@]}
  for ((i = 0; i < total - 7; i++)); do
    /bin/rm -f -- "${snapshots[$i]}" || fail 'rotation failed'
  done
done

if [ -n "$ping_url" ]; then
  "$CURL" -fsS --max-time 15 -o /dev/null "$ping_url" || fail 'notification request failed'
fi
printf 'hal-snapshot: %d database(s) snapshotted on %s\n' "${#databases[@]}" "$TODAY"
