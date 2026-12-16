"""One read-only planning pass unless explicitly activated by Infrastructure on hal."""
import argparse
import datetime
import fcntl
import json
import os
import re
import socket
import subprocess
import time
from pathlib import Path

ROOT = Path.home() / ".local/state/dotfiles-ticket-loop"
REPO = "villavicencio/dotfiles"
HEAD = "Head of Infrastructure"
LINK = "https://linear.app/villavicencio/issue/"
PILOT = "VIL-1761"
INTERVAL = 300
SLOTS = 288
ACTIVE = {"In Progress", "In Review"}
UNSAFE = {"blocked", "someday", "needs-david", "on hold", "paused"}


def require(ok, why):
    if not ok:
        raise ValueError(why)


def read(*args):
    return json.loads(subprocess.check_output(args, timeout=60, text=True))


def orca(*args):
    data = read("orca", *map(str, args), "--environment", "local", "--json")
    require(data["ok"] is True, "Orca operation failed")
    return data["result"]


def issue(key, relations=False):
    result = orca("linear", "issue", key, *(["--relations"] if relations else []))
    meta = result["meta"]
    row = result["issue"]
    require(meta["partial"] is False and not meta["includeErrors"]
            and meta["resolved"]["workspaceName"] == "Villavicencio"
            and row["identifier"] == key, "incomplete issue")
    if relations:
        page = meta["sections"]["relations"]
        require(page["hasMore"] is False and page["capReached"] is False
                and page["returned"] == len(result["relations"]), "partial relations")
    return result


def labels(row):
    return {label["name"].lower() for label in row["labels"]}


def has_criteria(description):
    inside = False
    for line in (description or "").splitlines():
        line = line.strip()
        if re.match(r"^#+(?:\s|$)", line):
            if inside:
                break
            inside = bool(re.fullmatch(r"#+\s+done means", line, re.I))
        elif inside and re.search(r"[a-zA-Z0-9]", line):
            return True
    return False


def eligible(row):
    return (row["state"]["name"] == "Todo" and row["assignee"] is None
            and not labels(row) & UNSAFE and "groomed" in labels(row)
            and 0 < (row["estimate"] or 0) <= 3
            and has_criteria(row["description"]))


def unblocked(row):
    data = issue(row["identifier"], True)
    require(data["issue"]["updatedAt"] == row["updatedAt"]
            and data["issue"]["id"] == row["id"] and eligible(data["issue"]),
            "stale candidate")
    for rel in data["relations"]:
        if rel["relationship"] == "relatedTo" or (rel["relationship"] == "blocks"
                                                   and rel["direction"] == "outbound"):
            continue
        if rel["relationship"] != "blockedBy":
            return False
        if issue(rel["relatedIssue"]["identifier"])["issue"]["state"]["name"] != "Done":
            return False
    return True


def inventory(repo):
    rows, seen = {}, set()
    cursor = []
    for _ in range(100):
        data = orca("orchestration", "worker-list", "--full", *cursor)
        require(all(w.startswith("Showing ") and "more are on later pages" in w
                    and data["page"]["hasMore"] for w in data.get("warnings", [])),
                "inventory warning")
        require(data["scope"]["source"] == "all", "run-scoped inventory")
        for worker in data["workers"]:
            if worker.get("server"):  # remote accounting, outside the local pilot
                continue
            projection = worker.get("projection") or {}
            workspace = (projection.get("workspace") or {}).get("id")
            resource = (worker.get("resource") or {}).get("worktreeId")
            require(not resource or not workspace or resource == workspace, "worker mismatch")
            path = resource or workspace
            if not path:
                require(worker["dispatchStatus"] in ("completed", "failed"), "unknown worker")
            elif path.startswith(repo + "::"):
                key = worker["dispatchId"]
                require(key not in rows, "duplicate worker record")
                rows[key] = worker
        page = data["page"]
        if page["hasMore"] is False:
            return rows
        token = page["nextCursor"]
        require(token and token not in seen, "invalid worker cursor")
        seen.add(token)
        cursor = ["--cursor", token]
    raise ValueError("inventory too large")


def settled(worker):
    return (worker["dispatchStatus"] in ("completed", "failed")
            and worker["projection"]["outcome"] in ("succeeded", "failed", "stopped")
            and (worker["terminalState"] in ("released", "reclaimable", "retained")
                 or (worker["terminalState"] is None
                     and worker["projection"]["resource"]["state"] == "transferred")))


def complete(data, field):
    meta = data["meta"]
    require(data["truncated"] is False and meta["partial"] is False
            and not meta["workspaceErrors"] and meta["hasMore"] is False
            and meta["returned"] == len(data[field]), "partial " + field)


