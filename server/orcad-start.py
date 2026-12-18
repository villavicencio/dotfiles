#!/usr/bin/env python3
"""Start the active hal-svc Orca build under launchd after david logs in."""

import errno
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import tempfile
import time


PORT = 6801
MARKERS = (".orcad-pid", ".orcad-pid-boot", ".orcad-pid-machine", ".orcad-readiness")


def sysctl(name):
    return subprocess.check_output(["/usr/sbin/sysctl", "-n", name], text=True)


def process_exists(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    return True


def orcad_process_exists(pid, runtime):
    if not process_exists(pid):
        return False
    report = subprocess.run(
        ["/bin/ps", "-ww", "-p", str(pid), "-o", "command="],
        capture_output=True, text=True, check=False,
    )
    if report.returncode != 0:
        return process_exists(pid)
    return f" {runtime / 'orcad.js'} " in f" {report.stdout.strip()} "


def listener_exists(port):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except ConnectionRefusedError:
        return False


def atomic_write(path, value):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
        temporary.write(value.encode())
        temporary.flush()
        os.replace(temporary.name, path)


def quarantine_stale(remote, runtime, profile, boot):
    marker = runtime / ".orcad-pid"
    if marker.exists():
        pid = int(marker.read_text().strip())
        if pid <= 1:
            raise ValueError("Invalid Orca PID marker")
        boot_marker = runtime / ".orcad-pid-boot"
        recorded_boot = boot_marker.read_text().partition("\n")[0] if boot_marker.exists() else ""
        if recorded_boot and not re.fullmatch(r"darwin:[0-9]+", recorded_boot):
            raise ValueError("Invalid Orca boot marker")
        if recorded_boot in ("", f"darwin:{boot}") and orcad_process_exists(pid, runtime):
            return False

    stale = [runtime / name for name in MARKERS if (runtime / name).exists()]
    for path in profile.glob("o-*-*.sock"):
        match = re.fullmatch(r"o-([1-9][0-9]*)-[a-f0-9]+\.sock", path.name)
        entry = path.lstat()
        if not match or not stat.S_ISSOCK(entry.st_mode) or entry.st_uid != os.getuid():
            continue
        if entry.st_mtime >= boot and process_exists(int(match[1])):
            continue
        with socket.socket(socket.AF_UNIX) as probe:
            probe.settimeout(1)
            if probe.connect_ex(str(path)) == errno.ECONNREFUSED:
                stale.append(path)

    if any(path.is_symlink() or path.lstat().st_uid != os.getuid() for path in stale):
        raise ValueError("Refusing to move unowned or symlinked Orca state")
    if stale:
        if listener_exists(PORT):
            return False
        backup = Path(tempfile.mkdtemp(prefix="stale-startup-", dir=remote))
        for path in stale:
            path.rename(backup / path.name)
        print(f"Quarantined {len(stale)} stale Orca entries in {backup}", flush=True)
    return True


def start(runtime, node, profile, boot, machine):
    with tempfile.TemporaryFile(mode="w+") as ready:
        child = subprocess.Popen(
            [str(node), "--disable-wasm-trap-handler", "--wasm-max-mem-pages=1024",
             "--max-semi-space-size=8", str(runtime / "orcad.js"),
             "--json", "--bind", "127.0.0.1", "--port", str(PORT)],
            cwd=runtime,
            env={**os.environ, "ORCA_USER_DATA": str(profile)},
            stdout=ready,
        )
        for _ in range(60):
            if child.poll() is not None:
                return child.returncode or 1
            # pread does not move the child's output position on the shared descriptor.
            output = os.pread(ready.fileno(), 65536, 0).decode(errors="replace")
            for line in output.splitlines():
                try:
                    data = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(data, dict) or (data.get("health") or {}).get("pid") != child.pid:
                    continue
                if not listener_exists(PORT):
                    continue
                atomic_write(runtime / ".orcad-pid-boot", f"darwin:{boot}\n{machine}\n\n")
                atomic_write(runtime / ".orcad-pid-machine", "")
                atomic_write(runtime / ".orcad-readiness", line + "\n")
                atomic_write(runtime / ".orcad-pid", f"{child.pid}\n")
                print(f"Orca listening on 127.0.0.1:{PORT} as PID {child.pid}", flush=True)
                return child.wait()
            time.sleep(1)
        child.terminate()
        try:
            child.wait(timeout=10)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()
        raise RuntimeError("Orca did not report readiness within 60 seconds")


def main():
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
        # A desktop-initiated start may already own the port. Orca itself also
        # enforces one process per profile and reclaims its own dead instance lock.
        if not listener_exists(PORT) and quarantine_stale(remote, runtime, profile, boot):
            return start(runtime, node, profile, boot, machine)
        time.sleep(15)


if __name__ == "__main__":
    raise SystemExit(main())
