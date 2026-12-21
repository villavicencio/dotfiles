#!/usr/bin/env bash
# Keep hal's tailnet-only OpenCode phone route on the live background-service port.
set -u

: "${BREW_PREFIX:?set BREW_PREFIX}"
OPENCODE="$BREW_PREFIX/bin/opencode"
TAILSCALE=/Applications/Tailscale.app/Contents/MacOS/Tailscale
HOST=hal.tail31dc0a.ts.net
LOG="$HOME/Library/Logs/opencode-route.log"
mkdir -p "${LOG%/*}" || exit 1

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >>"$LOG"; }
fail() { log "result=failed reason=$1 port=${port:-unknown} previous=${previous:-unknown}"; exit 1; }

port=
for _ in $(seq 1 60); do
  status=$("$OPENCODE" service status 2>&1)
  port=$(printf '%s\n' "$status" | sed -n 's/.*127\.0\.0\.1:\([0-9][0-9]*\).*/\1/p' | head -1)
  case "$port" in ''|*[!0-9]*) port= ;; *) [ "$port" -ge 1 ] && [ "$port" -le 65535 ] && break; port= ;; esac
  sleep 5
done
[ -n "$port" ] || fail service_unavailable
expected="http://127.0.0.1:$port"

serve_json=$("$TAILSCALE" serve status --json 2>/dev/null) || fail serve_status
current=$(printf '%s\n' "$serve_json" | jq -r --arg host "$HOST:8445" '.Web[$host].Handlers["/"].Proxy // empty' 2>/dev/null) || fail serve_parse
previous=$(printf '%s\n' "$current" | sed -n 's|^http://127\.0\.0\.1:\([0-9][0-9]*\)$|\1|p')
[ -n "$previous" ] || previous=missing
action=unchanged
if [ "$current" != "$expected" ]; then
  action=updated
  "$TAILSCALE" serve --bg --https=8445 "$expected" >/dev/null 2>&1 || fail serve_set
fi

serve_json=$("$TAILSCALE" serve status --json 2>/dev/null) || fail verify_status
current=$(printf '%s\n' "$serve_json" | jq -r --arg host "$HOST:8445" '.Web[$host].Handlers["/"].Proxy // empty' 2>/dev/null) || fail verify_parse
[ "$current" = "$expected" ] || fail verify_route
code=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 15 "https://$HOST:8445/api/session")
[ "$code" = 401 ] || fail verify_http
log "result=ok action=$action port=$port previous=$previous http=$code"
