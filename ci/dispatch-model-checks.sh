#!/usr/bin/env bash
#
# dispatch-model-checks.sh — temporary HOME and explicit provider statuses keep these
# checks independent of the live outage. Run after changing the command or list; not CI.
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
expect() { # expect <role> <model> [--skip <key>...]
  local role="$1" want="$2" out
  shift 2
  if out=$("$DM" "$role" "$@" 2>&1) && printf '%s' "$out" | jq -e --arg m "$want" \
      '.model == $m and ((keys | sort) == ["agent", "model", "provider"] or (keys | sort) == ["agent", "model", "provider", "route"])' >/dev/null; then
    ok "$role${*:+ $*} -> $want"
  else bad "$role${*:+ $*} expected $want (got: $out)"; fi
}

git -C "$REPO" status --porcelain > "$T/status.before" || { echo "git status failed" >&2; exit 1; }
cp "$REPO/dv/dispatch-models.json" "$T/model.before" || exit 1

# Explicit fixture statuses isolate expectations from the tracked outage.
jq '.providers.splash.status = "available" | .providers.opencode_go.status = "out"
  | .providers.opencode_zen.status = "available" | .providers.codex.status = "available"
  | .providers.claude.status = "available" | .providers.deepinfra.status = "disabled"' \
  "$REPO/dv/dispatch-models.json" > "$T/base.json" || exit 1
export DISPATCH_MODEL_FILE="$T/base.json"

# With OpenCode Go available, normal tickets start with Kimi K3.1 Pro.
jq '.providers.opencode_go.status = "available"' "$T/base.json" > "$T/go.json" || exit 1
if out=$(DISPATCH_MODEL_FILE="$T/go.json" "$DM" normal_ticket_lead 2>&1) && printf '%s' "$out" |
  jq -e '.agent == "opencode" and .model == "opencode-go/kimi-k3.1-pro" and .provider == "opencode_go"' >/dev/null; then
  ok "normal_ticket_lead -> go_kimi when opencode_go is available"
else bad "normal_ticket_lead with opencode_go available (got: $out)"; fi
expect small_ticket_lead splash/muse-glimmer-1.5-30b
expect normal_ticket_lead opencode/deepseek-v4.1-flash-free
expect overflow_lead opencode/deepseek-v4.1-flash-free
expect fallback_lead gpt-6.2-sol
expect monitor opencode/deepseek-v4.1-flash-free

# local_qwen points the Head at the Qwen Lead guide; skipping it prints no route.
if q1=$("$DM" small_ticket_lead 2>&1) && printf '%s' "$q1" | jq -e '.route == "docs/reference/hal-qwen-lead.md"' >/dev/null &&
  q2=$("$DM" small_ticket_lead --skip local_qwen 2>&1) && printf '%s' "$q2" | jq -e 'has("route") | not' >/dev/null; then
  ok "local_qwen carries route; --skip local_qwen prints none"
else bad "route field (got: $q1 / $q2)"; fi

# A separate smoke check on the tracked list checks shape, not a temporary outage.
for role in small_ticket_lead normal_ticket_lead overflow_lead fallback_lead monitor; do
  if out=$(DISPATCH_MODEL_FILE="$REPO/dv/dispatch-models.json" "$DM" "$role" 2>&1) &&
    printf '%s' "$out" | jq -e '(.agent | type == "string") and (.model | type == "string") and (.provider | type == "string") and ((keys | sort) == ["agent", "model", "provider"] or (keys | sort) == ["agent", "model", "provider", "route"])' >/dev/null; then
    ok "tracked list resolves $role"
  else bad "tracked list $role (got: $out)"; fi
done

