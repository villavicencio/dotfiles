#!/usr/bin/env python3
"""Start the active hal-svc Orca build under launchd after david logs in."""

import errno
import json
import os
from pathlib import Path
import re
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time


PORT = 6801
MARKERS = (".orcad-pid", ".orcad-pid-boot", ".orcad-pid-machine", ".orcad-readiness")


def sysctl(name):
    return subprocess.check_output(["/usr/sbin/sysctl", "-n", name], text=True)


def live_orcad_pid(pid):
    report = subprocess.run(
        ["/bin/ps", "-ww", "-p", str(pid), "-o", "command="],
        capture_output=True, text=True, check=False,
    )
    return any(Path(arg).name == "orcad.js" for arg in report.stdout.split())


def listener_is_orcad(port, runtime, pid=None):
    report = subprocess.run(
        ["/usr/sbin/lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-Fp", "-Ft", "-Fn"],
        capture_output=True, text=True, check=False,
    )
    listeners = []
    listener = kind = None
    for line in report.stdout.splitlines():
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
    except ConnectionRefusedError:
        return False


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
            try:
                current = path.lstat()
            except FileNotFoundError:
                continue
            if current != inspected:
                raise RuntimeError(f"Orca state changed during startup: {path.name}")
            path.rename(backup / path.name)
        print(f"Quarantined stale Orca state in {backup}", flush=True)


def start(remote, runtime, node, profile, boot, machine):
    with tempfile.TemporaryFile(mode="w+") as ready:
        child = None
        try:
            signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM})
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
                    for line in tail.decode(errors="replace").splitlines()[-5:]:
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
                        quarantine_stale(remote, runtime, profile, boot, child.pid)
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
    while True:
        active = json.loads((remote / "orcad-active.json").read_text())["active"]
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){2}\+[a-zA-Z0-9.-]+", active):
            raise ValueError("Invalid active Orca build")
        runtime = remote / f"orcad-{active}"
        runtime_node = (runtime / ".runtime-node").read_text().strip()
        if not re.fullmatch(r"[a-zA-Z0-9.-]+", runtime_node):
            raise ValueError("Invalid Orca Node runtime")
        node = remote / "runtimes" / f"node-{runtime_node}" / "bin/node"
        if not listener_exists(PORT):
            return start(remote, runtime, node, profile, boot, machine)
        if not listener_is_orcad(PORT, runtime):
            raise RuntimeError(f"Port {PORT} is occupied by a different listener")
        time.sleep(15)


if __name__ == "__main__":
    raise SystemExit(main())
