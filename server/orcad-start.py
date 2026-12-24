#!/usr/bin/env python3
"""Start the active managed Orca build or relay it under launchd."""

from contextlib import suppress
import errno
import json
import os
from pathlib import Path
import re
import select
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time


PORT = 6801
MARKERS = (".orcad-pid", ".orcad-pid-boot", ".orcad-pid-machine", ".orcad-readiness")
TRANSACTION = ".orcad-activation-transaction"
TRANSACTION_QUIET = 24 * 60 * 60


def sysctl(name):
    return subprocess.check_output(["/usr/sbin/sysctl", "-n", name], text=True)


def live_orcad_pid(pid):
    report = subprocess.run(
        ["/bin/ps", "-ww", "-p", str(pid), "-o", "command="],
        capture_output=True, text=True, check=False,
    )
    return any(Path(arg).name == "orcad.js" for arg in report.stdout.split())


def listeners(port):
    report = subprocess.run(
        ["/usr/sbin/lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-Fp", "-Ft", "-Fn"],
        capture_output=True, text=True, check=False,
    )
    found, pid, kind = [], None, None
    for line in report.stdout.splitlines():
        if line.startswith("p"):
            pid = line[1:]
        elif line.startswith("t"):
            kind = line[1:]
        elif line.startswith("n") and pid:
            found.append((pid, kind, line[1:]))
    return found


def same_orcad(pid, runtime, expected=None):
    if not pid.isdigit() or (expected is not None and int(pid) != expected):
        return False
    report = subprocess.run(
        ["/bin/ps", "-ww", "-p", pid, "-o", "uid=,command="],
        capture_output=True, text=True, check=False,
    ).stdout.split(maxsplit=1)
    return (len(report) == 2 and report[0] == str(os.getuid())
            and f" {runtime / 'orcad.js'} " in f" {report[1].strip()} ")


def wildcard_orcad(port, runtime, pid=None):
    return any(
        kind == "IPv4" and name == f"*:{port}" and same_orcad(owner, runtime, pid)
        for owner, kind, name in listeners(port)
    )


def readiness_target(runtime):
    try:
        raw = (runtime / ".orcad-readiness").read_bytes()
    except OSError:
        return None
    if not raw or len(raw) > 256 * 1024:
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
        if (not isinstance(endpoint, str)
                or (health is not None and not isinstance(health, dict))
                or (pid is not None and (isinstance(pid, bool) or not isinstance(pid, int)))):
            continue
        match = re.fullmatch(r"wss?://(127\.0\.0\.1|localhost|\[::1\]):([0-9]+)(?:[/?#].*)?", endpoint)
        if match and 0 < int(match[2]) < 65536:
            return match[1].strip("[]"), int(match[2]), pid
    return None


def loopback_target(runtime):
    target = readiness_target(runtime)
    if target is None:
        return None
    host, port, pid = target
    entries = listeners(port)
    loopbacks = (f"127.0.0.1:{port}", f"[::1]:{port}", f"localhost:{port}")
    owners = {owner for owner, _, _ in entries}
    if not entries or any(name not in loopbacks for _, _, name in entries) or len(owners) != 1:
        return None
    owner = owners.pop()
    return (host, port, int(owner)) if same_orcad(owner, runtime, pid) else None


def transaction_pending(remote, boot, now):
    # Pre-boot transactions are abandoned; a same-boot one stays pending until unchanged for a
    # day, so a slow update is never interrupted and a crashed updater cannot fence launchd.
    path = remote / TRANSACTION
    try:
        entry = path.lstat()
    except FileNotFoundError:
        return False
    newest = entry.st_mtime
    if stat.S_ISDIR(entry.st_mode):
        for root, dirs, files in os.walk(path):
            for name in dirs + files:
                try:
                    newest = max(newest, os.lstat(os.path.join(root, name)).st_mtime)
                except FileNotFoundError:
                    pass
    return newest >= boot and now - newest < TRANSACTION_QUIET


