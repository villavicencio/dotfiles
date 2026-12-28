#!/bin/bash
# Splash local inference server for hal.
# Serves Muse Glimmer by default, with Qwen4 available through ~/.config/hal-splash-model.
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
choice_file="$HOME/.config/hal-splash-model"
choice=
if [ -e "$choice_file" ] || [ -L "$choice_file" ]; then
  if [ ! -f "$choice_file" ] || ! choice=$(cat "$choice_file"); then
    echo "splash-up: cannot read model choice from $choice_file" >&2
    exit 1
  fi
fi
if [ "$choice" = qwen ]; then
  model='unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M'
  names=(qwen4-35b-a3b qwen3.6-35b-a3b muse-glimmer-1.5-30b)
else
  model='meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K'
  names=(muse-glimmer-1.5-30b qwen4-35b-a3b qwen3.6-35b-a3b)
fi
exec splash serve \
  --model "$model" \
  --port 8000 --host 127.0.0.1 \
  --served-model-name "${names[0]}" --served-model-name "${names[1]}" \
  --served-model-name "${names[2]}" --announce-served-name \
  --idle-release off \
  --thinking-token-budget 6000
