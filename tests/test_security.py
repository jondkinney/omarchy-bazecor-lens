#!/usr/bin/env python3
import contextlib
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parent.parent


def load_module(name, filename):
    spec = importlib.util.spec_from_file_location(name, ROOT / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


installer = load_module("bazecor_installer", "install-bazecor.py")
set_flag = load_module("bazecor_set_flag", "set-flag.py")
resolver = load_module("bazecor_resolver", "resolve-command.py")
status = load_module("bazecor_status", "bazecor-status.py")
flags = load_module("bazecor_flags", "bazecor-flags.py")


class InstallerTests(unittest.TestCase):
    def private_home(self, root):
        home = Path(root, "home")
        home.mkdir(mode=0o700)
        return home

    def test_local_source_installs_exact_verified_inode(self):
        with tempfile.TemporaryDirectory() as root:
            home = self.private_home(root)
            source = Path(root, "Bazecor.AppImage")
            payload = b"test AppImage bytes"
            source.write_bytes(payload)
            source.chmod(0o600)

            with (
                mock.patch.dict(os.environ, {"HOME": str(home)}),
                mock.patch.object(installer, "BAZECOR_SHA256", hashlib.sha256(payload).hexdigest()),
                mock.patch.object(installer, "MAX_APPIMAGE_BYTES", len(payload)),
                mock.patch.object(installer, "update_desktop_database"),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                installer.main(["install-bazecor.sh", str(source)])

            installed = home / ".local/share/bazecor/Bazecor.AppImage"
            launcher = home / ".local/share/applications/bazecor.desktop"
            command = home / ".local/bin/bazecor"
            self.assertEqual(installed.read_bytes(), payload)
            self.assertEqual(stat.S_IMODE(installed.stat().st_mode), 0o755)
            self.assertTrue(command.is_symlink())
            self.assertEqual(os.readlink(command), str(installed))
            self.assertIn(f'Exec="{installed}"', launcher.read_text())
            self.assertFalse(
                any(path.name.startswith(".Bazecor.AppImage.") for path in installed.parent.iterdir())
            )
            self.assertFalse(
                any(path.name.startswith(".bazecor.desktop.") for path in launcher.parent.iterdir())
            )

    def test_copy_accepts_exact_limit_and_rejects_limit_plus_one(self):
        with tempfile.TemporaryDirectory() as root:
            destination = Path(root, "destination")
            destination.mkdir()
            directory_fd = os.open(destination, os.O_RDONLY | os.O_DIRECTORY)
            try:
                for size, accepted in ((4, True), (5, False)):
                    source = Path(root, f"source-{size}")
                    source.write_bytes(b"x" * size)
                    source.chmod(0o600)
                    output_fd = os.open(
                        destination / f"output-{size}",
                        os.O_RDWR | os.O_CREAT | os.O_EXCL,
                        0o600,
                    )
                    try:
                        with mock.patch.object(installer, "MAX_APPIMAGE_BYTES", 4):
                            if accepted:
                                installer.copy_source_once(str(source), output_fd)
                            else:
                                with self.assertRaises(installer.InstallError):
                                    installer.copy_source_once(str(source), output_fd)
                    finally:
                        os.close(output_fd)
            finally:
                os.close(directory_fd)

    def test_local_source_rejects_symlink_and_fifo_without_blocking(self):
        with tempfile.TemporaryDirectory() as root:
            target = Path(root, "target")
            target.write_bytes(b"bytes")
            target.chmod(0o600)
            symlink = Path(root, "symlink")
            symlink.symlink_to(target)
            fifo = Path(root, "fifo")
            os.mkfifo(fifo)
            output = Path(root, "output")
            output_fd = os.open(output, os.O_RDWR | os.O_CREAT | os.O_EXCL, 0o600)
            try:
                for source in (symlink, fifo):
                    with self.assertRaises(installer.InstallError):
                        installer.copy_source_once(str(source), output_fd)
            finally:
                os.close(output_fd)

    def test_destination_parent_symlink_is_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            home = self.private_home(root)
            elsewhere = Path(root, "elsewhere")
            elsewhere.mkdir()
            (home / ".local").symlink_to(elsewhere)
            with mock.patch.dict(os.environ, {"HOME": str(home)}):
                _, home_fd = installer.open_home()
                try:
                    with self.assertRaises(installer.InstallError):
                        installer.open_destinations(home_fd)
                finally:
                    os.close(home_fd)

    def test_redirect_escape_is_rejected_before_second_request(self):
        class Response:
            reason = "Found"

            def __init__(self, location):
                self.status = 302
                self.location = location

            def getheader(self, name):
                return self.location if name == "Location" else None

            def close(self):
                pass

        calls = []

        class Connection:
            sock = None

            def __init__(self, host, port, **kwargs):
                calls.append((host, port))

            def request(self, *args, **kwargs):
                pass

            def getresponse(self):
                if len(calls) == 1:
                    return Response("https://release-assets.githubusercontent.com/second-hop")
                return Response("https://evil.example/payload")

            def close(self):
                pass

        with tempfile.TemporaryFile() as output:
            with mock.patch.object(installer.http.client, "HTTPSConnection", Connection):
                with self.assertRaises(installer.InstallError):
                    installer.download_into(output.fileno())
        self.assertEqual(
            calls,
            [("github.com", 443), ("release-assets.githubusercontent.com", 443)],
        )

    def test_network_stream_is_stopped_at_limit_plus_one(self):
        class Response:
            status = 200
            reason = "OK"

            def __init__(self):
                self.payload = bytearray(b"12345")

            def getheader(self, name):
                return None

            def read(self, amount):
                chunk = bytes(self.payload[:amount])
                del self.payload[:amount]
                return chunk

            def close(self):
                pass

        class Connection:
            sock = None

            def __init__(self, *args, **kwargs):
                pass

            def request(self, *args, **kwargs):
                pass

            def getresponse(self):
                return Response()

            def close(self):
                pass

        with tempfile.TemporaryFile() as output:
            with (
                mock.patch.object(installer, "MAX_APPIMAGE_BYTES", 4),
                mock.patch.object(installer.http.client, "HTTPSConnection", Connection),
            ):
                with self.assertRaises(installer.InstallError):
                    installer.download_into(output.fileno())

    def test_failed_download_removes_its_staging_inode(self):
        with tempfile.TemporaryDirectory() as root:
            directory_fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)

            def download_bad_bytes(destination_fd):
                installer.write_all(destination_fd, b"bad")

            try:
                with (
                    mock.patch.object(installer, "download_into", download_bad_bytes),
                    mock.patch.object(installer, "BAZECOR_SHA256", "0" * 64),
                ):
                    with self.assertRaises(installer.InstallError):
                        installer.publish_staged_appimage(directory_fd, None)
                self.assertEqual(os.listdir(root), [])
            finally:
                os.close(directory_fd)

    def test_launcher_detects_replacement_after_publication(self):
        with tempfile.TemporaryDirectory() as root:
            directory_fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
            real_replace = installer.os.replace

            def replace_then_attack(source, destination, **kwargs):
                real_replace(source, destination, **kwargs)
                os.unlink(destination, dir_fd=directory_fd)
                attacker_fd = os.open(
                    destination,
                    os.O_WRONLY | os.O_CREAT | os.O_EXCL,
                    0o600,
                    dir_fd=directory_fd,
                )
                os.close(attacker_fd)

            try:
                with mock.patch.object(installer.os, "replace", replace_then_attack):
                    with self.assertRaises(installer.InstallError):
                        installer.publish_launcher(directory_fd, b"safe launcher\n")
            finally:
                os.close(directory_fd)


class SetFlagTests(unittest.TestCase):
    def make_config(self, root, mode=0o644):
        config_home = Path(root, "config")
        directory = config_home / "omarchy"
        directory.mkdir(parents=True)
        path = directory / "shell.json"
        path.write_text(
            json.dumps(
                {
                    "plugins": [
                        {
                            "id": set_flag.PLUGIN_ID,
                            "floatOverlay": True,
                        }
                    ]
                }
            )
        )
        path.chmod(mode)
        return config_home, path

    def test_updates_owned_regular_config_and_preserves_mode(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, path = self.make_config(root)
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}):
                set_flag.main(["set-flag.py", "floatOverlay", "false"])
            self.assertFalse(json.loads(path.read_text())["plugins"][0]["floatOverlay"])
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o644)

    def test_every_switch_is_wired_everywhere(self):
        # A switch exists in four places: the manifest, the panel that shows
        # it, the helper allowed to write it, and the service that reads it.
        # One missed and the switch silently does nothing.
        service = json.loads((ROOT / "manifest.json").read_text())["service"]
        declared = {entry["key"] for entry in service["schema"]}
        self.assertEqual(declared, set(service["defaults"]))
        self.assertEqual(declared, set_flag.ALLOWED_KEYS)
        panel = (ROOT / "LensControls.qml").read_text()
        self.assertEqual(declared, set(re.findall(r'\bkey: "(\w+)"', panel)))
        reader = (ROOT / "Service.qml").read_text()
        self.assertEqual(declared, set(re.findall(r'\bsetting\("(\w+)", true\)', reader)))

    def test_rejects_unsafe_config_mode(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, path = self.make_config(root, mode=0o666)
            before = path.read_bytes()
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}):
                with self.assertRaises(SystemExit):
                    set_flag.main(["set-flag.py", "floatOverlay", "false"])
            self.assertEqual(path.read_bytes(), before)

    def test_rejects_symlink_and_fifo(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, path = self.make_config(root)
            target = path.with_name("target.json")
            path.replace(target)
            path.symlink_to(target)
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}):
                with self.assertRaises(SystemExit):
                    set_flag.main(["set-flag.py", "floatOverlay", "false"])

            path.unlink()
            os.mkfifo(path)
            with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}):
                with self.assertRaises(SystemExit):
                    set_flag.main(["set-flag.py", "floatOverlay", "false"])

    def test_detects_replacement_after_publication(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, path = self.make_config(root)
            real_replace = set_flag.os.replace

            def replace_then_attack(source, destination, **kwargs):
                real_replace(source, destination, **kwargs)
                directory_fd = kwargs["dst_dir_fd"]
                os.unlink(destination, dir_fd=directory_fd)
                attacker_fd = os.open(
                    destination,
                    os.O_WRONLY | os.O_CREAT | os.O_EXCL,
                    0o600,
                    dir_fd=directory_fd,
                )
                os.close(attacker_fd)

            with (
                mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}),
                mock.patch.object(set_flag.os, "replace", replace_then_attack),
            ):
                with self.assertRaises(SystemExit):
                    set_flag.main(["set-flag.py", "floatOverlay", "false"])


