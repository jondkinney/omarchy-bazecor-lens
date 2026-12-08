#!/usr/bin/env python3
"""Say which of the drop-down's flags the running Bazecor takes: prints "all",
"toggle", "none" or "unknown".

    bazecor-flags.py

The drop-down works by launching Bazecor again with a flag, which the running
Bazecor takes over and acts on. A build from before a flag existed takes it for
an ordinary second launch and answers by bringing up its main window, so the
panel needs to know what not to send.

There is no asking Bazecor which flags it has, because asking is itself a
launch. What can be done is to look. The flags are read by Bazecor's main
script, which a packaged Bazecor keeps unpacked beside its program, and a flag
that script reads is spelled out in it. The program looked at is the one named
by Bazecor's lock (bazecor-status.py, whose reading of the lock is reused
here). That is the one that matters: whichever file a launch goes through, it
is the running Bazecor that acts on the flag.

    all      every flag the drop-down sends is there
    toggle   --toggle-lens is, and at least one of the others is not
    none     not even --toggle-lens is
    unknown  no Bazecor is running, or its main script is not where a packaged
             Bazecor keeps it (a development run, a build packed another way)

The panel offers everything on "unknown", as it would without this check. The
script is only read, and never more of it than a fixed ceiling.

The answer is always one of the four words and the exit status is always 0: the
panel has nothing better to do with an error than to treat it as "unknown".
"""
import importlib.util
import os
import stat
import sys

TOGGLE = b"--toggle-lens"
# The rest of what LensBackend.qml sends to a running Bazecor.
SETTINGS = (
    b"--lens-resize-mode",
    b"--lens-auto-show",
    b"--lens-display-time",
    b"--lens-opacity",
    b"--tray-icon",
    b"--quit",
)
# Where the main script is, from the directory the program is in.
MAIN_SCRIPT = ("resources", "app", ".webpack", "main", "index.js")
# Bazecor's is under half a megabyte.
MAX_SCRIPT_BYTES = 32 * 1024 * 1024
MAX_PATH_BYTES = 4096
CHUNK_BYTES = 1024 * 1024

O_CLOEXEC = getattr(os, "O_CLOEXEC", 0)
O_NONBLOCK = getattr(os, "O_NONBLOCK", 0)


def load_status():
    """bazecor-status.py, which sits next to this file, as a module."""
    # Nothing is to be written into the plugin's folder for this.
    sys.dont_write_bytecode = True
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location(
        "bazecor_status", os.path.join(here, "bazecor-status.py")
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def running_pid():
    """The process id of the running Bazecor, or None."""
    status = load_status()
    directory = status.data_directory()
    if directory is None:
        return None
    pid = status.lock_owner(directory)
    if pid is None or not status.alive_and_ours(pid):
        return None
    return pid


def main_script(pid):
    """Where the main script of the program that process is running would be."""
    program = os.readlink(f"/proc/{pid}/exe")
    if not program.startswith("/"):
        return None
    path = os.path.join(os.path.dirname(program), *MAIN_SCRIPT)
    if len(os.fsencode(path)) > MAX_PATH_BYTES:
        return None
    return path


def read_bounded(path):
    """The file's bytes, or None if it is not a regular file of a sane size."""
    # O_NONBLOCK so that a FIFO at the path returns at once instead of waiting
    # for a writer. It is then turned down for not being a regular file.
    fd = os.open(path, os.O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_SCRIPT_BYTES:
            return None
        chunks = []
        remaining = MAX_SCRIPT_BYTES + 1
        while remaining > 0:
            chunk = os.read(fd, min(CHUNK_BYTES, remaining))
            if not chunk:
                break
            chunks.append(chunk)
            remaining -= len(chunk)
        if remaining <= 0:
            return None
        return b"".join(chunks)
    finally:
        os.close(fd)


def support(script):
    if TOGGLE not in script:
        return "none"
    return "all" if all(flag in script for flag in SETTINGS) else "toggle"


def answer():
    pid = running_pid()
    if pid is None:
        return "unknown"
    path = main_script(pid)
    if path is None:
        return "unknown"
    script = read_bounded(path)
    return "unknown" if script is None else support(script)


def main(argv):
    try:
        word = answer() if len(argv) == 1 else "unknown"
    except Exception:  # noqa: BLE001 - any failure is "unknown", see above
        word = "unknown"
    sys.stdout.write(word + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
