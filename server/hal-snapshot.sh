#!/bin/bash
# Snapshot each configured SQLite database, verify it, and keep the newest seven copies.
umask 077
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
shopt -s nullglob
CONFIG=${HAL_SNAPSHOT_CONFIG:-$HOME/.config/hal-backup/databases}
TODAY=${HAL_SNAPSHOT_DATE:-$(/bin/date +%F)}
SQLITE3=${HAL_SNAPSHOT_SQLITE3:-/usr/bin/sqlite3}
CURL=${HAL_SNAPSHOT_CURL:-/usr/bin/curl}
tmp=; temps=()
fail() { printf 'hal-snapshot: %s\n' "$*" >&2; exit 1; }
cleanup() {
  [ -z "$tmp" ] || /bin/rm -f -- "$tmp"
  for t in "${temps[@]}"; do [ -z "$t" ] || /bin/rm -f -- "$t" "$t-wal" "$t-shm"; done
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ -r "$CONFIG" ] || fail 'configuration is missing or unreadable'
case $TODAY in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) fail 'invalid snapshot date' ;; esac

snapshot_folder=; folder_seen=; ping_url=; ping_seen=; databases=(); line_number=0
while IFS= read -r line || [ -n "$line" ]; do
  line_number=$((line_number + 1))
  case $line in ''|'#'*) continue ;; *=*) key=${line%%=*}; value=${line#*=} ;; *) fail "invalid configuration on line $line_number" ;; esac
  case $key in
    database) [ -n "$value" ] || fail "empty database on line $line_number"; databases+=("$value") ;;
    snapshot_folder) [ -z "$folder_seen" ] || fail 'duplicate snapshot_folder'; [ -n "$value" ] || fail 'empty snapshot_folder'; snapshot_folder=$value; folder_seen=1 ;;
    ping_url) [ -z "$ping_seen" ] || fail 'duplicate ping_url'; ping_url=$value; ping_seen=1 ;;
    *) fail "unknown configuration key on line $line_number" ;;
  esac
done < "$CONFIG"
count=${#databases[@]}
[ "$count" -gt 0 ] || fail 'no databases configured'
[ -n "$snapshot_folder" ] || fail 'snapshot_folder is not configured'
case $snapshot_folder in /) fail 'snapshot_folder cannot be the root folder' ;; /*) ;; *) fail 'snapshot_folder must be absolute' ;; esac

names=(); folded=(); finals=()
for ((i = 0; i < count; i++)); do
  db=${databases[$i]}
  case $db in /*) ;; *) fail "database entry $((i + 1)) must be absolute" ;; esac
  case $db in *$'\t'*) fail "database entry $((i + 1)) contains a tab" ;; esac
  [ -f "$db" ] && [ -r "$db" ] || fail "database entry $((i + 1)) is missing or unreadable"
  [ -s "$db" ] || fail "database entry $((i + 1)) is empty"
  name=${db##*/}; name=${name%.db}
  case $name in ''|.*|*[!A-Za-z0-9._-]*) fail "database entry $((i + 1)) has an unsupported filename" ;; esac
  names[$i]=$name; finals[$i]=$snapshot_folder/$name-$TODAY.db
  folded[$i]=$(printf '%s' "$name" | /usr/bin/tr '[:upper:]' '[:lower:]') || fail 'cannot normalize snapshot name'
  for ((j = 0; j < i; j++)); do
    [ "${folded[$i]}" != "${folded[$j]}" ] || fail "database entries $((j + 1)) and $((i + 1)) share a snapshot name"
  done
done
canonical() { /usr/bin/python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }
if [ -d "$snapshot_folder" ]; then
  for db in "${databases[@]}"; do
    resolved=$(canonical "$db") || fail 'cannot resolve database path'
    parent=${resolved%/*}; [ -n "$parent" ] || parent=/
    while :; do
      [ ! "$parent" -ef "$snapshot_folder" ] || fail 'a database source is inside the snapshot folder'
      [ "$parent" != / ] || break
      parent=${parent%/*}; [ -n "$parent" ] || parent=/
    done
  done
fi
/bin/mkdir -p "$snapshot_folder" || fail 'cannot create snapshot folder'
/bin/chmod 700 "$snapshot_folder" || fail 'cannot secure snapshot folder'

MANIFEST=$snapshot_folder/.hal-snapshot-manifest
manifest=()
if [ -e "$MANIFEST" ]; then
  [ -f "$MANIFEST" ] && [ -r "$MANIFEST" ] || fail 'snapshot manifest is unreadable'
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in *$'\t'*) source=${line%%$'\t'*}; file=${line#*$'\t'} ;; *) fail 'invalid snapshot manifest' ;; esac
    case $source in /*) ;; *) fail 'invalid snapshot manifest source' ;; esac
    case $file in *[!A-Za-z0-9._-]*|*/*) fail 'invalid snapshot manifest filename' ;; esac
    case $file in *-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db) ;; *) fail 'invalid snapshot manifest filename' ;; esac
    [ ! -e "$snapshot_folder/$file" ] || manifest+=("$source"$'\t'"$file")
  done < "$MANIFEST"