class ResolverTests(unittest.TestCase):
    def test_output_is_bounded_and_shell_syntax_is_rejected(self):
        self.assertEqual(resolver.main(["resolve-command.py", "sh;id"]), 1)
        self.assertEqual(
            resolver.main(["resolve-command.py", "x" * (resolver.MAX_COMMAND_CHARS + 1)]),
            1,
        )

    def test_resolves_one_executable_path(self):
        completed = subprocess.run(
            [sys.executable, ROOT / "resolve-command.py", "python3"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        self.assertEqual(completed.returncode, 0)
        value = completed.stdout
        self.assertLessEqual(len(value), resolver.MAX_OUTPUT_BYTES + 1)
        self.assertTrue(value.startswith(b"/"))
        self.assertEqual(value.count(b"\n"), 1)


class StatusTests(unittest.TestCase):
    def profile(self, root):
        config_home = Path(root, "config")
        (config_home / "Bazecor").mkdir(parents=True)
        return config_home

    def answer(self, config_home, argv=("bazecor-status.py",)):
        out = io.StringIO()
        with (
            mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}),
            contextlib.redirect_stdout(out),
        ):
            self.assertEqual(status.main(list(argv)), 0)
        return out.getvalue()

    def lock(self, config_home, target):
        os.symlink(target, config_home / "Bazecor" / status.LOCK_NAME)

    def test_a_lock_naming_a_live_process_of_ours_is_running(self):
        with tempfile.TemporaryDirectory() as root:
            config_home = self.profile(root)
            self.lock(config_home, f"{status.socket.gethostname()}-{os.getpid()}")
            self.assertEqual(self.answer(config_home), "running\n")

    def test_no_lock_is_stopped(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertEqual(self.answer(self.profile(root)), "stopped\n")

    def test_a_lock_left_by_a_process_that_is_gone_is_stopped(self):
        child = subprocess.Popen([sys.executable, "-c", "pass"])
        child.wait()
        with tempfile.TemporaryDirectory() as root:
            config_home = self.profile(root)
            self.lock(config_home, f"{status.socket.gethostname()}-{child.pid}")
            self.assertEqual(self.answer(config_home), "stopped\n")

    def test_a_lock_from_another_machine_or_user_is_stopped(self):
        with tempfile.TemporaryDirectory() as root:
            config_home = self.profile(root)
            self.lock(config_home, f"some-other-host-{os.getpid()}")
            self.assertEqual(self.answer(config_home), "stopped\n")
        if os.geteuid() != 0:
            with tempfile.TemporaryDirectory() as root:
                config_home = self.profile(root)
                # Process 1 is always alive and never ours.
                self.lock(config_home, f"{status.socket.gethostname()}-1")
                self.assertEqual(self.answer(config_home), "stopped\n")

    def test_the_lock_is_read_and_never_followed(self):
        with tempfile.TemporaryDirectory() as root:
            config_home = self.profile(root)
            # A real file at the lock's name is not a lock, whatever it holds.
            (config_home / "Bazecor" / status.LOCK_NAME).write_text(
                f"{status.socket.gethostname()}-{os.getpid()}"
            )
            self.assertEqual(self.answer(config_home), "stopped\n")

    def test_malformed_and_oversized_targets_are_stopped(self):
        host = status.socket.gethostname()
        for target in (
            f"{host}-",
            f"{host}-0",
            f"{host}-{os.getpid()}x",
            f"{host}-{os.getpid()}/../1",
            f"{host}-99999999999",
            "x" * (status.MAX_TARGET_BYTES + 1),
        ):
            with self.subTest(target=target[:40]), tempfile.TemporaryDirectory() as root:
                config_home = self.profile(root)
                self.lock(config_home, target)
                self.assertEqual(self.answer(config_home), "stopped\n")

    def test_arguments_and_a_relative_config_home_are_stopped(self):
        with tempfile.TemporaryDirectory() as root:
            config_home = self.profile(root)
            self.lock(config_home, f"{status.socket.gethostname()}-{os.getpid()}")
            self.assertEqual(self.answer(config_home, ("bazecor-status.py", "extra")), "stopped\n")
        out = io.StringIO()
        with (
            mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": "relative", "HOME": "also-relative"}),
            contextlib.redirect_stdout(out),
        ):
            self.assertEqual(status.main(["bazecor-status.py"]), 0)
        self.assertEqual(out.getvalue(), "stopped\n")

    def test_the_script_itself_runs_and_says_one_word(self):
        with tempfile.TemporaryDirectory() as root:
            config_home = self.profile(root)
            self.lock(config_home, f"{status.socket.gethostname()}-{os.getpid()}")
            completed = subprocess.run(
                [ROOT / "bazecor-status.py"],
                env={**os.environ, "XDG_CONFIG_HOME": str(config_home)},
                stdout=subprocess.PIPE,
                check=False,
            )
        self.assertEqual(completed.returncode, 0)
        self.assertEqual(completed.stdout, b"running\n")


class FlagSupportTests(unittest.TestCase):
    # What Bazecor's main script holds of the flags, by build.
    EVERY_FLAG = b";".join([flags.TOGGLE, *flags.SETTINGS])
    BEFORE_THE_SETTINGS = b'case "--toggle-lens":toggle();case "--hidden":'
    BEFORE_ANY = b'if(argv.includes("--hidden"))start()'

    def stand_in(self, root, script):
        """A running program called Bazecor with that main script beside it,
        and the lock a Bazecor would hold. Returns the profile and the process."""
        program_dir = Path(root, "opt", "Bazecor")
        program_dir.mkdir(parents=True)
        program = program_dir / "Bazecor"
        shutil.copy(shutil.which("sleep"), program)
        program.chmod(0o700)
        if script is not None:
            script_path = program_dir.joinpath(*flags.MAIN_SCRIPT)
            script_path.parent.mkdir(parents=True)
            script_path.write_bytes(script)
        try:
            process = subprocess.Popen([program, "60"])
        except OSError as err:
            self.skipTest(f"cannot run a program from the temporary directory: {err}")
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        config_home = Path(root, "config")
        (config_home / "Bazecor").mkdir(parents=True)
        os.symlink(
            f"{socket.gethostname()}-{process.pid}",
            config_home / "Bazecor" / status.LOCK_NAME,
        )
        return config_home, program_dir

    def answer(self, config_home, argv=("bazecor-flags.py",)):
        out = io.StringIO()
        with (
            mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config_home)}),
            contextlib.redirect_stdout(out),
        ):
            self.assertEqual(flags.main(list(argv)), 0)
        return out.getvalue()

    def test_the_running_build_is_told_by_its_main_script(self):
        for script, expected in (
            (self.EVERY_FLAG, "all\n"),
            (self.BEFORE_THE_SETTINGS, "toggle\n"),
            (self.BEFORE_ANY, "none\n"),
            (b"", "none\n"),
            (None, "unknown\n"),
        ):
            with self.subTest(expected=expected), tempfile.TemporaryDirectory() as root:
                config_home, _ = self.stand_in(root, script)
                self.assertEqual(self.answer(config_home), expected)

    def test_one_missing_setting_flag_is_enough_to_withhold_them_all(self):
        for missing in flags.SETTINGS:
            script = b";".join([flags.TOGGLE, *(f for f in flags.SETTINGS if f != missing)])
            self.assertEqual(flags.support(script), "toggle", missing)
        self.assertEqual(flags.support(b";".join(flags.SETTINGS)), "none")

    def test_no_running_bazecor_is_unknown(self):
        with tempfile.TemporaryDirectory() as root:
            config_home = Path(root, "config")
            (config_home / "Bazecor").mkdir(parents=True)
            self.assertEqual(self.answer(config_home), "unknown\n")

    def test_an_oversized_script_and_a_fifo_are_unknown_without_blocking(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, _ = self.stand_in(root, self.EVERY_FLAG)
            with mock.patch.object(flags, "MAX_SCRIPT_BYTES", len(self.EVERY_FLAG) - 1):
                self.assertEqual(self.answer(config_home), "unknown\n")
            with mock.patch.object(flags, "MAX_SCRIPT_BYTES", len(self.EVERY_FLAG)):
                self.assertEqual(self.answer(config_home), "all\n")
        with tempfile.TemporaryDirectory() as root:
            config_home, program_dir = self.stand_in(root, None)
            script_path = program_dir.joinpath(*flags.MAIN_SCRIPT)
            script_path.parent.mkdir(parents=True)
            os.mkfifo(script_path)
            self.assertEqual(self.answer(config_home), "unknown\n")

    def test_arguments_are_unknown(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, _ = self.stand_in(root, self.EVERY_FLAG)
            self.assertEqual(
                self.answer(config_home, ("bazecor-flags.py", "extra")), "unknown\n"
            )

    def test_the_script_itself_runs_says_one_word_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as root:
            config_home, _ = self.stand_in(root, self.BEFORE_THE_SETTINGS)
            before = sorted(path.name for path in ROOT.iterdir())
            completed = subprocess.run(
                [ROOT / "bazecor-flags.py"],
                env={**os.environ, "XDG_CONFIG_HOME": str(config_home)},
                stdout=subprocess.PIPE,
                check=False,
            )
            after = sorted(path.name for path in ROOT.iterdir())
        self.assertEqual(completed.returncode, 0)
        self.assertEqual(completed.stdout, b"toggle\n")
        self.assertEqual(before, after)

    def test_it_looks_for_exactly_the_flags_the_panel_sends(self):
        # --hidden starts Bazecor and is as old as its login entry; every
        # other flag the panel sends has to be one the check looks for, and
        # the panel has to refuse the ones the check did not find.
        backend = (ROOT / "LensBackend.qml").read_text()
        sent = set(re.findall(r'"(--[a-z-]+)=?"', backend)) - {"--hidden"}
        looked_for = {flag.decode() for flag in (flags.TOGGLE, *flags.SETTINGS)}
        self.assertEqual(sent, looked_for)
        self.assertIn(
            'if (flag === "--toggle-lens" ? !root.canToggle : !root.canSet)', backend
        )
        self.assertIn('Qt.resolvedUrl("bazecor-flags.py")', backend)


class FlagTests(unittest.TestCase):
    def test_the_panel_only_ever_sends_flags_bazecor_is_known_to_take(self):
        # The flags are assembled in LensBackend.qml from fixed names. Each
        # one written there has to be one of these, or Bazecor would take it
        # for an ordinary launch and open its main window.
        backend = (ROOT / "LensBackend.qml").read_text()
        sent = set(re.findall(r'"(--[a-z-]+)=?"', backend))
        self.assertEqual(
            sent,
            {
                "--toggle-lens",
                "--quit",
                "--hidden",
                "--lens-resize-mode",
                "--lens-auto-show",
                "--lens-display-time",
                "--lens-opacity",
                "--tray-icon",
            },
        )


if __name__ == "__main__":
    unittest.main()
