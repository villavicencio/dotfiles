#!/usr/bin/env bash
# Exercise server/orcad-start.py in temporary homes with stub processes and a stand-in
# tailscale. No live Orca, LaunchAgents, tailscale, ~/.orca or ~/.orca-remote paths.
# Run after changing the launcher; the macos-server CI job runs it too.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
T="$(mktemp -d "${TMPDIR:-/tmp}/orcad-start.XXXXXX")"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME" "$T/bin"

/usr/bin/python3 - "$REPO" "$T" <<'PY'
import contextlib
import errno
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import socket
import sys
import time
from types import SimpleNamespace
from unittest.mock import patch

repo, tmp = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("orcad_start", repo / "server" / "orcad-start.py")
M = importlib.util.module_from_spec(spec)
spec.loader.exec_module(M)

BASE_PATH = f"{tmp / 'bin'}:{os.environ.get('PATH', '')}"
os.environ["PATH"] = BASE_PATH
FAKE = tmp / "bin" / "tailscale"
FAKE.write_text(f"""#!{sys.executable}
import os, sys
with open(os.environ["FAKE_TS_LOG"], "a") as log:
    log.write(" ".join(sys.argv[1:]) + "\\n")
mode = open(os.environ["FAKE_TS_MODE"]).read().strip()
if mode == "fail":
    sys.stderr.write("boom\\n"); sys.exit(1)
if mode == "absent":
    sys.stderr.write("serve config does not exist\\n"); sys.exit(1)
if mode == "failonce":
    if len(open(os.environ["FAKE_TS_LOG"]).read().splitlines()) == 1:
        sys.stderr.write("temporary failure\\n"); sys.exit(1)
    open(os.environ["FAKE_TS_RELEASE"], "w").write("1")
""")
FAKE.chmod(0o755)

failures = 0


def check(name, fn):
    global failures
    try:
        fn()
    except Exception as error:
        failures += 1
        print(f"FAIL {name}: {error!r}")
        import traceback
        traceback.print_exc()
    else:
        print(f"ok   {name}")


@contextlib.contextmanager
def attrs(**values):
    old = {name: getattr(M, name) for name in values}
    for name, value in values.items():
        setattr(M, name, value)
    try:
        yield
    finally:
        for name, value in old.items():
            setattr(M, name, value)


@contextlib.contextmanager
def env(**values):
    old = {name: os.environ.get(name) for name in values}
    os.environ.update({name: str(value) for name, value in values.items()})
    try:
        yield
    finally:
        for name, value in old.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value


def capture(fn):
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
        value = fn()
    return value, out.getvalue()


def new_home(name):
    base = tmp / name
    remote = base / ".orca-remote"
    runtime = remote / "orcad-1.2.3+abc"
    profile = base / ".orca"
    runtime.mkdir(parents=True)
    profile.mkdir()
    return base, remote, runtime, profile


def make_node(path, body):
    path.write_text(f"#!{sys.executable}\n" + body)
    path.chmod(0o755)


def ts_case(name, mode):
    log, modefile = tmp / f"{name}.log", tmp / f"{name}.mode"
    modefile.write_text(mode)
    if log.exists():
        log.unlink()
    return log, modefile


READY_NODE = """
import json, os, time
open(os.path.join(os.getcwd(), "stub.pid"), "w").write(str(os.getpid()))
print(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:6543",
                  "health": {"pid": os.getpid()}, "secret": "SUPERSECRET"}), flush=True)
time.sleep(%s)
"""


