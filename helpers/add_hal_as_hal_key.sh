#!/usr/bin/env bash
#
# add_hal_as_hal_key.sh — add a key to the `hal` account's ~/.ssh/authorized_keys on hal, so
# `ssh hal-as-hal` logs in as `hal` with no password. Two modes, each with its own key and its
# own pin; "Reaching hal as `hal`" in docs/reference/install-and-server.md has the setup steps.
#
#   bash helpers/add_hal_as_hal_key.sh             Mac mode (VIL-700): on the personal Mac
#   bash helpers/add_hal_as_hal_key.sh hal-local   hal-local mode (VIL-1392): on hal, as `david`
#
# Any other argument prints the usage and exits 1, doing nothing. Each mode is run by hand,
# once: ./install doesn't call it. David runs it; an agent session doesn't.
#
# Mac mode puts this Mac's main public key (~/.ssh/id_ed25519.pub) on hal, pinned to this
# Mac's tailnet IPv4 address with the same options as the hal-orca key. It logs in as `hal`
# over `ssh hal-orca`, because until this key is in, that is the only login as `hal` without
# a password. It sends only the key's type and base64 body, and the pin address from
# `tailscale ip -4`. Never the private key. Both ends check that they are an ed25519 key and a
# dotted-quad IPv4 address (digit groups only; the octets' range isn't checked).
#
# hal-local mode gives `david` on hal its own key, ~/.ssh/hal-as-hal (ed25519, no passphrase,
# so sessions can use it with no one there to type one), pinned to from="127.0.0.1,::1": the
# pin limits direct connections with it to ones that come from hal itself. It refuses unless
# it runs on hal (`scutil --get LocalHostName` prints hal; if scutil fails, it says the host
# check failed) as `david` (`id -un`). It creates the key when both halves are
# missing, and reuses them when both are there and the public half matches the private one
# read with no passphrase; it refuses one half alone, a pair that doesn't match, and a key
# that needs a passphrase. After those checks it runs `sudo -k`, so sudo drops any cached
# credential, then `sudo -v`, so sudo asks for David's password (unless a sudo policy needs
# none, NOPASSWD), and creates nothing until sudo accepts it. It appends as `hal` through `sudo -H -u hal`, with the steps below,
# then prints the `Host hal-as-hal` block for david's ~/.ssh/config (it never writes that file).
# On the hal side it also refuses an authorized_keys that is a symbolic link or that the
# account it runs as doesn't own, before any backup or append.
#
# Both modes, on hal as `hal` (the pin check is each mode's own: the dotted quad, or exactly
# 127.0.0.1,::1):
#   - If the key is already on hal (matched as "<type> <body>", any spaces or tabs between):
#     exit 0 when every line with it has exactly the intended options; otherwise print that line's options and the intended ones, change nothing, exit 3.
#     It never rewrites or removes an existing line; that is David's call.
#   - Otherwise: make a new backup of authorized_keys (only on a run that is about to append;
#     it never overwrites an older backup, and a copy that doesn't match is removed, or named
#     as one to remove by hand if removing it fails), make
#     sure the file ends in a newline, append one line
#     (comment `mac-main-key hal-as-hal <date>`, or `hal-local-key hal-as-hal <date>`), then
#     check that the new line is the last
#     line, that ssh-keygen reads one more key than before, and that one of them is the new
#     key. It prints the options it wrote and the fingerprints now on hal.
#
# Exit: 0 added, already correct, or DOTFILES_DRY_RUN=1 (Mac mode: nothing sent; hal-local:
# runs its checks, no sudo, nothing created); 1 refused or a check
# failed before authorized_keys was changed (hal-local: also not on hal as david, or sudo
# refused; a key this run created stays, and a rerun reuses it); 3 key present with other
# options, nothing changed; 4 the write or a check after it failed (restore from the backup
# it names). Any other code: ssh, sudo or the shell on hal failed, and the exit code doesn't
# tell the state of the file; look at it (the setup doc has the command). Running this again
# is safe: it adds the key only when it's missing and refuses a line with other options.
#
# Overrides, for ci/hal-as-hal-key-checks.sh only: HAL_AS_HAL_SSH, HAL_AS_HAL_TAILSCALE,
# HAL_AS_HAL_PUBKEY, and HAL_AS_HAL_TEST_BACKUP_TIME (the backup name's timestamp); for
# hal-local mode, HAL_AS_HAL_SUDO, HAL_AS_HAL_SCUTIL (stands in for scutil),
# HAL_AS_HAL_TEST_OWNER (stands in for authorized_keys' owner on the hal side) and
# HAL_AS_HAL_TEST_USER (stands in for `id -un`).
set -uo pipefail

