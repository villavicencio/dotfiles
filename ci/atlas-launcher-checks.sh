#!/usr/bin/env zsh
#
# atlas-launcher-checks.sh — source zsh/functions/atlas.sh and hal_console.sh in a temp HOME and
# assert that `atlas` runs Atlas's console as the login account (david on hal since VIL-1812):
# no sudo, no `hal` account. Run by hand after changing either file; not in CI.
#
#   ci/atlas-launcher-checks.sh        exit 0 when every case passes
#
# Nothing real is touched: HOME is a temp directory, and _hal_console, id and orca are stubbed
# inside a child zsh per case, so no Orca tab opens and no tmux session starts.
emulate -L zsh
REPO=${0:A:h:h}
T=$(mktemp -d) || { print -u2 "mktemp -d failed"; exit 1; }
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/plain" "$T/wrapped/.local/bin"
print '#!/bin/sh' > "$T/wrapped/.local/bin/atlas"
fail=0
ok() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fail=1; fi }

# run <home> <code>: a clean zsh with HOME=<home> that sources both files, then runs <code>.
run() {
  HOME=$1 zsh -f -c "source '$REPO/zsh/functions/hal_console.sh'; source '$REPO/zsh/functions/atlas.sh'; $2" 2>&1
}
STUB='_hal_console() { print -rl -- "$@"; }'
want=$'atlas\nAtlas\n/Projects/hermes\nhal-svc\ntmux\n-L\natlas\nnew\n-A\n-s\natlas\natlas; exec zsh -il'

out=$(run "$T/plain" "$STUB; atlas")
ok "no wrapper: atlas passes the tmux console, as the login account" '[[ $out == "$want" ]]'
ok "no wrapper: the console has no sudo and no hal account" '[[ $out != *sudo* && $out != *"-u hal"* ]]'
out=$(ATLAS_ORCA_ENV=other-env run "$T/plain" "$STUB; atlas" | sed -n 4p)
ok "ATLAS_ORCA_ENV picks the Orca environment" '[[ $out == other-env ]]'
out=$(run "$T/wrapped" 'print ${+functions[atlas]}')
ok "Hermes wrapper present: no atlas function" '[[ $out == 0 ]]'
out=$(HOME="$T/plain" zsh -f -c "source '$REPO/zsh/functions/atlas.sh'; HOME='$T/wrapped'; source '$REPO/zsh/functions/atlas.sh'; print \${+functions[atlas]}" 2>&1)
ok "re-source after the wrapper appears drops the function" '[[ $out == 0 ]]'

# _hal_console itself: in place when a local hal account exists, else it needs orca.
out=$(run "$T/plain" 'id() { return 0 }; _hal_console atlas Atlas /x env print -r -- ran-in-place')
ok "_hal_console runs in place where a hal account exists" '[[ $out == ran-in-place ]]'
out=$(run "$T/plain" 'id() { return 1 }; path=(/usr/bin /bin); _hal_console atlas Atlas /x env true; print rc=$?')
ok "_hal_console without a hal account and without orca fails clearly" '[[ $out == *"orca is not installed"*rc=1 ]]'

exit $fail