def test_transaction():
    _, remote, _, _ = new_home("txn")
    tx = remote / M.TRANSACTION
    boot = 10_000
    assert M.transaction_pending(remote, boot, boot + 100) is False
    tx.write_text("x")
    os.utime(tx, (boot - 5, boot - 5))
    assert M.transaction_pending(remote, boot, boot + 100) is False
    os.utime(tx, (boot + 10, boot + 10))
    assert M.transaction_pending(remote, boot, boot + 100) is True
    assert M.transaction_pending(remote, boot, boot + 10 + M.TRANSACTION_QUIET) is False
    tx.unlink()
    tx.mkdir()
    child = tx / "sub"
    child.write_text("x")
    os.utime(child, (boot + 50, boot + 50))
    os.utime(tx, (boot - 50, boot - 50))
    assert M.transaction_pending(remote, boot, boot + 100) is True
    os.utime(child, (boot - 50, boot - 50))
    assert M.transaction_pending(remote, boot, boot + 100) is False


def test_quarantine():
    _, remote, runtime, profile = new_home("quar")
    tx = remote / M.TRANSACTION
    tx.write_text("x")
    now = int(M.time.time())
    os.utime(tx, (now, now))
    marker = runtime / ".orcad-pid"
    marker.write_text("1\n")
    assert M.quarantine_stale(remote, runtime, profile, now - 10, 999) is False
    assert marker.exists()
    tx.unlink()
    marker.unlink()
    assert M.quarantine_stale(remote, runtime, profile, now - 10, 999) is True
    first = runtime / ".orcad-pid"
    second = runtime / ".orcad-pid-boot"
    first.write_text("a\n")
    second.write_text("b\n")
    calls = iter([False, False, True])
    with attrs(transaction_pending=lambda *args: next(calls)):
        assert M.quarantine_stale(remote, runtime, profile, now - 10, 999) is False
    backups = list(remote.glob("stale-startup-*"))
    assert len(backups) == 1
    assert (backups[0] / ".orcad-pid").exists()
    assert not first.exists() and second.exists()


def test_start_pending_before_spawn():
    _, remote, runtime, profile = new_home("startwait")
    tx = remote / M.TRANSACTION
    tx.write_text("x")
    now = int(M.time.time())
    os.utime(tx, (now, now))
    assert M.start(remote, runtime, Path("/bin/false"), profile, now - 10, "machine") is None
    assert not (runtime / ".orcad-pid").exists()


def test_start_recheck_terminates_child():
    base, remote, runtime, profile = new_home("startrecheck")
    node = base / "node"
    make_node(node, READY_NODE % "30")
    calls = iter([False, True])
    with attrs(listener_is_orcad=lambda *a: True, quarantine_stale=lambda *a: True,
               transaction_pending=lambda *a: next(calls)):
        assert M.start(remote, runtime, node, profile, 1, "m") is None
    pid = int((runtime / "stub.pid").read_text())
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        pass
    else:
        raise AssertionError("child still alive")
    assert not (runtime / ".orcad-pid").exists()
    assert not (runtime / ".orcad-readiness").exists()


def test_start_publishes_without_logging_secret():
    base, remote, runtime, profile = new_home("startok")
    node = base / "node"
    make_node(node, READY_NODE % "2")
    with attrs(listener_is_orcad=lambda *a: True):
        code, out = capture(lambda: M.start(remote, runtime, node, profile, 123, "machine"))
    assert code == 0
    assert (runtime / ".orcad-pid").read_text().strip() == (runtime / "stub.pid").read_text()
    assert (runtime / ".orcad-pid-boot").read_text() == "darwin:123\nmachine\n\n"
    assert (runtime / ".orcad-pid-machine").read_text() == ""
    record = (runtime / ".orcad-readiness").read_text()
    assert "SUPERSECRET" in record and "boundEndpoint" in record
    assert "SUPERSECRET" not in out
    assert "Orca listening on 0.0.0.0:6801 as PID" in out


def test_failure_log_omits_child_output():
    base, remote, runtime, profile = new_home("failout")
    node = base / "node"
    make_node(node, """
import json, sys
print("diagnostic-safe", flush=True)
rec = {"type": "orca_server_ready", "health": {"pid": 1},
       "secret": "before" + chr(0x2028) + "SUPERSECRET"}
print(json.dumps(rec, ensure_ascii=False), flush=True)
sys.exit(3)
""")
    code, out = capture(lambda: M.start(remote, runtime, node, profile, 1, "m"))
    assert code == 3
    assert "Orca exited with status 3 before readiness" in out
    for text in ("SUPERSECRET", "diagnostic-safe", "Orca output"):
        assert text not in out
    assert not (runtime / ".orcad-pid").exists()