SSH="${HAL_AS_HAL_SSH:-ssh}"
TAILSCALE="${HAL_AS_HAL_TAILSCALE:-tailscale}"
PUBKEY="${HAL_AS_HAL_PUBKEY:-$HOME/.ssh/id_ed25519.pub}"
OPTS_TAIL="no-agent-forwarding,no-X11-forwarding"

# Runs on hal as `hal`, sent as a function: over ssh in Mac mode, through sudo in hal-local
# mode. Args: pin address, key type, key body, and the mode (mac when left out, or local).
_hal_side() {
  set -u
  local a=$1 t=$2 k=$3 m=${4:-mac} f=$HOME/.ssh/authorized_keys tag
  local want="from=\"$a\",no-agent-forwarding,no-X11-forwarding"
  # Each mode has its own exact pin check and its own comment on the line it adds.
  if [ "$m" = mac ]; then
    [[ $a =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "unexpected pin address; nothing changed" >&2; return 1; }
    tag='mac-main-key hal-as-hal'
  elif [ "$m" = local ]; then
    [ "$a" = '127.0.0.1,::1' ] || { echo "unexpected pin address; nothing changed" >&2; return 1; }
    tag='hal-local-key hal-as-hal'
  else
    echo "unknown mode; nothing changed" >&2; return 1
  fi
  [ "$t" = ssh-ed25519 ] || { echo "not an ed25519 public key; nothing changed" >&2; return 1; }
  [[ $k =~ ^[A-Za-z0-9+/]+=*$ ]] || { echo "unexpected key data; nothing changed" >&2; return 1; }
  # hal-local: refuse a symbolic link, which the append would follow to another file.
  [ "$m" != local ] || [ ! -L "$f" ] || { echo "$f is a symbolic link; nothing changed" >&2; return 1; }
  [ -f "$f" ] || { echo "$f is missing; nothing changed" >&2; return 1; }
  # hal-local: write only a file the account this runs as owns. sudo -H sets HOME to hal's
  # home; without it, sudoers may keep the caller's HOME. HAL_AS_HAL_TEST_OWNER stands in for
  # the file's owner, for ci/hal-as-hal-key-checks.sh only; sudo doesn't pass it to hal.
  if [ "$m" = local ]; then
    local owner
    owner=${HAL_AS_HAL_TEST_OWNER:-$(/usr/bin/stat -f %Su "$f")}
    [ "$owner" = "$(id -un)" ] || { echo "$f is owned by ${owner:-an unknown account}, not $(id -un); nothing changed" >&2; return 1; }
  fi

  # Lines that already carry this key, as their options (the text before "<type> <body>").
  # Runs of spaces and tabs count as one space, and the body must end at a space or the end
  # of the line. Identical lines collapse to one.
  local existing
  existing=$(awk -v tk="$t $k" '{ l = $0; gsub(/[ \t]+/, " ", l); i = index(l " ", tk " "); if (i) { o = substr(l, 1, i - 1); sub(/ $/, "", o); print (o == "" ? "(none)" : o) } }' "$f" | sort -u)
  if [ -n "$existing" ]; then
    if [ "$existing" = "$want" ]; then
      echo "key already present with the intended options ($want); nothing changed"
      return 0
    fi
    echo "key already present, but not with the intended options; nothing changed" >&2
    printf '  options on hal: %s\n' "$existing" >&2
    printf '  intended:       %s\n' "$want" >&2
    echo "  Changing or removing that line is David's decision; this script won't." >&2
    return 3
  fi

  local fp before after bak line restore
  # The hal-orca line is always there, so ssh-keygen finds at least one key in the file.
  fp=$(printf '%s %s\n' "$t" "$k" | ssh-keygen -lf - | awk '{print $2}') && [ -n "$fp" ] ||
    { echo "ssh-keygen can't read the new key; nothing changed" >&2; return 1; }
  before=$(ssh-keygen -lf "$f") || { echo "ssh-keygen can't read $f; nothing changed" >&2; return 1; }
  # A new backup file on every run that is about to append. The name is claimed empty with
  # noclobber (O_EXCL), so an older backup is never overwritten; a taken name moves on to the
  # next suffix. Then the copy is filled and compared. A copy that fails or doesn't match is
  # removed, so no incomplete backup is left; if removing it fails too, the message names it
  # as one to remove by hand, never as a backup to restore. HAL_AS_HAL_TEST_BACKUP_TIME fixes the
  # timestamp for ci/hal-as-hal-key-checks.sh only; ssh and sudo don't pass it to hal.
  local base n=0
  umask 077
  base="$f.bak-${HAL_AS_HAL_TEST_BACKUP_TIME:-$(/bin/date +%Y%m%d-%H%M%S)}"
  bak=$base
  until ( set -o noclobber; : > "$bak" ) 2>/dev/null; do
    n=$((n + 1))
    if [ "$n" -gt 20 ] || ! { [ -e "$bak" ] || [ -L "$bak" ]; }; then
      echo "can't create a new backup next to $f; nothing changed" >&2; return 1
    fi
    bak="$base.$n"
  done
  if ! { cat "$f" > "$bak" && cmp -s "$f" "$bak" && touch -r "$f" "$bak"; }; then
    if rm -f "$bak" && ! { [ -e "$bak" ] || [ -L "$bak" ]; }; then
      echo "couldn't make a backup that matches $f; nothing changed" >&2
    else
      echo "couldn't make a backup that matches $f, and couldn't remove the incomplete copy $bak." >&2
      echo "  $f is unchanged. $bak is not a good backup; remove it by hand." >&2
    fi
    return 1
  fi
  # How to put the backup back. In hal-local mode David reads this as `david`, who can't touch
  # hal's files, so it goes through sudo, with the paths quoted.
  restore="cp -p $bak $f"
  [ "$m" != local ] || restore="sudo -u hal cp -p '$bak' '$f'"
  line="$want $t $k $tag $(/bin/date +%F)"
  # $(tail -c 1) is empty when the file ends in a newline (or is empty).
  if [ -n "$(tail -c 1 "$f")" ]; then printf '\n' >> "$f" || { echo "write failed; restore with: $restore" >&2; return 4; }; fi
  if ! { printf '%s\n' "$line" >> "$f" && /bin/chmod 600 "$f"; }; then
    echo "write failed; restore with: $restore" >&2; return 4
  fi

  local bad=''
  [ "$(tail -n 1 "$f")" = "$line" ] || bad="the new entry isn't the last line"
  if [ -z "$bad" ]; then
    after=$(ssh-keygen -lf "$f") || bad="ssh-keygen can't read the file after the append"
  fi
  if [ -z "$bad" ] && [ "$(printf '%s\n' "$after" | wc -l)" -ne $(( $(printf '%s\n' "$before" | wc -l) + 1 )) ]; then
    bad="ssh-keygen doesn't read exactly one more key than before"
  fi
  if [ -z "$bad" ] && ! printf '%s\n' "$after" | awk -v fp="$fp" -v tag="$tag" '$2 == fp && index($0, tag) { found = 1 } END { exit !found }'; then
    bad="the new key isn't among the keys ssh-keygen reads"
  fi
  if [ -n "$bad" ]; then
    echo "appended, but $bad. Restore with: $restore" >&2
    return 4
  fi
  echo "added; options written: $(tail -n 1 "$f" | awk -v tk="$t $k" '{ print substr($0, 1, index($0, tk) - 2) }')"
  echo "backup: $bak"
  echo "keys now on hal:"
  printf '%s\n' "$after" | cut -d' ' -f2-
}

# hal-local mode (VIL-1392) from here to the dispatch below.
LOCAL_PIN='127.0.0.1,::1'

# The block for david's ~/.ssh/config on hal. Printed only; this script never writes it.
_local_block() {
  printf '%s\n' 'Host hal-as-hal' '    HostName 127.0.0.1' '    User hal' \
    '    IdentityFile ~/.ssh/hal-as-hal' '    IdentitiesOnly yes'
}

# Reads public key file $1 into t and k (the caller's) and checks them; $2 says what is unchanged.
_local_pub() {
  t='' k=''
  if ! [ -r "$1" ] || ! { read -r t k _ || [ -n "$k" ]; } < "$1"; then
    echo "can't read $1; $2" >&2; return 1
  fi
  [ "$t" = ssh-ed25519 ] || { echo "$1 is not an ed25519 public key; $2" >&2; return 1; }
  [[ $k =~ ^[A-Za-z0-9+/]+=*$ ]] || { echo "$1 has unexpected key data; $2" >&2; return 1; }
}

_hal_local() {
  # System tools only, whatever the login shell put first on PATH; sudo passes this PATH on.
  PATH=/usr/bin:/bin:/usr/sbin:/sbin
  export PATH
  local sudo=${HAL_AS_HAL_SUDO:-sudo} scutil=${HAL_AS_HAL_SCUTIL:-scutil}
  local me host dir key pub state derived dt dk t k rc
  me=${HAL_AS_HAL_TEST_USER:-$(id -un)}
  # A failed host check is reported as that, not as a wrong host name; either way it refuses.
  host=$("$scutil" --get LocalHostName) || {
    echo "the host check failed ($scutil --get LocalHostName exited $?); nothing changed" >&2
    return 1
  }
  if [ "$me" != david ] || [ "$host" != hal ]; then
    echo "hal-local runs only on hal as david; this is ${host:-a machine with no LocalHostName} as $me. Nothing changed." >&2
    return 1
  fi
  dir=$HOME/.ssh
  key=$dir/hal-as-hal
  pub=$key.pub

  # Reuse a key only when both halves are there and match; never overwrite or half-replace one.
  if [ -e "$key" ] || [ -L "$key" ] || [ -e "$pub" ] || [ -L "$pub" ]; then
    if ! [ -f "$key" ] || ! [ -f "$pub" ]; then
      echo "only one of $key and $pub is a file; nothing changed" >&2
      echo "  Move the other aside and run again." >&2
      return 1
    fi
    state=reuse
    _local_pub "$pub" 'nothing changed' || return 1
    derived=$(ssh-keygen -y -P '' -f "$key" 2>/dev/null < /dev/null) || {
      echo "can't read the public half of $key with no passphrase (it has one, its permissions are too open, or it isn't a key); nothing changed" >&2
      return 1
    }
    read -r dt dk _ <<< "$derived"
    [ "$dt $dk" = "$t $k" ] || { echo "$pub doesn't match $key; nothing changed" >&2; return 1; }
  else
    state=create
  fi

  if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
    if [ "$state" = create ]; then
      echo "[dry-run] would create $key (ed25519, no passphrase)"
    else
      echo "[dry-run] would use the existing $key"
    fi
    echo "[dry-run] would ask for sudo, then append its public key to hal's ~/.ssh/authorized_keys as hal (sudo -H -u hal), with options from=\"$LOCAL_PIN\",$OPTS_TAIL"
    echo "[dry-run] then you add this block to ~/.ssh/config on hal:"
    _local_block
    return 0
  fi

  echo "sudo first: nothing is created until it accepts your password"
  # -k drops a cached sudo credential, so -v asks for the password even right after another sudo.
  "$sudo" -k || { echo "sudo -k failed; nothing changed" >&2; return 1; }
  "$sudo" -v || { echo "sudo didn't authenticate; nothing changed" >&2; return 1; }
  if [ "$state" = create ]; then
    if ! [ -d "$dir" ]; then
      mkdir -m 700 "$dir" || { echo "can't create $dir; nothing changed" >&2; return 1; }
    fi
    ssh-keygen -q -t ed25519 -N '' -C 'hal-local-key hal-as-hal' -f "$key" < /dev/null || {
      echo "ssh-keygen couldn't create $key; hal's authorized_keys not changed. Move aside any half it left, then run again." >&2
      return 1
    }
    echo "created $key (ed25519, no passphrase)"
  fi
  _local_pub "$pub" "hal's authorized_keys not changed" || return 1

  echo "pinning to $LOCAL_PIN with options from=\"$LOCAL_PIN\",$OPTS_TAIL"
  # The function travels on stdin; the checked values are its arguments. cd / keeps hal's
  # shell from starting in a folder it can't read.
  ( cd / && "$sudo" -H -u hal /bin/bash -s -- "$LOCAL_PIN" "$t" "$k" local ) < <(declare -f _hal_side; echo '_hal_side "$@"')
  rc=$?
  [ "$rc" = 0 ] || return "$rc"
  echo
  echo "Next: add this block to ~/.ssh/config on hal, above any Host * block:"
  _local_block
  echo "Then the remaining steps of \"Setup on hal\" in docs/reference/install-and-server.md."
}

if [ $# -gt 0 ]; then
  if [ $# = 1 ] && [ "$1" = hal-local ]; then
    _hal_local
    exit $?
  fi
  echo "usage: bash helpers/add_hal_as_hal_key.sh [hal-local]  (no argument: Mac mode, on the personal Mac; hal-local: on hal as david). Nothing done." >&2
  exit 1
fi

if [ "${DOTFILES_DRY_RUN:-0}" = "1" ]; then
  echo "[dry-run] would add $PUBKEY to hal's authorized_keys over ssh hal-orca, pinned to this Mac's tailnet IPv4"
  exit 0
fi

a=$("$TAILSCALE" ip -4 2>/dev/null | head -n 1)
[[ $a =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] ||
  { echo "no tailnet IPv4 from 'tailscale ip -4' (CLI missing or not connected); nothing sent" >&2; exit 1; }
t='' k=''
if ! [ -r "$PUBKEY" ] || ! { read -r t k _ || [ -n "$k" ]; } < "$PUBKEY"; then
  echo "can't read $PUBKEY; nothing sent" >&2; exit 1
fi
[ "$t" = ssh-ed25519 ] || { echo "$PUBKEY is not an ed25519 public key; nothing sent" >&2; exit 1; }
[[ $k =~ ^[A-Za-z0-9+/]+=*$ ]] || { echo "$PUBKEY has unexpected key data; nothing sent" >&2; exit 1; }

echo "pinning to $a with options from=\"$a\",$OPTS_TAIL"
# The function travels on stdin; the three checked values are its arguments.
"$SSH" hal-orca bash -s -- "$a" "$t" "$k" < <(declare -f _hal_side; echo '_hal_side "$@"')
