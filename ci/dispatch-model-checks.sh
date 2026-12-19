#!/usr/bin/env bash
#
# dispatch-model-checks.sh — run bin/dispatch-model with a temporary HOME so live state is
# never touched. Run by hand after changing the command or dv/dispatch-models.json; not CI.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
T="$(mktemp -d)" || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
DM="$REPO/bin/dispatch-model"
STATE="$HOME/.local/state/dv/provider-status.json"
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
before=$(git -C "$REPO" status --porcelain 2>/dev/null || true)

expect() { # expect <role> <model>
  local out
  if out=$("$DM" "$1" 2>&1) && printf '%s' "$out" | jq -e --arg m "$2" \
      '.model == $m and (keys | sort) == ["agent", "model", "provider"]' >/dev/null; then
    ok "$1 -> $2"
  else
    bad "$1 expected $2 (got: $out)"
  fi
}

# With OpenCode Go available, normal tickets start with Kimi K3.1 Pro.
jq '.providers.opencode_go.status = "available"' "$REPO/dv/dispatch-models.json" > "$T/go.json"
if out=$(DISPATCH_MODEL_FILE="$T/go.json" "$DM" normal_ticket_lead 2>&1) &&
  printf '%s' "$out" | jq -e '.agent == "opencode" and .model == "opencode-go/kimi-k3.1-pro" and .provider == "opencode_go"' >/dev/null 2>&1; then
  ok "normal_ticket_lead -> go_kimi when opencode_go is available"
else
  bad "normal_ticket_lead with opencode_go available (got: $out)"
fi

# The live list has opencode_go out, so normal tickets skip Kimi and monitor skips go_flash.
expect small_ticket_lead splash/qwen4-35b-a3b
expect normal_ticket_lead opencode/deepseek-v4.1-flash-free
expect overflow_lead opencode/deepseek-v4.1-flash-free
expect fallback_lead gpt-6.2-sol
expect monitor opencode/deepseek-v4.1-flash-free

# DeepInfra stays skipped while disabled, even at the head of a role.
jq '.roles.monitor = ["deepinfra_flash"] + .roles.monitor' "$REPO/dv/dispatch-models.json" > "$T/deepinfra.json"
if out=$(DISPATCH_MODEL_FILE="$T/deepinfra.json" "$DM" monitor 2>&1) &&
  printf '%s' "$out" | jq -e '.provider == "opencode_zen" and .model == "opencode/deepseek-v4.1-flash-free"' >/dev/null 2>&1; then
  ok "disabled deepinfra skipped"
else
  bad "disabled deepinfra skipped (got: $out)"
fi

# mark-out writes state outside the repo; the next lookup skips the provider.
if "$DM" mark-out opencode_zen --reason test >/dev/null 2>&1 &&
  jq -e '.providers.opencode_zen.status == "out"
    and (.providers.opencode_zen.timestamp | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([+-][0-9]{2}:[0-9]{2}|Z)$"))
    and .providers.opencode_zen.reason == "test"' "$STATE" >/dev/null 2>&1; then
  ok "mark-out records out, offset timestamp and reason"
else
  bad "mark-out state (got: $(cat "$STATE" 2>/dev/null || echo missing))"
fi
expect overflow_lead gpt-6.2-sol
if out=$("$DM" monitor 2>&1); then
  bad "monitor exits non-zero when all providers are out"
elif printf '%s' "$out" | grep -q "no available model"; then
  ok "monitor exits non-zero with a clear message"
else
  bad "monitor error message (got: $out)"
fi

[ "$before" = "$(git -C "$REPO" status --porcelain 2>/dev/null || true)" ] && ok "checkout stays clean" || bad "checkout stays clean"
[ "$fail" = 0 ] && echo "all dispatch-model checks passed" || echo "dispatch-model checks failed"
exit "$fail"
