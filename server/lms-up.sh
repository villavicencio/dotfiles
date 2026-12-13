#!/bin/bash
# Bring LM Studio up at login and pin the two shared models, 2 slots each.
# MLX currently ignores -c; Hermes caps context at 131072 per model.
# Retries (added 10-02): llmster can self-update ~/.lmstudio/bin/lms during `daemon up`; macOS then
# SIGKILLs (137) the lms calls exec'd mid-swap, which left the box with no models after a reboot.
LMS=$HOME/.lmstudio/bin/lms
up() {
  $LMS daemon up &&
  $LMS server start --port 1234 --bind 0.0.0.0 &&
  { $LMS ps | grep -q qwen3.6-35b-a3b || $LMS load qwen/qwen3.6-35b-a3b --identifier qwen3.6-35b-a3b -c 131072 --parallel 2 -y; } &&
  { $LMS ps | grep -q qwen3.8-27b     || $LMS load qwen/qwen3.8-27b     --identifier qwen3.8-27b     -c 131072 --parallel 2 -y; } &&
  $LMS ps | grep -q qwen3.6-35b-a3b && $LMS ps | grep -q qwen3.8-27b
}
for attempt in 1 2 3 4 5; do
  if up; then $LMS ps; exit 0; fi
  echo "$(date '+%F %T') lms-up attempt $attempt failed; retrying in 15s"
  sleep 15
done
echo "$(date '+%F %T') lms-up: models not pinned after 5 attempts"
exit 1
