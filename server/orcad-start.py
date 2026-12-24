#!/usr/bin/env python3
"""Start the active hal-svc Orca build or its Tailscale route under launchd."""

import errno
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time


PORT = 6801
MARKERS = (".orcad-pid", ".orcad-pid-boot", ".orcad-pid-machine", ".orcad-readiness")
TRANSACTION = ".orcad-activation-transaction"
TRANSACTION_QUIET = 24 * 60 * 60
TAILSCALE = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"


def sysctl(name):
    return subprocess.check_output(["/usr/sbin/sysctl", "-n", name], text=True)


def live_orcad_pid(pid):
    report = subprocess.run(
        ["/bin/ps", "-ww", "-p", str(pid), "-o", "command="],
        capture_output=True, text=True, check=False,
    )
    return any(Path(arg).name == "orcad.js" for arg in report.stdout.split())


def lsof(port):
    try:
        report = subprocess.run(
            ["/usr/sbin/lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-Fp", "-Ft", "-Fn"],
            capture_output=True, text=True, timeout=10, check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise RuntimeError("Could not inspect listening sockets") from error
    if report.returncode not in (0, 1) or (report.returncode == 1 and report.stderr.strip()):
        raise RuntimeError("Could not inspect listening sockets")
    return report.stdout


def listener_is_orcad(port, runtime, pid=None):
    listeners = []
    listener = kind = None
    for line in lsof(port).splitlines():
        if line.startswith("p"):
            listener = line[1:]
        elif line.startswith("t"):
            kind = line[1:]
        elif line.startswith("n") and kind == "IPv4" and line[1:] == f"*:{port}":
            listeners.append(listener)
    for listener in listeners:
        if not listener.isdigit() or (pid is not None and int(listener) != pid):
            continue
        identity = subprocess.run(
            ["/bin/ps", "-ww", "-p", listener, "-o", "uid=,command="],
            capture_output=True, text=True, check=False,
        ).stdout.split(maxsplit=1)
        if (
            len(identity) == 2 and identity[0] == str(os.getuid())
            and f" {runtime / 'orcad.js'} " in f" {identity[1].strip()} "
        ):
            return True
    return False


def listener_exists(port):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except OSError as error:
        return not isinstance(error, ConnectionRefusedError)


def listeners(port):
    found, pid, kind = [], None, None
    for line in lsof(port).splitlines():
        if line.startswith("p"):
            pid = line[1:]
        elif line.startswith("t"):
            kind = line[1:]
        elif line.startswith("n") and pid:
            found.append((pid, kind, line[1:]))
    return found


def readiness_target(runtime):
    try:
        fd = os.open(runtime / ".orcad-readiness", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            info = os.fstat(fd)
            raw = None
            if stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid():
                raw = b""
                while len(raw) <= 262144 and (chunk := os.read(fd, 262145 - len(raw))):
                    raw += chunk
        finally:
            os.close(fd)
    except OSError:
        return None
    if raw is None or len(raw) > 262144:
        return None
    for line in raw.decode(errors="replace").splitlines():
        try:
            data = json.loads(line)
        except ValueError:
            continue
        if not isinstance(data, dict) or data.get("type") != "orca_server_ready":
            continue
        endpoint, health = data.get("boundEndpoint"), data.get("health")
        pid = health.get("pid") if isinstance(health, dict) else None
        if (not isinstance(endpoint, str) or (health is not None and not isinstance(health, dict))
                or (pid is not None and (isinstance(pid, bool) or not isinstance(pid, int)))):
            continue
        match = re.fullmatch(r"wss?://127\.0\.0\.1:([0-9]+)(?:[/?#].*)?", endpoint)
        if match and 0 < int(match[1]) < 65536:
            return int(match[1]), pid
    return None


def loopback_target(runtime):
    ready = readiness_target(runtime)
    if ready is None:
        return None
    port, expected = ready
    entries = listeners(port)
    owners = {owner for owner, _, _ in entries}
    if len(owners) != 1 or any((kind, name) != ("IPv4", f"127.0.0.1:{port}")
                               for _, kind, name in entries):
        return None
    owner = owners.pop()
    if not owner.isdigit() or (expected is not None and int(owner) != expected):
        return None
    identity = subprocess.run(["/bin/ps", "-ww", "-p", owner, "-o", "uid=,command="],
                              capture_output=True, text=True, check=False).stdout.split(maxsplit=1)
    if (len(identity) == 2 and identity[0] == str(os.getuid())
            and f" {runtime / 'orcad.js'} " in f" {identity[1].strip()} "):
        return port, int(owner)
    return None


def port_occupied(port, target=None):
    entries = listeners(port)
    if target is None or target[0] != port or not entries:
        return bool(entries) or listener_exists(port)
    return any((owner, kind, name) != (str(target[1]), "IPv4", f"127.0.0.1:{port}")
               for owner, kind, name in entries)


def transaction_pending(remote, boot, now):
    # Pre-boot abandoned; same-boot pending until its newest timestamp is 24h old.
    path = remote / TRANSACTION
    try:
        entry = path.lstat()
    except FileNotFoundError:
        return False
    newest = entry.st_mtime
    if stat.S_ISDIR(entry.st_mode):
        for child in path.rglob("*"):
            try:
                newest = max(newest, child.lstat().st_mtime)
            except FileNotFoundError:
                pass
    return newest >= boot and now - newest < TRANSACTION_QUIET


def apply_route(state, wanted):
    if state["last"] == wanted:
        return
    args = (["serve", f"--tcp={PORT}", "off"] if wanted == "off" else
            ["serve", "--bg", f"--tcp={PORT}", f"tcp://127.0.0.1:{wanted}"])
    try:
        report = subprocess.run([shutil.which("tailscale") or TAILSCALE, *args],
                                capture_output=True, text=True, timeout=10)
        ok = report.returncode == 0 or (wanted == "off"
                                        and "serve config does not exist" in report.stderr)
    except (OSError, subprocess.TimeoutExpired):
        ok = False
    if ok:
        state.update(last=wanted, failed=None)
    elif state["failed"] != wanted:
        print("Tailscale serve route update failed; will retry", flush=True)
        state["failed"] = wanted


def atomic_write(path, value):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
        try:
            temporary.write(value.encode())
            temporary.flush()
            os.replace(temporary.name, path)
        finally:
            try:
                os.unlink(temporary.name)
            except FileNotFoundError:
                pass


def quarantine_stale(remote, runtime, profile, boot, current_pid):
    # Only the server that acquired Orca's native profile lock reaches
    # readiness. A losing launch must never touch the winner's state.
    if transaction_pending(remote, boot, time.time()):
        return False
    stale = {}
    for name in MARKERS:
        path = runtime / name
        try:
            entry = path.lstat()
        except FileNotFoundError:
            continue
        if not stat.S_ISREG(entry.st_mode) or entry.st_uid != os.getuid():
            raise ValueError(f"Unexpected Orca marker {path.name}")
        stale[path] = entry

    for path in profile.glob("o-*-*.sock"):
        match = re.fullmatch(r"o-([1-9][0-9]*)-[a-f0-9]+\.sock", path.name)
        try:
            entry = path.lstat()
        except FileNotFoundError:
            continue
        if not match or not stat.S_ISSOCK(entry.st_mode):
            continue
        if entry.st_uid != os.getuid() or entry.st_mode & 0o077:
            continue
        pid = int(match[1])
        if entry.st_mtime >= boot and (pid == current_pid or live_orcad_pid(pid)):
            continue
        with socket.socket(socket.AF_UNIX) as probe:
            probe.settimeout(1)
            if probe.connect_ex(str(path)) == errno.ECONNREFUSED:
                stale[path] = entry

    if stale:
        backup = Path(tempfile.mkdtemp(prefix="stale-startup-", dir=remote))
        for path, inspected in stale.items():
            if transaction_pending(remote, boot, time.time()):
                return False
            try:
                current = path.lstat()
            except FileNotFoundError:
                continue
            if current != inspected:
                raise RuntimeError(f"Orca state changed during startup: {path.name}")
            path.rename(backup / path.name)
        print(f"Quarantined stale Orca state in {backup}", flush=True)
    return True


def start(remote, runtime, node, profile, boot, machine):
    with tempfile.TemporaryFile(mode="w+") as ready:
        child = None
        try:
            signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM})
            if transaction_pending(remote, boot, time.time()):
                return None
            child = subprocess.Popen(
                [str(node), "--disable-wasm-trap-handler", "--wasm-max-mem-pages=1024",
                 "--max-semi-space-size=8", str(runtime / "orcad.js"),
                 "--json", "--bind", "0.0.0.0", "--port", str(PORT)],
                cwd=runtime,
                env={**os.environ, "ORCA_USER_DATA": str(profile)},
                stdout=ready,
                preexec_fn=lambda: signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM}),
            )
            signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM})
            pending = b""
            offset = 0
            for elapsed in range(61):
                if child.poll() is not None:
                    size = os.fstat(ready.fileno()).st_size
                    tail = os.pread(ready.fileno(), 65536, max(0, size - 65536))
                    if size > 65536:
                        tail = tail.partition(b"\n")[2]
                    for line in tail.decode(errors="replace").splitlines()[-5:]:
                        if '"orca_server_ready"' not in line:
                            print(f"Orca output: {line[:400]}", flush=True)
                    return child.returncode or 1
                # pread leaves the child's offset alone. Retain a partial line
                # so readiness can straddle reads or follow lengthy diagnostics.
                while chunk := os.pread(ready.fileno(), 65536, offset):
                    offset += len(chunk)
                    records, newline, pending = (pending + chunk).rpartition(b"\n")
                    if not newline:
                        continue
                    for record in records.splitlines():
                        try:
                            data = json.loads(record)
                        except ValueError:
                            continue
                        health = data.get("health") if isinstance(data, dict) else None
                        if not isinstance(health, dict) or health.get("pid") != child.pid:
                            continue
                        if not listener_is_orcad(PORT, runtime, child.pid):
                            raise RuntimeError("Orca readiness did not match the active listener")
                        if not quarantine_stale(remote, runtime, profile, boot, child.pid):
                            return None
                        if transaction_pending(remote, boot, time.time()):
                            return None
                        if child.poll() is not None or not listener_is_orcad(PORT, runtime, child.pid):
                            raise RuntimeError("Orca listener changed during startup")
                        atomic_write(runtime / ".orcad-pid-boot", f"darwin:{boot}\n{machine}\n\n")
                        atomic_write(runtime / ".orcad-pid-machine", "")
                        atomic_write(runtime / ".orcad-readiness", record.decode() + "\n")
                        atomic_write(runtime / ".orcad-pid", f"{child.pid}\n")
                        print(f"Orca listening on 0.0.0.0:{PORT} as PID {child.pid}", flush=True)
                        return child.wait()
                if elapsed < 60:
                    time.sleep(1)
            raise RuntimeError("Orca did not report readiness within 60 seconds")
        finally:
            if child is not None and child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
            signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM})


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    home = Path.home()
    remote = home / ".orca-remote"
    profile = home / ".orca"
    boot = int(re.search(r"sec\s*=\s*(\d+)", sysctl("kern.boottime"))[1])
    platform = subprocess.check_output(
        ["/usr/sbin/ioreg", "-rd1", "-c", "IOPlatformExpertDevice"], text=True
    )
    machine = re.search(r'"IOPlatformUUID"\s*=\s*"([a-fA-F0-9-]+)"', platform)[1].lower()
    route, waiting = {"last": None, "failed": None}, False
    while True:
        if transaction_pending(remote, boot, time.time()):
            if not waiting:
                print("Waiting for Orca activation transaction to clear", flush=True)
                waiting = True
            time.sleep(1)
            continue
        if waiting:
            print("Orca activation transaction cleared", flush=True)
            waiting = False
        active = json.loads((remote / "orcad-active.json").read_text())["active"]
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){2}\+[a-zA-Z0-9.-]+", active):
            raise ValueError("Invalid active Orca build")
        runtime = remote / f"orcad-{active}"
        runtime_node = (runtime / ".runtime-node").read_text().strip()
        if not re.fullmatch(r"[a-zA-Z0-9.-]+", runtime_node):
            raise ValueError("Invalid Orca Node runtime")
        node = remote / "runtimes" / f"node-{runtime_node}" / "bin/node"
        try:
            if listener_is_orcad(PORT, runtime):
                apply_route(route, "off")
                time.sleep(15)
                continue
            target = loopback_target(runtime)
            if target is None:
                apply_route(route, "off")
                if port_occupied(PORT):
                    time.sleep(1)
                    continue
            elif port_occupied(PORT, target):
                time.sleep(1)
                continue
            else:
                apply_route(route, target[0])
                time.sleep(1)
                continue
        except (RuntimeError, OSError):
            time.sleep(1)
            continue
        result = start(remote, runtime, node, profile, boot, machine)
        if result is not None:
            return result
        time.sleep(1)


if __name__ == "__main__":
    raise SystemExit(main())
