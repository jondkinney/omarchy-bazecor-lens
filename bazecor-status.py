#!/usr/bin/env python3
"""Say whether Bazecor is running: prints "running" or "stopped".

    bazecor-status.py

Bazecor sits in the tray with no window, so there is nothing on screen to look
for. What it does leave is the lock that stops a second copy starting: while it
runs, its data directory holds a symlink named SingletonLock that points at
"<hostname>-<pid>". The link is read, never followed, and Bazecor counts as
running when it names this machine and a live process of the current user.

A lock left behind by a crash names a process that is gone, so it reads as
stopped. If that process id has since been handed to something else of yours
it reads as running, which costs a set of controls that do nothing until
Bazecor is started.

The answer is always one of the two words and the exit status is always 0: the
panel has nothing better to do with an error than to treat it as stopped.
"""
import os
import re
import socket
import sys

LOCK_NAME = "SingletonLock"
# "<hostname>-<pid>". A hostname is at most 253 characters and may itself
# contain hyphens, so the process id is whatever follows the last one.
LOCK_TARGET = re.compile(r"(?P<host>[^/\x00]{1,253})-(?P<pid>[1-9][0-9]{0,9})\Z")
MAX_TARGET_BYTES = 512
MAX_PATH_BYTES = 4096


def data_directory():
    """Where Electron keeps Bazecor's data: $XDG_CONFIG_HOME/Bazecor."""
    base = os.environ.get("XDG_CONFIG_HOME", "")
    if not base.startswith("/"):
        home = os.environ.get("HOME", "")
        if not home.startswith("/"):
            return None
        base = os.path.join(home, ".config")
    path = os.path.join(base, "Bazecor")
    if len(os.fsencode(path)) > MAX_PATH_BYTES:
        return None
    return path


def lock_owner(directory):
    """The process id the lock names on this machine, or None."""
    try:
        target = os.readlink(os.path.join(directory, LOCK_NAME))
    except OSError:
        return None
    if len(os.fsencode(target)) > MAX_TARGET_BYTES:
        return None
    match = LOCK_TARGET.match(target)
    if not match or match.group("host") != socket.gethostname():
        return None
    return int(match.group("pid"))


def alive_and_ours(pid):
    try:
        return os.stat(f"/proc/{pid}").st_uid == os.geteuid()
    except OSError:
        return False


def is_running():
    directory = data_directory()
    if directory is None:
        return False
    pid = lock_owner(directory)
    return pid is not None and alive_and_ours(pid)


def main(argv):
    try:
        running = len(argv) == 1 and is_running()
    except Exception:  # noqa: BLE001 - any failure is "stopped", see above
        running = False
    sys.stdout.write("running\n" if running else "stopped\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