def snapshot(config):
    repo, = [r["id"] for r in orca("repo", "list")["repos"]
             if r["displayName"] == "dotfiles" and r["kind"] == "git"
             and Path(r["path"]) == Path.home() / "Projects/Personal/dotfiles"]
    projects = orca("linear", "project", "list", "--query", "Dotfiles")
    complete(projects, "projects")
    project, = [r for r in projects["projects"] if r["name"] == "Dotfiles"
                and r["workspaceName"] == "Villavicencio"
                and any(t["key"] == "VIL" for t in r["teams"])]
    workspace = project["workspaceId"]
    if config:
        require((repo, project["id"], workspace) ==
                (config["repo"], config["project"], config["workspace"]), "scope drift")
    pilot = issue(PILOT)
    require(pilot["meta"]["resolved"]["workspaceId"] == workspace
            and pilot["issue"]["team"]["key"] == "VIL"
            and pilot["issue"]["state"]["name"] in ACTIVE, "pilot inactive or wrong scope")
    data = orca("linear", "list-issues", "--workspace", workspace,
                "--project", project["id"], "--state", "open")
    complete(data, "issues")
    rows = data["issues"]
    require(data["meta"]["workspaceId"] == workspace and all(
        r["team"]["key"] == "VIL" and r["project"]["name"] == "Dotfiles"
        and r["project"]["id"] == project["id"]
        and re.fullmatch(r"VIL-[0-9]+", r["identifier"]) for r in rows), "wrong project")
    for row in rows:
        if row["identifier"] == PILOT:
            require(row["id"] == pilot["issue"]["id"] and row["state"] == pilot["issue"]["state"]
                    and pilot["issue"]["project"]["id"] == project["id"], "pilot mismatch")
    rows = [r for r in rows if r["identifier"] != PILOT]
    ranked = sorted(filter(eligible, rows), key=lambda r: (
        r["priority"] or 5, r["createdAt"], r["identifier"]))
    ready = {r["identifier"]: r["updatedAt"] for r in ranked if unblocked(r)}
    workers = inventory(repo)
    busy = sorted(k for k, w in workers.items() if not settled(w))
    prs = read("gh", "pr", "list", "--repo", REPO, "--state", "open", "--json", "number")
    require(isinstance(prs, list), "invalid PR inventory")
    active = sorted(r["identifier"] for r in rows if r["state"]["name"] in ACTIVE)
    alerts = sorted(r["identifier"] + " needs-david" for r in rows if "needs-david" in labels(r)
                    and r["state"]["name"] in ACTIVE | {"Todo", "Blocked"})
    for key in busy:
        p = workers[key]["projection"]
        attention = p["attention"]
        categories = set(attention["categories"])
        if categories & {"question", "pending_question"}:
            alerts.append(f"{key} question {attention.get('questionId') or ''}".rstrip())
        if "stuck" in categories or p["liveness"]["verdict"] in ("dead", "stuck"):
            alerts.append(key + " stuck")
    return dict(ready=ready, busy=busy, active=active, alerts=alerts,
                prs=sorted(p["number"] for p in prs),
                todo=sum(r["state"]["name"] == "Todo" for r in rows)), workers


def item(config, grant):
    obj = orca("bot", "item", "show", grant["number"])["item"]
    require(obj["number"] == grant["number"] and obj["uid"] == grant["uid"]
            and obj["owner"]["name"] == HEAD and obj["owner"]["botId"] == config["bot"]
            and obj["chat"]["kind"] == "home" and obj["chat"]["id"] == config["home"]
            and obj["assignee"]["kind"] == "bot" and obj["assignee"]["botId"] == config["bot"]
            and not obj["question"] and not obj["wait"] and not obj["snoozedUntil"],
            "item ownership or hold")
    return obj


def linked(obj, key):
    links = obj["links"]
    require([x["ref"] for x in links if x["kind"] == "url"] == [LINK + key]
            and all(x["kind"] in ("url", "dispatch") for x in links)
            and obj["doneMeans"] == f"{key} Done and its Dotfiles PR merged", "shared item")
    return [x for x in links if x["kind"] == "dispatch"]