fi
owned() { for entry in "${manifest[@]}"; do [ "$entry" != "$1"$'\t'"$2" ] || return 0; done; return 1; }
write_manifest() {
  tmp=$(/usr/bin/mktemp "$snapshot_folder/.manifest.tmp.XXXXXX") || fail 'cannot create manifest temporary file'
  if [ "${#manifest[@]}" -gt 0 ]; then printf '%s\n' "${manifest[@]}" > "$tmp" || fail 'cannot write manifest'; else : > "$tmp" || fail 'cannot write manifest'; fi
  /bin/chmod 600 "$tmp" || fail 'cannot secure manifest'
  /bin/mv -f "$tmp" "$MANIFEST" || fail 'cannot publish manifest'; tmp=
}
for ((i = 0; i < count; i++)); do
  file=${names[$i]}-$TODAY.db
  [ ! -e "${finals[$i]}" ] || owned "${databases[$i]}" "$file" || fail "database entry $((i + 1)) has an unmanaged dated destination"
done

# Stage and check every new copy before publishing any of them; existing owned copies are reused.
for ((i = 0; i < count; i++)); do
  target=${finals[$i]}
  if [ ! -e "$target" ]; then
    temps[$i]=$(/usr/bin/mktemp "$snapshot_folder/.${names[$i]}-${TODAY}.tmp.XXXXXX") || fail 'cannot create temporary snapshot'
    escaped=${temps[$i]//\\/\\\\}; escaped=${escaped//\"/\\\"}
    "$SQLITE3" -init /dev/null -bail -readonly "${databases[$i]}" ".backup \"$escaped\"" >/dev/null || fail "backup failed for database entry $((i + 1))"
    target=${temps[$i]}
  fi
  [ -s "$target" ] || fail "empty snapshot for database entry $((i + 1))"
  check=$("$SQLITE3" -init /dev/null -bail -cmd '.headers off' -cmd '.mode list' "$target" 'PRAGMA integrity_check;') || fail "integrity check failed for database entry $((i + 1))"
  [ "$check" = ok ] || fail "integrity check failed for database entry $((i + 1))"
  if [ -n "${temps[$i]:-}" ]; then /bin/chmod 600 "${temps[$i]}" || fail 'cannot secure temporary snapshot'; fi
done
for ((i = 0; i < count; i++)); do
  owned "${databases[$i]}" "${names[$i]}-$TODAY.db" || manifest+=("${databases[$i]}"$'\t'"${names[$i]}-$TODAY.db")
done
write_manifest
for ((i = 0; i < count; i++)); do
  [ -n "${temps[$i]:-}" ] || continue
  /bin/mv -n "${temps[$i]}" "${finals[$i]}" || fail 'cannot rename temporary snapshot'
  [ ! -e "${temps[$i]}" ] || fail "snapshot for database entry $((i + 1)) already exists"
  temps[$i]=
done

# Rotation removes only files recorded for this source in the job's private manifest.
for ((i = 0; i < count; i++)); do
  snapshots=()
  candidates=("$snapshot_folder/${names[$i]}"-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db)
  for candidate in "${candidates[@]}"; do owned "${databases[$i]}" "${candidate##*/}" && snapshots+=("$candidate"); done
  total=${#snapshots[@]}
  for ((j = 0; j < total - 7; j++)); do
    file=${snapshots[$j]##*/}; /bin/rm -f -- "${snapshots[$j]}" || fail 'rotation failed'
    updated=()
    for entry in "${manifest[@]}"; do [ "$entry" = "${databases[$i]}"$'\t'"$file" ] || updated+=("$entry"); done
    manifest=("${updated[@]}")
  done
done
write_manifest
if [ -n "$ping_url" ]; then "$CURL" -q -g -fsS --max-time 15 -o /dev/null -- "$ping_url" || fail 'notification request failed'; fi
printf 'hal-snapshot: %d database(s) snapshotted on %s\n' "$count" "$TODAY"
