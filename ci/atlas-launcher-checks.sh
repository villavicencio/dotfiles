#!/usr/bin/env zsh
#
# atlas-launcher-checks.sh — source zsh/functions/atlas.sh and hal_console.sh in a temp HOME and
# assert that `atlas` runs Atlas's console as the login account (david on hal since VIL-1812):
# no sudo, no `hal` account. Run by hand after changing either file; not in CI.
#
#   ci/atlas-launcher-checks.sh        exit 0 when every case passes
#
# Nothing real is touched: HOME is a temp directory, `id` is a function in each child zsh, and
# `orca` is a fake on PATH that answers list, create and switch and records the create command,
# so no Orca tab opens and no tmux session starts.
emulate -L zsh
unset ATLAS_ORCA_ENV
export A_REPO=${0:A:h:h}
T=$(mktemp -d) || { print -u2 "mktemp -d failed"; exit 1; }
trap 'rm -rf "$T"' EXIT
export A_T=$T
mkdir -p "$T/plain" "$T/wrapped/.local/bin" "$T/bin"
print '#!/bin/sh' > "$T/wrapped/.local/bin/atlas"
cat > "$T/bin/orca" <<'EOF'
#!/bin/sh
case "$1 $2" in
  "worktree list") printf '{"result":{"worktrees":[{"id":"wt1","path":"/x/Projects/hermes"}]}}\n' ;;
  "terminal create") shift 2; printf '%s\n' "$@" > "$A_T/create-args"; printf '{"result":{"terminal":{"handle":"h1"}}}\n' ;;
  "terminal switch") printf '{"ok":true}\n' ;;
esac
EOF
chmod +x "$T/bin/orca"
fail=0
ok() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fail=1; fi }

# run <home> <code>: a clean zsh with HOME=<home> that sources both files, then runs <code>.
run() {
  HOME=$1 zsh -f -c 'source "$A_REPO/zsh/functions/hal_console.sh"; source "$A_REPO/zsh/functions/atlas.sh"; eval "$1"' run "$2" 2>&1
}
STUB='_hal_console() { print -rl -- "$@"; }'
want=$'atlas\nAtlas\n/Projects/hermes\nhal-svc\ntmux\n-L\natlas\nnew\n-A\n-s\natlas\nhermes -p default; exec zsh -il'

out=$(run "$T/plain" "$STUB; atlas")
ok "no wrapper: atlas passes the tmux console running hermes -p default" '[[ $out == "$want" ]]'
ok "no wrapper: the console has no sudo and no hal account" '[[ $out != *sudo* && $out != *"-u hal"* ]]'
out=$(ATLAS_ORCA_ENV=other-env run "$T/plain" "$STUB; atlas" | sed -n 4p)
ok "ATLAS_ORCA_ENV picks the Orca environment" '[[ $out == other-env ]]'
out=$(run "$T/wrapped" 'print ${+functions[atlas]}')
ok "Hermes wrapper present: no atlas function" '[[ $out == 0 ]]'
out=$(HOME="$T/plain" zsh -f -c 'source "$A_REPO/zsh/functions/atlas.sh"; HOME="$A_T/wrapped"; source "$A_REPO/zsh/functions/atlas.sh"; print ${+functions[atlas]}' 2>&1)
ok "re-source after the wrapper appears drops the function" '[[ $out == 0 ]]'

# _hal_console itself: in place when a local hal account exists, else through Orca.
out=$(run "$T/plain" 'id() { return 0 }; _hal_console atlas Atlas /x env print -r -- ran-in-place')
ok "_hal_console runs in place where a hal account exists" '[[ $out == ran-in-place ]]'
out=$(run "$T/plain" 'id() { return 1 }; path=(); _hal_console atlas Atlas /x env true; print rc=$?')
ok "_hal_console without a hal account and without orca fails clearly" '[[ $out == *"orca is not installed"*rc=1 ]]'
jqdir=${$(command -v jq):h}
out=$(PATH="$T/bin:$jqdir:/usr/bin:/bin" run "$T/plain" 'id() { return 1 }; atlas; print rc=$?')
args=$(<"$T/create-args")
ok "desk Mac: atlas opens the Orca tab and returns 0" '[[ $out == *rc=0 ]]'
ok "desk Mac: the tab runs the tmux console with no sudo" '[[ $args == *"--command"*"tmux -L atlas new -A -s atlas"*"hermes -p default"* && $args != *sudo* ]]'

exit $fail
