#!/usr/bin/env bash
# Keep hal's tailnet-only OpenCode phone route on the live background-service port.
set -uo pipefail

BREW_PREFIX=${BREW_PREFIX:-$(brew --prefix 2>/dev/null)}
if [ ! -x "$BREW_PREFIX/bin/opencode" ] || [ ! -x "$BREW_PREFIX/bin/gtimeout" ] ||
   [ ! -x "$BREW_PREFIX/bin/jq" ]; then
  echo 'Error: set BREW_PREFIX to a Homebrew prefix with opencode, coreutils and jq' >&2
  exit 1
fi
OPENCODE="$BREW_PREFIX/bin/opencode"
TAILSCALE=/Applications/Tailscale.app/Contents/MacOS/Tailscale
LOG="$HOME/Library/Logs/opencode-route.log"
mkdir -p "${LOG%/*}" || exit 1

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >>"$LOG"; }
fail() {
  local reason=$1
  if [ "${action:-}" = updated ] && ! bounded 15 "$TAILSCALE" serve --bg --https=8445 off >/dev/null; then
    reason="${reason}_and_rollback_failed"
  fi
  log "result=failed reason=$reason port=${port:-unknown} previous=${previous:-unknown}"
  exit 1
}
bounded() { "$BREW_PREFIX/bin/gtimeout" --kill-after=1 "$@" </dev/null 2>/dev/null; }
probe() {
  local code
  code=$(curl -q --noproxy '*' -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 15 "$1/api/session") &&
    [ "$code" = 401 ]
}

port=
deadline=$((SECONDS + 300))
while [ "$SECONDS" -lt "$deadline" ]; do
  left=$((deadline - SECONDS))
  [ "$left" -le 10 ] || left=10
  if status=$(bounded "$left" "$OPENCODE" service status); then
    port=$(printf '%s\n' "$status" | sed -nE 's#^[[:space:]]*https?://([^/@[:space:]]+@)?127\.0\.0\.1:([0-9]{1,5})/?[[:space:]]*$#\2#p')
  else port=; fi
  case "$port" in ''|*[!0-9]*) port= ;; *) [ "$port" -ge 1 ] && [ "$port" -le 65535 ] && break; port= ;; esac
  left=$((deadline - SECONDS))
  [ "$left" -gt 0 ] || break
  [ "$left" -le 5 ] || left=5
  sleep "$left"
done
[ -n "$port" ] || fail service_unavailable
expected="http://127.0.0.1:$port"

probe "$expected" || fail local_auth
host_json=$(bounded 15 "$TAILSCALE" status --json) || fail tailscale_status
HOST=$(printf '%s\n' "$host_json" | "$BREW_PREFIX/bin/jq" -r '.Self.DNSName | strings | rtrimstr(".") | select(test("^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$"))' 2>/dev/null) || fail tailscale_parse
[ -n "$HOST" ] || fail tailscale_name

serve_json=$(bounded 15 "$TAILSCALE" serve status --json) || fail serve_status
printf '%s\n' "$serve_json" | "$BREW_PREFIX/bin/jq" -e --arg host "$HOST:8445" \
  '(.AllowFunnel[$host] // false) == false' >/dev/null 2>&1 || fail funnel_enabled_or_invalid
current=$(printf '%s\n' "$serve_json" | "$BREW_PREFIX/bin/jq" -r --arg host "$HOST:8445" '.Web[$host].Handlers["/"].Proxy // empty' 2>/dev/null) || fail serve_parse
previous=$(printf '%s\n' "$current" | sed -n 's|^http://127\.0\.0\.1:\([0-9][0-9]*\)$|\1|p')
[ -n "$previous" ] || previous=missing
action=unchanged
if [ "$current" != "$expected" ]; then
  action=updated
  bounded 20 "$TAILSCALE" serve --bg --https=8445 "$expected" >/dev/null || fail serve_set
fi

serve_json=$(bounded 15 "$TAILSCALE" serve status --json) || fail verify_status
current=$(printf '%s\n' "$serve_json" | "$BREW_PREFIX/bin/jq" -r --arg host "$HOST:8445" '.Web[$host].Handlers["/"].Proxy // empty' 2>/dev/null) || fail verify_parse
[ "$current" = "$expected" ] || fail verify_route
probe "https://$HOST:8445" || fail verify_http
log "result=ok action=$action port=$port previous=$previous http=401"