def finish(config, key, workers, expected):
    grant = config["tickets"][key]
    obj = item(config, grant)
    dispatches = linked(obj, key)
    if not dispatches:
        return ("hold", "start unconfirmed")
    dispatch, = dispatches
    require(dispatch["ref"] == expected, "dispatch replaced")
    worker = workers[expected]
    if not settled(worker):
        return ("hold", "Lead active")
    require(worker["projection"]["outcome"] == "succeeded"
            and dispatch["state"] == "completed" and dispatch["settledAt"], "uncertain Lead")
    row = issue(key)["issue"]
    require(row["project"]["id"] == config["project"], "project changed")
    subject = dispatch["report"]["subject"]
    if subject == f"{key} parked after fix round":
        return ("wake", key + " parked after fix round")
    if row["state"]["name"] == "Backlog" and subject == f"{key} returned to Backlog":
        return ("skip", key)
    if row["state"]["name"] != "Done" or "needs-david" in labels(row):
        return ("hold", "awaiting Done")
    match = re.fullmatch(key + r" ready PR ([1-9][0-9]*)", subject)
    require(match and obj["status"] == "in_progress", "missing completion proof")
    number = match[1]
    pr = read("gh", "pr", "view", number, "--repo", REPO, "--json",
              "state,mergedAt,baseRefName,headRefName,isCrossRepository,body")
    body = pr["body"] or ""
    if (not body.splitlines() or body.splitlines()[0] != "Fixes " + key
            or re.findall(r"VIL-\d+", body, re.I) != [key]):
        return ("hold", "missing or ambiguous finishing declaration")
    require(pr["state"] == "MERGED" and pr["mergedAt"] and pr["baseRefName"] == "master"
            and pr["isCrossRepository"] is False
            and re.match(r"^(feat|fix|chore|docs|style)/" + key.lower() + "-", pr["headRefName"]),
            "unverified merge")
    merged = datetime.datetime.fromisoformat(pr["mergedAt"].replace("Z", "+00:00"))
    require(merged.timestamp() * 1000 >= dispatch["startedAt"], "historical PR")
    return ("close", key, dispatch["ref"], number, obj["version"])


def plan(config, ledger, view, workers):
    if ledger.get("pending"):
        return ("hold", "reconcile uncertain write")
    alerts = [a for a in view["alerts"] if not a.startswith("ctx_")
              or (ledger["current"] and a.split()[0] == ledger["dispatch"])]
    if view["todo"] >= 3:
        ledger["low"] = False
    if ledger["current"]:
        worker = workers[ledger["dispatch"]]
        if worker["dispatchStatus"] == "failed":
            action = ("wake", ledger["dispatch"] + " stuck after worker failure")
        else:
            action = finish(config, ledger["current"], workers, ledger["dispatch"])
        if action[0] == "wake":
            alerts.append(action[1])
            action = ("hold", "awaiting Infrastructure")
    ledger["sent"] = [a for a in ledger["sent"] if a in alerts]
    for alert in alerts:
        if alert not in ledger["sent"]:
            return ("wake", alert)
    if ledger["current"]:
        return action
    if view["todo"] < 3 and not ledger["low"]:
        return ("groom", "low queue")
    if view["busy"] or view["active"] or view["prs"]:
        return ("hold", "serial queue")
    for key, stamp in view["ready"].items():
        grant = config["tickets"].get(key)
        if grant and grant["updatedAt"] == stamp and key not in ledger["used"]:
            obj = item(config, grant)
            require(obj["status"] == "planned" and not linked(obj, key)
                    and obj["version"] == grant["version"], "item changed")
            return ("start", key)
    return ("hold", "no authorized candidate")


def authorize(config, slot):
    require(json.loads((ROOT / "activation.json").read_text()) == config
            and config["enabled"] is True and config["home"]
            and os.environ.get("ORCA_AGENT_SESSION_ID", "").removeprefix("orca_session_id:") == config["home"],
            "activation changed or disabled")
    due = config["start"] + slot * INTERVAL
    require(0 <= slot < SLOTS and config["end"] == config["start"] + SLOTS * INTERVAL
            and due <= time.time() < due + INTERVAL, "missed slot or expired activation")


