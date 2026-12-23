#!/usr/bin/env python3
"""Acknowledge Hermes turns stranded before a hal boot and queue a Home notice."""

from contextlib import closing
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time


HOME = Path.home()
HERMES_HOME = HOME / ".hermes"
STATE = HOME / ".local/state/hal-hermes-boot-recovery"
HERMES = HOME / ".local/bin/hermes"
OLD_UNKNOWN = """
SELECT a.admission_id, a.target_session_id, COALESCE(NULLIF(s.title, ''), s.display_name, s.id)
FROM session_admissions a JOIN sessions s ON s.id = a.target_session_id
JOIN runtime_epoch e ON e.singleton = 1
WHERE a.status = 'unknown' AND a.owner_epoch < e.epoch
ORDER BY a.seq
"""


def boot_id():
    return subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.bootsessionuuid"], text=True).strip()


def ready():
    boot = subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.boottime"], text=True)
    boot_sec = int(re.search(r"sec\s*=\s*(\d+)", boot)[1])
    status = json.loads((HERMES_HOME / "gateway_state.json").read_text())
    updated = datetime.fromisoformat(status["updated_at"]).astimezone(timezone.utc).timestamp()
    if (status["gateway_state"] != "running" or status["served_profiles"] != ["default"]
            or status.get("session_store", {}).get("status") != "ok"
            or updated < boot_sec or not 0 <= time.time() - updated < 90):
        raise RuntimeError("Waiting for the current boot's default Hermes gateway")
    os.kill(int(status["pid"]), 0)
    return status["pid"], status["start_time"]


def save(state):
    with tempfile.NamedTemporaryFile(mode="w", dir=STATE, delete=False) as staged:
        try:
            json.dump(state, staged)
            staged.flush()
            os.fsync(staged.fileno())
            os.replace(staged.name, STATE / "state.json")
        finally:
            try:
                os.unlink(staged.name)
            except FileNotFoundError:
                pass


def acknowledge(session_id, admission_ids):
    command = [str(HERMES), "sessions", "discard", "--yes", session_id]
    for admission_id in admission_ids:
        command.extend(("--admission", admission_id))
    subprocess.run(command, env={**os.environ, "HERMES_HOME": str(HERMES_HOME)},
                   stdin=subprocess.DEVNULL, capture_output=True, timeout=45, check=True)


def recover(state, boot):
    if state.get("boot") == boot and state.get("complete"):
        return
    home_override = os.environ.get("HERMES_HOME")
    if home_override and Path(home_override).expanduser().resolve() != HERMES_HOME.resolve():
        raise ValueError("Use a separate HOME with its own default Hermes store for testing")
    gateway = ready()
    db = (HERMES_HOME / "state.db").as_uri() + "?mode=ro"
    with closing(sqlite3.connect(db, uri=True, timeout=5)) as conn:
        groups = state.setdefault("work", {})
        if state.get("boot") != boot:
            for admission_id, session, title in conn.execute(OLD_UNKNOWN):
                group = groups.setdefault(session, {"title": title, "admissions": []})
                if admission_id not in group["admissions"]:
                    group["admissions"].append(admission_id)
            state.update(boot=boot, complete=False)
            save(state)
        for session, group in list(groups.items()):
            ids = group["admissions"]
            eligible = {row[0] for row in conn.execute(OLD_UNKNOWN)}
            chosen = [admission_id for admission_id in ids if admission_id in eligible]
            if chosen:
                if ready() != gateway:
                    raise RuntimeError("Hermes gateway changed; will retry")
                try:
                    acknowledge(session, chosen)
                except (OSError, subprocess.SubprocessError) as error:
                    print(f"Hermes session recovery deferred: {type(error).__name__}", file=sys.stderr)
            outcomes = [conn.execute(
                "SELECT status, outcome FROM session_admissions WHERE admission_id = ?",
                (admission_id,),
            ).fetchone() for admission_id in ids]
            if any(row is not None and row[0] == "unknown" for row in outcomes):
                continue
            if ("terminal", "interrupted") in outcomes:
                title = " ".join((group["title"] or session).split())[:240]
                state["notices"][f"{boot}:{session}"] = title
            del groups[session]
            save(state)
        if groups:
            raise RuntimeError("Some lost admissions are still paused; will retry")
        state["complete"] = True
        save(state)
        print("Hermes boot recovery complete", flush=True)


def main():
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
    if STATE.stat().st_uid != os.getuid():
        raise ValueError("Recovery state directory has an unexpected owner")
    STATE.chmod(0o700)
    with (STATE / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        path = STATE / "state.json"
        state = json.loads(path.read_text()) if path.exists() else {"notices": {}}
        if not isinstance(state, dict) or not isinstance(state.get("notices"), dict):
            raise ValueError("Invalid recovery state")
        args = sys.argv[1:]
        if args == ["--pending"]:
            return 0 if state["notices"] else 1
        if args == ["--report"]:
            print(json.dumps(state["notices"]))
            return 0
        if args and args[0] == "--ack" and len(args) > 1:
            for key in args[1:]:
                state["notices"].pop(key, None)
            save(state)
            return 0
        if args == ["--verified"]:
            if state.get("boot") != boot_id() or not state.get("complete"):
                return 1
            print("Hermes: lost-turn recovery completed on this boot")
            return 0
        if args:
            return 2
        recover(state, boot_id())
        return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, RuntimeError, sqlite3.Error, subprocess.SubprocessError) as error:
        # The CLI's captured output can contain session details. Keep it out of logs.
        print(f"Hermes boot recovery deferred: {type(error).__name__}", file=sys.stderr)
        raise SystemExit(2 if sys.argv[1:] == ["--pending"] else 1)