# DeepInfra stays skipped while disabled, even at the head of a role.
jq '.roles.monitor = ["deepinfra_flash"] + .roles.monitor' "$T/base.json" > "$T/deepinfra.json" || exit 1
if out=$(DISPATCH_MODEL_FILE="$T/deepinfra.json" "$DM" monitor 2>&1) &&
  printf '%s' "$out" | jq -e '.provider == "opencode_zen" and .model == "opencode/deepseek-v4.1-flash-free"' >/dev/null; then
  ok "disabled deepinfra skipped"
else bad "disabled deepinfra skipped (got: $out)"; fi

# --skip excludes named models (repeatable) and rejects unknown keys or malformed flags.
expect small_ticket_lead opencode/deepseek-v4.1-flash-free --skip local_qwen
expect small_ticket_lead gpt-6.2-sol --skip local_qwen --skip zen_flash
if out=$(DISPATCH_MODEL_FILE="$T/go.json" "$DM" small_ticket_lead --skip local_qwen 2>&1) &&
  printf '%s' "$out" | jq -e '.model == "opencode-go/deepseek-v4.1-flash" and .provider == "opencode_go"' >/dev/null; then
  ok "small_ticket_lead --skip local_qwen -> go_flash when opencode_go is available"
else bad "small_ticket_lead --skip local_qwen with opencode_go available (got: $out)"; fi
if out=$("$DM" small_ticket_lead --skip nonexistent 2>&1); then bad "unknown --skip key exits non-zero"
elif printf '%s' "$out" | grep -q "unknown model: nonexistent"; then ok "unknown --skip key exits non-zero with a clear message"
else bad "unknown --skip error message (got: $out)"; fi
if out=$("$DM" small_ticket_lead --skip 2>&1); then bad "missing --skip value exits non-zero"
elif printf '%s' "$out" | grep -q "usage:"; then ok "missing --skip value exits non-zero with usage"
else bad "missing --skip error message (got: $out)"; fi
if out=$("$DM" small_ticket_lead --skip local_qwen --skip go_flash --skip zen_flash --skip sol 2>&1); then
  bad "all skipped exits non-zero"
elif printf '%s' "$out" | grep -q "no available model"; then ok "all skipped exits non-zero with a clear message"
else bad "all skipped error message (got: $out)"; fi

# mark-out writes state outside the repo; the next lookup skips the provider.
if "$DM" mark-out opencode_zen --reason test >/dev/null 2>&1 &&
  jq -e '.providers.opencode_zen.status == "out"
    and (.providers.opencode_zen.timestamp | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([+-][0-9]{2}:[0-9]{2}|Z)$"))
    and .providers.opencode_zen.reason == "test"' "$STATE" >/dev/null 2>&1; then
  ok "mark-out records out, offset timestamp and reason"
else bad "mark-out state (got: $(cat "$STATE" 2>/dev/null || echo missing))"; fi
expect overflow_lead gpt-6.2-sol
if out=$("$DM" monitor 2>&1); then bad "monitor exits non-zero when all providers are out"
elif printf '%s' "$out" | grep -q "no available model"; then ok "monitor exits non-zero with a clear message"
else bad "monitor error message (got: $out)"; fi

# Concurrent writers must not lose each other's updates.
for provider in splash opencode_go opencode_zen codex claude deepinfra; do
  "$DM" mark-out "$provider" --reason race >/dev/null 2>&1 &
done
wait
if jq -e '.providers | length == 6 and ([.[] | .status] | all(. == "out"))' "$STATE" >/dev/null 2>&1; then
  ok "concurrent mark-out keeps every provider"
else bad "concurrent mark-out state (got: $(cat "$STATE" 2>/dev/null || echo missing))"; fi

if git -C "$REPO" status --porcelain > "$T/status.after" &&
  cmp -s "$T/status.before" "$T/status.after" &&
  cmp -s "$T/model.before" "$REPO/dv/dispatch-models.json"; then
  ok "checkout and model list unchanged"
else bad "checkout or model list changed"; fi
[ "$fail" = 0 ] && echo "all dispatch-model checks passed" || echo "dispatch-model checks failed"
exit "$fail"