def apply(config, action, workers, ledger, slot):
    def write(*args):
        ledger["pending"] = action
        save(ledger)
        try:
            authorize(config, slot)
        except (ValueError, OSError, KeyError, TypeError):
            ledger["pending"] = None  # no external command was attempted
            save(ledger)
            raise
        orca(*args)

    kind, key = action[:2]
    if kind == "start":
        spec = (f"Sole Dotfiles Ticket Lead on hal for {key}. Read the exact Linear issue. "
                "If unready return to Backlog with a note and report subject "
                f"'{key} returned to Backlog'. Otherwise set In Progress before work, "
                "follow repo rules, use a ticket branch, set In Review at PR, preserve CI "
                "and MergeWren, one critical/high fix round, Director merges. If still "
                f"high or critical file follow-up and report '{key} parked after fix round'. "
                f"For a finishing PR put 'Fixes {key}' alone on the first body line, "
                "with no other ticket mentions. Partial PRs use Refs and require reconciliation. "
                f"When ready report '{key} ready PR N' with the numeric PR number. "
                "Ask Infrastructure for blockers. No other tickets or cleanup.")
        write("orchestration", "worker-start", "--from", "orca_session_id:" + config["home"],
             "--repo", "id:" + config["repo"], "--worktree", "new-top-level",
             "--agent", "codex", "--name", key.lower() + "-lead", "--spec", spec,
             "--item", config["tickets"][key]["number"], "--full")
        dispatch, = linked(item(config, config["tickets"][key]), key)
        ref = dispatch["ref"]
        require(ref not in workers and ref in inventory(config["repo"]), "start unconfirmed")
        return ref
    elif kind == "close":
        require(finish(config, key, workers, action[2]) == action, "item changed")
        write("bot", "item", "done", config["tickets"][key]["number"],
             "--note", f"{key} Done, Dotfiles PR {action[3]} merged.")
        require(item(config, config["tickets"][key])["status"] == "done", "close unconfirmed")
    elif kind == "wake":
        write("orchestration", "send", "--to", "bot:" + config["bot"], "--type", "handoff",
             "--subject", "Dotfiles decision", "--body", f"Check Dotfiles exception {key}.")
    elif kind == "groom":
        pilot = item(config, config["pilot"])
        require(pilot["status"] == "in_progress" and any(
            x["ref"] == LINK + PILOT for x in pilot["links"]), "wrong pilot")
        write("bot", "item", "comment", pilot["number"], "--text",
             "Below three Todo tickets. Please start one Dotfiles grooming worker, no code.")


def save(ledger):
    with (ROOT / "next").open("w") as out:
        json.dump(ledger, out)
        out.flush()
        os.fsync(out.fileno())
    os.replace(ROOT / "next", ROOT / "ledger.json")
    fd = os.open(ROOT, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def tick(config, ledger, slot=None):
    view, workers = snapshot(config)
    action = plan(config or {"tickets": {}}, ledger, view, workers)
    print(json.dumps(dict(at=time.time(), slot=slot, live=slot is not None,
                          view=view, action=action)), flush=True)
    kind, key = action[:2]
    if slot is None or kind == "hold":
        return
    fresh, workers = snapshot(config)
    require(view == fresh and action == plan(config, ledger, fresh, workers), "changed plan")
    dispatch = apply(config, action, workers, ledger, slot)
    if kind == "start":
        ledger["used"].append(key)
        ledger["dispatch"] = dispatch
        ledger["current"] = key
    elif kind in ("close", "skip"):
        ledger["current"] = None
        ledger.pop("dispatch", None)
    elif kind == "wake":
        ledger["sent"].append(key)
    else:
        ledger["low"] = kind == "groom"
    ledger["pending"] = None


def run(live, day=False):
    policy = ROOT / "activation.json"
    state = ROOT / "ledger.json"
    config = json.loads(policy.read_text()) if live or policy.exists() else {}
    ledger = json.loads(state.read_text()) if live or state.exists() else dict(
        used=[], current=None, sent=[], low=False)
    if "start" in config and ledger.get("window") != config["start"]:
        ledger.update(window=config["start"], completed=[], sent=[], low=False)
    if not live:
        return tick(config, ledger)
    require(not ledger.get("pending"), "reconcile uncertain write before resuming")
    start = config["start"]
    first = len(ledger["completed"])
    require(all(start + i * INTERVAL <= stamp < start + (i + 1) * INTERVAL
                for i, stamp in enumerate(ledger["completed"])), "invalid coverage")
    require(first < SLOTS and (day == bool(first)), "check supervised tick and coverage")
    for slot in range(first, SLOTS if day else 1):
        due = start + slot * INTERVAL
        delay = due - time.time()
        require(delay <= INTERVAL, "outside start window")
        if delay > 0:
            time.sleep(delay)
        authorize(config, slot)
        tick(config, ledger, slot)
        completed = time.time()
        if not due <= completed < due + INTERVAL:
            save(ledger)  # retain confirmed effects without claiming coverage
            raise ValueError("tick exceeded slot")
        ledger["completed"].append(completed)
        save(ledger)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--live", action="store_true")
    parser.add_argument("--day", action="store_true", help="288 bounded five-minute ticks")
    args = parser.parse_args()
    if args.live:
        require(socket.gethostname().split(".")[0] == "hal" and ROOT.stat().st_uid == os.getuid()
                and ROOT.stat().st_mode & 0o077 == 0, "hal private state required")
        with (ROOT / "lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            run(True, args.day)
    else:
        require(not args.day, "--day requires --live")
        run(False)