def test_readiness_parsing_and_safety():
    _, _, runtime, _ = new_home("readiness")
    path = runtime / ".orcad-readiness"
    record = {"type": "orca_server_ready", "boundEndpoint": "wss://127.0.0.1:4321/x?y=1",
              "health": {"pid": 7}, "secret": "SUPERSECRET"}
    path.write_text("garbage\n" + json.dumps(record) + "\n")
    value, out = capture(lambda: M.readiness_target(runtime))
    assert value == (4321, 7) and "SUPERSECRET" not in out
    path.write_text(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4322"}) + "\n")
    assert M.readiness_target(runtime) == (4322, None)
    bad = [
        {"type": "orca_server_ready", "boundEndpoint": "ws://localhost:4321"},
        {"type": "orca_server_ready", "boundEndpoint": "ws://[::1]:4321"},
        {"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:0"},
        {"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:65536"},
        {"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4321", "health": {"pid": True}},
        {"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4321", "health": "bad"},
        {"type": "other", "boundEndpoint": "ws://127.0.0.1:4321"},
    ]
    for entry in bad:
        path.write_text(json.dumps(entry) + "\n")
        assert M.readiness_target(runtime) is None, entry
    real = runtime / "real"
    real.write_text(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4323"}) + "\n")
    path.unlink()
    path.symlink_to(real)
    assert M.readiness_target(runtime) is None
    path.unlink()
    os.mkfifo(path)
    assert M.readiness_target(runtime) is None
    path.unlink()
    path.write_text(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4324"}) + "\n" + "x" * 262145)
    assert M.readiness_target(runtime) is None


def test_loopback_exact_target():
    _, _, runtime, _ = new_home("loop")
    path = runtime / ".orcad-readiness"
    path.write_text(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4321",
                                "health": {"pid": 123}}) + "\n")
    uid = os.getuid()
    good = SimpleNamespace(stdout=f"{uid} /usr/bin/node {runtime / 'orcad.js'} --json")
    with attrs(listeners=lambda port: [("123", "IPv4", "127.0.0.1:4321")]):
        with patch.object(M.subprocess, "run", return_value=good):
            assert M.loopback_target(runtime) == (4321, 123)
    for entries in ([("123", "IPv6", "::1:4321")],
                    [("123", "IPv4", "127.0.0.1:9999")],
                    [("123", "IPv4", "127.0.0.1:4321"), ("124", "IPv4", "127.0.0.1:4321")]):
        with attrs(listeners=lambda port, entries=entries: entries):
            with patch.object(M.subprocess, "run", return_value=good):
                assert M.loopback_target(runtime) is None, entries
    for identity in (f"{uid + 1} /usr/bin/node {runtime / 'orcad.js'}",
                     f"{uid} /usr/bin/node /other/orcad.js"):
        with attrs(listeners=lambda port: [("123", "IPv4", "127.0.0.1:4321")]):
            with patch.object(M.subprocess, "run", return_value=SimpleNamespace(stdout=identity)):
                assert M.loopback_target(runtime) is None
    path.write_text(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:4321",
                                "health": {"pid": 999}}) + "\n")
    with attrs(listeners=lambda port: [("123", "IPv4", "127.0.0.1:4321")]):
        with patch.object(M.subprocess, "run", return_value=good):
            assert M.loopback_target(runtime) is None