def tailscale_ip():
    report = subprocess.check_output(["/sbin/ifconfig", "-a"], text=True)
    for ip in re.findall(r"\binet\s+(\d+\.\d+\.\d+\.\d+)\b", report):
        if ip.startswith("100.") and 64 <= int(ip.split(".")[1]) <= 127:
            return ip
    return None


def close_sockets(socks):
    for sock in socks:
        if sock is not None:
            with suppress(OSError):
                sock.shutdown(socket.SHUT_RDWR)
            with suppress(OSError):
                sock.close()


class Relay:
    def __init__(self, bind_host, target):
        self.identity, self.target = target, target[:2]
        self.stop = threading.Event()
        self.lock = threading.Lock()
        self.sockets = set()
        self.listener = socket.create_server((bind_host, PORT), backlog=16)
        self.listener.settimeout(0.25)
        self.thread = threading.Thread(target=self._accept, daemon=True)
        self.thread.start()

    def _track(self, sock, add=True):
        with self.lock:
            (self.sockets.add if add else self.sockets.discard)(sock)

    def _accept(self):
        while not self.stop.is_set():
            try:
                client, _ = self.listener.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            if self.stop.is_set():
                client.close()
                break
            self._track(client)
            threading.Thread(target=self._bridge, args=(client,), daemon=True).start()

    def _bridge(self, client):
        upstream = None
        try:
            upstream = socket.create_connection(self.target, timeout=5)
            self._track(upstream)
            while not self.stop.is_set():
                readable, _, _ = select.select([client, upstream], [], [], 0.25)
                for source in readable:
                    data = source.recv(65536)
                    if not data:
                        return
                    (upstream if source is client else client).sendall(data)
        except OSError:
            pass
        finally:
            for sock in (client, upstream):
                if sock is not None:
                    self._track(sock, False)
            close_sockets((client, upstream))

    def close(self):
        self.stop.set()
        close_sockets((self.listener,))
        self.thread.join(timeout=2)
        with self.lock:
            close_sockets(list(self.sockets))


def close_relay(relay):
    if relay is not None:
        relay.close()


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
        if transaction_pending(remote, boot, time.time()):
            return False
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
                        if not wildcard_orcad(PORT, runtime, child.pid):
                            raise RuntimeError("Orca readiness did not match the active listener")
                        if not quarantine_stale(remote, runtime, profile, boot, child.pid):
                            return None
                        if child.poll() is not None or not wildcard_orcad(PORT, runtime, child.pid):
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
    remote, profile = home / ".orca-remote", home / ".orca"
    boot = int(re.search(r"sec\s*=\s*(\d+)", sysctl("kern.boottime"))[1])
    platform = subprocess.check_output(
        ["/usr/sbin/ioreg", "-rd1", "-c", "IOPlatformExpertDevice"], text=True
    )
    machine = re.search(r'"IOPlatformUUID"\s*=\s*"([a-fA-F0-9-]+)"', platform)[1].lower()
    relay, waiting = None, False
    while True:
        if transaction_pending(remote, boot, time.time()):
            relay = close_relay(relay)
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

        if wildcard_orcad(PORT, runtime):
            relay = close_relay(relay)
            time.sleep(15)
            continue

        target = loopback_target(runtime)
        if target is not None:
            if relay is not None and relay.identity != target:
                relay = close_relay(relay)
            if relay is None:
                bind_host = tailscale_ip()
                if bind_host is not None:
                    try:
                        relay = Relay(bind_host, target)
                        print(f"Relaying {bind_host}:{PORT} to {target[0]}:{target[1]}", flush=True)
                    except OSError:
                        relay = None
            time.sleep(1)
            continue

        relay = close_relay(relay)
        if listeners(PORT):
            time.sleep(1)
            continue

        result = start(remote, runtime, node, profile, boot, machine)
        if result is not None:
            return result
        waiting = True
        print("Waiting for Orca activation transaction to clear", flush=True)
        time.sleep(1)


if __name__ == "__main__":
    raise SystemExit(main())
