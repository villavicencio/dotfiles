#!/usr/bin/env python3
"""Pick the first available model for a dispatch role, or mark a provider out."""
import json
import os
import sys
import tempfile
from datetime import datetime
from pathlib import Path

LIST = Path(os.environ.get("DISPATCH_MODEL_FILE") or Path(__file__).resolve().parents[2] / "dv/dispatch-models.json")
STATE = Path.home() / ".local/state/dv/provider-status.json"
USAGE = "usage: dispatch-model <role>\n       dispatch-model mark-out <provider> --reason '<text>'"


def die(message, code=1):
    sys.exit(f"dispatch-model: {message}")


def load(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as exc:
        die(f"cannot read {path}: {exc}")


def lookup(role):
    data, state = load(LIST), load(STATE)
    names = data.get("roles", {}).get(role)
    if not isinstance(names, list):
        die(f"unknown role: {role}")
    providers, overlay = data.get("providers", {}), state.get("providers", {})
    for name in names:
        model = data.get("models", {}).get(name) or {}
        provider = model.get("provider")
        status = overlay.get(provider, {}).get("status") or providers.get(provider, {}).get("status")
        if status == "available":
            print(json.dumps({"agent": model.get("agent"), "model": model.get("model"), "provider": provider}))
            return
    die(f"no available model for role '{role}'")


def mark_out(args):
    if len(args) != 3 or args[1] != "--reason":
        die(USAGE)
    provider, reason = args[0], args[2]
    if provider not in load(LIST).get("providers", {}):
        die(f"unknown provider: {provider}")
    state = load(STATE)
    state.setdefault("providers", {})[provider] = {
        "status": "out",
        "timestamp": datetime.now().astimezone().isoformat(timespec="seconds"),
        "reason": reason,
    }
    STATE.parent.mkdir(parents=True, exist_ok=True)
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


def main():
    args = sys.argv[1:]
    if args and args[0] in ("-h", "--help"):
        print(USAGE)
    elif args and args[0] == "mark-out":
        mark_out(args[1:])
    elif len(args) == 1:
        lookup(args[0])
    else:
        die(USAGE)


if __name__ == "__main__":
    main()