def test_port_occupancy_and_lsof():
    probe = socket.socket()
    probe.bind(("127.0.0.1", 0))
    free_port = probe.getsockname()[1]
    probe.close()
    with attrs(listeners=lambda port: []):
        assert M.port_occupied(free_port) is False
    for error, expected in ((ConnectionRefusedError(), False), (ConnectionResetError(), True),
                            (TimeoutError(), True)):
        with patch.object(M.socket, "create_connection", side_effect=error):
            assert M.listener_exists(4321) is expected
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", 0))
    server.listen(1)
    hidden_port = server.getsockname()[1]
    try:
        with attrs(listeners=lambda port: []):
            assert M.port_occupied(hidden_port) is True
            assert M.port_occupied(hidden_port, (hidden_port, 123)) is True
    finally:
        server.close()
    with attrs(listeners=lambda port: [("123", "IPv4", f"127.0.0.1:{port}")]):
        assert M.port_occupied(4321, (4321, 123)) is False
        assert M.port_occupied(4321, (4321, 124)) is True
        assert M.port_occupied(4321) is True
        assert M.port_occupied(6801, (4321, 123)) is True
    with attrs(listeners=lambda port: [("123", "IPv6", f"::1:{port}")]):
        assert M.port_occupied(4321, (4321, 123)) is True
    with attrs(lsof=lambda port: "p1\ntIPv4\nn127.0.0.1:4321\np2\ntIPv6\nn*:6801\n"):
        assert M.listeners(6801) == [("1", "IPv4", "127.0.0.1:4321"), ("2", "IPv6", "*:6801")]
    for result in (SimpleNamespace(returncode=2, stdout="", stderr="bad"),
                   SimpleNamespace(returncode=1, stdout="", stderr="warn")):
        with patch.object(M.subprocess, "run", return_value=result):
            try:
                M.port_occupied(4321)
            except RuntimeError:
                pass
            else:
                raise AssertionError("lsof error was not raised")
    with patch.object(M.subprocess, "run", return_value=SimpleNamespace(returncode=1, stdout="", stderr="")):
        assert M.lsof(6801) == ""
    with patch.object(M.subprocess, "run", return_value=SimpleNamespace(returncode=0, stdout="p1\n", stderr="")):
        assert M.lsof(6801) == "p1\n"
    with patch.object(M.subprocess, "run", side_effect=M.subprocess.TimeoutExpired("lsof", 10)):
        try:
            M.lsof(6801)
        except RuntimeError:
            pass
        else:
            raise AssertionError("lsof timeout was not raised")


def test_apply_route_and_tailscale():
    log, modefile = ts_case("route-ok", "ok")
    with env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile):
        state = {"last": None, "failed": None}
        M.apply_route(state, 4567)
        assert state == {"last": 4567, "failed": None}
        assert log.read_text().splitlines() == ["serve --bg --tcp=6801 tcp://127.0.0.1:4567"]
        M.apply_route(state, 4567)
        assert len(log.read_text().splitlines()) == 1
        M.apply_route(state, "off")
        assert state == {"last": "off", "failed": None}
        assert log.read_text().splitlines()[-1] == "serve --tcp=6801 off"
        M.apply_route(state, "off")
        assert len(log.read_text().splitlines()) == 2
    log, modefile = ts_case("route-absent", "absent")
    with env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile):
        state = {"last": None, "failed": None}
        _, out = capture(lambda: M.apply_route(state, "off"))
        assert state == {"last": "off", "failed": None}
        assert "failed" not in out
        assert log.read_text().splitlines() == ["serve --tcp=6801 off"]
    log, modefile = ts_case("route-fail", "fail")
    with env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile):
        state = {"last": None, "failed": None}
        _, out = capture(lambda: (M.apply_route(state, "off"), M.apply_route(state, "off")))
        assert state == {"last": None, "failed": "off"}
        assert len(log.read_text().splitlines()) == 2
        assert out.count("Tailscale serve route update failed") == 1
        modefile.write_text("ok")
        M.apply_route(state, "off")
        assert state == {"last": "off", "failed": None}
        modefile.write_text("fail")
        _, out = capture(lambda: M.apply_route(state, 4567))
        assert state == {"last": None, "failed": 4567}
        assert out.count("Tailscale serve route update failed") == 1
    log, modefile = ts_case("route-fallback", "ok")
    fallback = tmp / "fallback-tailscale"
    shutil.copy(FAKE, fallback)
    fallback.chmod(0o755)
    empty = tmp / "empty-bin"
    empty.mkdir(exist_ok=True)
    with attrs(TAILSCALE=str(fallback)), env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile, PATH=str(empty)):
        state = {"last": None, "failed": None}
        M.apply_route(state, "off")
        assert state["last"] == "off"
        assert log.read_text().strip() == "serve --tcp=6801 off"


