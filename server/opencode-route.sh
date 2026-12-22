#!/bin/bash
# Reconcile hal's existing tailnet-only OpenCode phone route from system cron.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

prefix=${BREW_PREFIX:?set BREW_PREFIX in the cron command}
tailscale=/Applications/Tailscale.app/Contents/MacOS/Tailscale

fail() {
  printf 'OpenCode phone route: %s\n' "$1" >&2
  exit 1
}

bounded() {
  "$prefix/bin/gtimeout" --kill-after=1 8 "$@" </dev/null 2>/dev/null
}

status=$(bounded "$prefix/bin/opencode" service status) || fail 'service status unavailable'
port=$(printf '%s\n' "$status" |
  sed -nE 's#^[[:space:]]*http://([^/@[:space:]]+@)?127\.0\.0\.1:([0-9]{1,5})/?[[:space:]]*$#\2#p')
[[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) ||
  fail 'no unique loopback service port'
target="http://127.0.0.1:$port"
code=$(curl -q --noproxy '*' --max-time 5 -s -o /dev/null -w '%{http_code}' "$target/api/session") &&
  [[ "$code" == 401 ]] || fail 'loopback service did not return HTTP 401'

node=$(bounded "$tailscale" status --json) || fail 'Tailscale status unavailable'
host=$(printf '%s\n' "$node" | "$prefix/bin/jq" -er '
  .Self.DNSName | strings | rtrimstr(".") | select(test("^[A-Za-z0-9.-]+$"))
' 2>/dev/null) || fail 'Tailscale DNS name unavailable'

config=$(bounded "$tailscale" serve status --json) || fail 'Serve status unavailable'
current=$(printf '%s\n' "$config" | "$prefix/bin/jq" -er --arg host "$host:8445" '
  select(.TCP["8445"].HTTPS == true and (.AllowFunnel[$host] // false) == false)
  | .Web[$host].Handlers["/"]
  | select(keys == ["Proxy"])
  | .Proxy | select(test("^http://127\\.0\\.0\\.1:[0-9]+$"))
' 2>/dev/null) || fail 'expected an existing private HTTPS loopback proxy on 8445'
[[ "$current" != "$target" ]] || exit 0

# Make one Serve update after validation. Never disable the existing route.
bounded "$tailscale" serve --bg --https=8445 "$target" >/dev/null ||
  fail 'Serve update did not report success'
printf 'OpenCode phone route: updated to loopback port %s\n' "$port"
