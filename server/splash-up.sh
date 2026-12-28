#!/bin/bash
# Splash local inference server for hal.
# Serves the resident Qwen4-35B-A3B (Unsloth UD-Q4_K_M GGUF + DFlash2 draft) on 127.0.0.1:8000
# as `qwen4-35b-a3b`, with `qwen3.6-35b-a3b` kept as an alias for older config references.
# API key: SPLASH_API_KEY from ~/.hermes/.env (splash reads the SPLASH_API_KEY env var by default).
set -u
ENV_FILE="$HOME/.hermes/.env"
KEY=$(python3 - "$ENV_FILE" <<'PY' 2>/dev/null
import sys
for line in open(sys.argv[1], errors="ignore"):
    if line.startswith("SPLASH_API_KEY="):
        print(line.split("=", 1)[1].strip().strip('"').strip("'"))
        break
PY
)
if [ -z "${KEY:-}" ]; then
  echo "$(date '+%F %T') splash-up: SPLASH_API_KEY missing from $ENV_FILE"
  exit 1
fi
export SPLASH_API_KEY="$KEY"
exec /opt/homebrew/bin/splash serve \
  --model 'unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M' \
  --port 8000 --host 127.0.0.1 \
  --served-model-name qwen4-35b-a3b --served-model-name qwen3.6-35b-a3b --announce-served-name \
  --idle-release off \
  --thinking-token-budget 6000