def test_apply_route_timeout_clears_last():
    log, modefile = ts_case("route-timeout", "ok")
    with env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile):
        state = {"last": "off", "failed": None}
        with patch.object(M.subprocess, "run",
                          side_effect=M.subprocess.TimeoutExpired(["tailscale"], 10)):
            _, out = capture(lambda: M.apply_route(state, 4567))
        assert state == {"last": None, "failed": 4567}
        assert out.count("Tailscale serve route update failed") == 1
        M.apply_route(state, "off")
        assert state == {"last": "off", "failed": None}
        assert log.read_text().splitlines() == ["serve --tcp=6801 off"]


def test_start_retries_off_while_child_runs():
    base, remote, runtime, profile = new_home("startretry")
    release = tmp / "startretry.release"
    node = base / "node"
    make_node(node, """
import json, os, time
open(os.path.join(os.getcwd(), "stub.pid"), "w").write(str(os.getpid()))
print(json.dumps({"type": "orca_server_ready", "boundEndpoint": "ws://127.0.0.1:6543",
                  "health": {"pid": os.getpid()}, "secret": "SUPERSECRET"}), flush=True)
deadline = time.time() + 10
while not os.path.exists(os.environ["FAKE_TS_RELEASE"]):
    if time.time() > deadline:
        raise SystemExit(2)
    time.sleep(0.05)
""")
    log, modefile = ts_case("startretry", "failonce")
    route = {"last": 4567, "failed": None}
    with env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile, FAKE_TS_RELEASE=release), \
            attrs(listener_is_orcad=lambda *a: True):
        code, out = capture(lambda: M.start(remote, runtime, node, profile, 123, "machine", route))
    assert code == 0
    assert route == {"last": "off", "failed": None}
    assert out.count("Tailscale serve route update failed") == 1
    assert out.count("Orca listening on 0.0.0.0:6801 as PID") == 1
    assert log.read_text().splitlines() == ["serve --tcp=6801 off", "serve --tcp=6801 off"]
    assert (runtime / ".orcad-pid").read_text().strip() == (runtime / "stub.pid").read_text()


class StopMain(Exception):
    pass


def run_main(name, overrides=None, max_sleeps=None):
    base, remote, runtime, _ = new_home(name)
    (remote / "orcad-active.json").write_text(json.dumps({"active": "1.2.3+abc"}))
    (runtime / ".runtime-node").write_text("v20\n")
    events = []
    real_time = time.time

    def sleep(seconds):
        events.append(("sleep", seconds))
        if max_sleeps is not None and sum(e[0] == "sleep" for e in events) >= max_sleeps:
            raise StopMain()

    def start(*args):
        events.append(("start",))
        return 42

    values = {
        "time": SimpleNamespace(time=real_time, sleep=sleep),
        "sysctl": lambda name: "sec = 1000",
        "listener_is_orcad": lambda *a: False,
        "loopback_target": lambda *a: None,
        "port_occupied": lambda *a: False,
        "apply_route": lambda state, wanted: events.append(("route", wanted)),
        "start": start,
    }
    values.update(overrides or {})
    try:
        with env(HOME=str(base)), attrs(**values):
            with patch.object(M.subprocess, "check_output", return_value='"IOPlatformUUID" = "01234567-89AB-CDEF-0123-456789ABCDEF"'):
                try:
                    events.append(("return", M.main()))
                except StopMain:
                    pass
    finally:
        pass
    return events


