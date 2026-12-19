"""Exercise the real lock and exec with two overlapping processes, without Qwen."""

from pathlib import Path
import selectors
import subprocess
import sys
import tempfile


helper = Path(__file__).resolve().parents[1] / "helpers" / "hal_qwen_lead.py"
with tempfile.TemporaryDirectory() as state:
    command = [
        sys.executable, "-c",
        "import pathlib, runpy, sys; "
        "sys.exit(runpy.run_path(sys.argv[1])['run'](pathlib.Path(sys.argv[2]), sys.argv[3:]))",
        str(helper), str(Path(state) / "reservation"),
    ]
    with subprocess.Popen(
        command + [sys.executable, "-uc", "print('ready'); input()"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE,
    ) as lead, selectors.DefaultSelector() as ready:
        try:
            ready.register(lead.stdout, selectors.EVENT_READ)
            assert ready.select(timeout=5) and lead.stdout.readline() == b"ready\n"
            busy = subprocess.run(command + ["/usr/bin/false"], capture_output=True, timeout=5)
            assert busy.returncode == 75 and b"Use hosted OpenCode Go" in busy.stderr
        finally:
            if lead.poll() is None:
                lead.kill()
            lead.wait(timeout=5)

    missing = subprocess.run(command + [str(Path(state) / "missing")], capture_output=True, timeout=5)
    assert missing.returncode == 1 and b"FileNotFoundError" in missing.stderr
    subprocess.run(command + ["/usr/bin/true"], check=True, timeout=5)
    subprocess.run(command + ["/usr/bin/true"], check=True, timeout=5)

print("PASS: one Lead admitted, busy contender refused, crash and failed exec release the slot")
