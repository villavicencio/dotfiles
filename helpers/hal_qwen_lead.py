#!/usr/bin/env python3
"""Run a foreground Lead with the single local Qwen slot on hal."""

import fcntl
import os
from pathlib import Path
import pwd
import socket
import stat
import sys


def run(directory, command):
    directory.mkdir(mode=0o700, exist_ok=True)
    owner = os.getuid()
    directory_fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(directory_fd)
        if info.st_uid != owner or stat.S_IMODE(info.st_mode) != 0o700:
            raise PermissionError("reservation directory must be private and owned by the launcher")
        lock = os.open("slot", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK,
                       0o600, dir_fd=directory_fd)
    finally:
        os.close(directory_fd)

    try:
        info = os.fstat(lock)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != owner
                or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1):
            raise PermissionError("unsafe reservation file")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Qwen Lead slot busy. Use hosted OpenCode Go.", file=sys.stderr)
            return 75

        # The Lead itself owns the descriptor, including after a caller disconnects.
        os.set_inheritable(lock, True)
        os.execvp(command[0], command)
    finally:
        os.close(lock)


if __name__ == "__main__":
    account = pwd.getpwuid(os.getuid())
    if socket.gethostname().partition(".")[0] != "hal" or account.pw_name != "david":
        sys.exit("Run the Qwen Lead launcher on hal as david.")
    if len(sys.argv) < 2:
        sys.exit("Usage: OPENCODE_CONFIG_CONTENT='{\"model\":\"<local-model>\"}' python3 ~/Projects/Personal/dotfiles/helpers/hal_qwen_lead.py opencode --standalone")
    try:
        sys.exit(run(Path(account.pw_dir) / ".qwen-lead", sys.argv[1:]))
    except OSError as error:
        sys.exit(f"Qwen Lead launch failed: {error}")