def test_main_routes_and_waits():
    events = run_main("main-free")
    assert events == [("route", "off"), ("start",), ("return", 42)], events
    seen = {"count": 0}
    def listener(*args):
        seen["count"] += 1
        return seen["count"] == 1
    events = run_main("main-wild", {"listener_is_orcad": listener})
    assert events == [("route", "off"), ("sleep", 15), ("route", "off"), ("start",), ("return", 42)], events
    targets = iter([(4321, 123), (4322, 124), None])
    occupied_calls = []
    def occupied(port, target=None):
        occupied_calls.append((port, target))
        if target == (4321, 123):
            return False
        if target == (4322, 124):
            return True
        return False
    events = run_main("main-loop", {"loopback_target": lambda runtime: next(targets, None),
                                    "port_occupied": occupied})
    assert events == [("route", 4321), ("sleep", 1), ("sleep", 1), ("route", "off"), ("start",), ("return", 42)], events
    assert occupied_calls == [(6801, (4321, 123)), (6801, (4322, 124)), (6801, None)]
    answers = iter([True, False])
    events = run_main("main-occupied", {"port_occupied": lambda *a: next(answers)})
    assert events == [("sleep", 1), ("route", "off"), ("start",), ("return", 42)], events
    count = {"n": 0}
    def failing_listener(*args):
        count["n"] += 1
        if count["n"] == 1:
            raise RuntimeError("lsof failed")
        return False
    events = run_main("main-error", {"listener_is_orcad": failing_listener})
    assert events == [("sleep", 1), ("route", "off"), ("start",), ("return", 42)], events
    count = {"n": 0}
    def failing_occupied(*args):
        count["n"] += 1
        if count["n"] == 1:
            raise OSError("probe failed")
        return False
    events = run_main("main-error2", {"port_occupied": failing_occupied})
    assert events == [("sleep", 1), ("route", "off"), ("start",), ("return", 42)], events
    log, modefile = ts_case("main-route-fail", "fail")
    with env(FAKE_TS_LOG=log, FAKE_TS_MODE=modefile):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            events = run_main("main-route-fail", {"apply_route": M.apply_route})
    assert events == [("start",), ("return", 42)], events
    assert out.getvalue().count("Tailscale serve route update failed") == 1
    assert log.read_text().splitlines() == ["serve --tcp=6801 off"]


def test_main_route_change_waits_for_clear_port():
    checks = []
    def occupied(port, target=None):
        checks.append((port, target))
        if len(checks) == 1:
            return True
        if len(checks) == 2:
            raise OSError("probe failed")
        return False
    events = run_main("main-clear-port", {"port_occupied": occupied})
    assert events == [("sleep", 1), ("sleep", 1), ("route", "off"), ("start",), ("return", 42)], events
    assert checks == [(6801, None), (6801, None), (6801, None)]


for label, fn in (
    ("transaction wait 24h rule and folder newest", test_transaction),
    ("quarantine rechecks before and during moves", test_quarantine),
    ("start waits before spawning", test_start_pending_before_spawn),
    ("start recheck terminates own child and publishes nothing", test_start_recheck_terminates_child),
    ("start publishes markers without logging readiness", test_start_publishes_without_logging_secret),
    ("failure log omits child output and logs exit status", test_failure_log_omits_child_output),
    ("readiness parsing is safe and bounded", test_readiness_parsing_and_safety),
    ("loopback target requires exact verified endpoint", test_loopback_exact_target),
    ("occupancy checks lsof errors and connection probe", test_port_occupancy_and_lsof),
    ("Serve routes, dedup, off no-route and failure retry", test_apply_route_and_tailscale),
    ("Serve timeout clears last route so off retries", test_apply_route_timeout_clears_last),
    ("start retries failed off while its child runs", test_start_retries_off_while_child_runs),
    ("main waits, routes and starts despite Serve failure", test_main_routes_and_waits),
    ("main changes route only after port is verified free", test_main_route_change_waits_for_clear_port),
):
    check(label, fn)

if failures:
    raise SystemExit(1)
print("all orcad-start checks passed")
PY
