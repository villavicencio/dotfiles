#!/usr/bin/env python3
import fcntl
import json
import os
import sys
import tempfile
from datetime import datetime
from pathlib import Path

LIST = Path(os.environ.get("DISPATCH_MODEL_FILE") or Path(__file__).resolve().parents[2] / "dv/dispatch-models.json")
STATE = Path.home() / ".local/state/dv/provider-status.json"
USAGE = "usage: dispatch-model <role> [--skip <model-key>]... | dispatch-model mark-out <provider> --reason '<text>'"

def die(message):
    sys.exit(f"dispatch-model: {message}")

def load(path, missing_ok=False):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        if missing_ok:
            return {}
        die(f"cannot read {path}: file not found")
    except (OSError, ValueError) as exc:
        die(f"cannot read {path}: {exc}")

def provider_status(provider, data, state):
    entry = state.get("providers", {}).get(provider)
    if entry is not None:
        return entry.get("status") if isinstance(entry, dict) else None
    return data.get("providers", {}).get(provider, {}).get("status")

def lookup(role, skip=()):
    data, state = load(LIST), load(STATE, missing_ok=True)
    names = data.get("roles", {}).get(role)
    if not isinstance(names, list):
        die(f"unknown role: {role}")
    models = data.get("models", {})
    if not isinstance(models, dict):
        die("invalid models map")
    for key in skip:
        if key not in models:
            die(f"unknown model: {key}")
    for name in names:
        if name in skip:
            continue
        model = models.get(name)
        if not isinstance(model, dict) or any(
            not isinstance(model.get(key), str) or not model[key] for key in ("agent", "model", "provider")
        ):
            die(f"invalid model entry: {name}")
        provider = model["provider"]
        if provider_status(provider, data, state) == "available":
            picked = {"agent": model["agent"], "model": model["model"], "provider": provider}
            if isinstance(model.get("route"), str) and model["route"]:
                picked["route"] = model["route"]
            print(json.dumps(picked))
            return
    die(f"no available model for role '{role}'")

def write_state(state):
    fd, tmp = tempfile.mkstemp(prefix=".provider-status.", dir=STATE.parent)
    try:
        with os.fdopen(fd, "w") as out:
            json.dump(state, out, indent=2)
            out.write("\n")
            out.flush()
            os.fsync(out.fileno())
        os.replace(tmp, STATE)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise

def mark_out(args):
    if len(args) != 3 or args[1] != "--reason":
        die(USAGE)
    provider, reason = args[0], args[2]
    if provider not in load(LIST).get("providers", {}):
        die(f"unknown provider: {provider}")
    STATE.parent.mkdir(parents=True, exist_ok=True)
    with open(STATE.parent / ".provider-status.lock", "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = load(STATE, missing_ok=True)
        state.setdefault("providers", {})[provider] = {
            "status": "out",
            "timestamp": datetime.now().astimezone().isoformat(timespec="seconds"),
            "reason": reason,
        }
        write_state(state)

def main():
    args = sys.argv[1:]
    if args and args[0] in ("-h", "--help"):
        print(USAGE)
    elif args and args[0] == "mark-out":
        mark_out(args[1:])
    elif args:
        role, rest = args[0], args[1:]
        skip = []
        for i in range(0, len(rest), 2):
            if i + 1 >= len(rest) or rest[i] != "--skip":
                die(USAGE)
            skip.append(rest[i + 1])
        lookup(role, skip)
    else:
        die(USAGE)


if __name__ == "__main__":
    main()
