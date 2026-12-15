# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026, Arm Limited or its affiliates.
"""Run the DT Linux entry point on a private BOOT_ACS directory using bubblewrap."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RECIPES = Path(__file__).resolve().parents[1] / "meta-woden/recipes-acs"
FILES = RECIPES / "install-files/files"
BANNER = "Skipped tests keep their existing logs."
CUSTOM = "set dt_selection_enabled=1\n"


@unittest.skipUnless(shutil.which("bwrap"), "requires bubblewrap to isolate init.sh")
class ExistingResultsTest(unittest.TestCase):
    def setUp(self):
        probe = subprocess.run(["bwrap", "--ro-bind", "/", "/", "--", "true"],
                               capture_output=True, text=True)
        if probe.returncode:
            self.skipTest(f"bubblewrap unavailable: {probe.stderr.strip()}")

        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.disk = self.root / "disk"
        self.app = self.disk / "acs_tests/app"
        self.config = self.disk / "acs_tests/config/acs_run_config_dt.cfg"
        self.results = self.disk / "acs_results_template/acs_results"
        self.tools = self.root / "bin"
        for path in (self.app, self.config.parent, self.results / "linux_tools",
                     self.tools / "log_parser"):
            path.mkdir(parents=True)
        (self.disk / "yocto_image.flag").touch()
        self.driver = self.results / "linux_tools/device_driver_info.log"
        self.driver.write_text("old driver information\n")
        self.skipped = self.results / "linux_tools/ethtool-test.log"
        self.skipped.write_bytes(b"previous ethtool result\r\n")
        # This is permanent data written by an older image. Never migrate or remove it.
        self.old_history = self.disk / "acs_run_history/normal-3/old.log"
        self.old_history.parent.mkdir(parents=True)
        self.old_history.write_bytes(b"previous archive")
        shutil.copy(FILES / "dt_run_config.sh", self.tools)
        subprocess.run(["cc", "-I", str(RECIPES / "dt-run-config/files"),
                        str(FILES / "dt_config_read.c"), "-o", str(self.tools / "dt_config_read")],
                       check=True)

        def stub(name, body):
            script = self.tools / name
            script.write_text("#!/bin/sh\n" + body + "\n")
            script.chmod(0o755)

        for name in ("mount", "mountpoint", "sleep", "sync", "log_parser/main_log_parser.sh"):
            stub(name, "exit 0")
        stub("blkid", "echo /dev/test-disk")
        stub("device_driver_info.sh", "echo 'new driver information' >> device_driver_info.log")

    def boot(self, args):
        cmdline = self.root / "cmdline"
        cmdline.write_text("root=test " + args + "\n")
        # Mount only the host's read-only tools/libraries; /mnt, /run and /etc
        # are private. No host devices, real suite binaries or reboot service are used.
        command = [
            "bwrap", "--die-with-parent", "--ro-bind", "/bin", "/bin",
            "--ro-bind", "/usr", "/usr", "--ro-bind", "/lib", "/lib",
            "--ro-bind-try", "/lib64", "/lib64", "--ro-bind", self.tools, "/usr/bin",
            "--tmpfs", "/etc", "--tmpfs", "/run", "--dev", "/dev",
            "--ro-bind", cmdline, "/proc/cmdline", "--bind", self.disk, "/mnt",
            "--ro-bind", FILES / "init.sh", "/init.sh", "--chdir", "/",
            "--", "/bin/bash", "/init.sh",
        ]
        result = subprocess.run(command, env=dict(os.environ, PATH="/usr/bin:/bin"),
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def check_retained(self):
        self.assertEqual(self.skipped.read_bytes(), b"previous ethtool result\r\n")
        history = self.disk / "acs_run_history"
        self.assertEqual(list(history.iterdir()), [self.old_history.parent])
        self.assertEqual(self.old_history.read_bytes(), b"previous archive")

    def test_fresh_direct_linux_then_empty_selection(self):
        complete = self.app / "linux_run_complete.flag"
        complete.write_text("old handoff\n")
        selected = CUSTOM + "set dt_driver_info=1\n"
        self.config.write_text(selected)
        fresh = self.boot("dt_linux_only earlycon")
        self.assertEqual(fresh.count(BANNER), 1)
        self.assertEqual(self.driver.read_text(), "new driver information\n")
        self.assertEqual(complete.read_text(), "old handoff\n")
        self.check_retained()

        self.config.write_text(CUSTOM)
        empty = self.boot("dt_linux_only earlycon")
        self.assertIn("No DT automation stages selected", empty)
        self.assertEqual(self.driver.read_text(), "new driver information\n")
        report_config = self.results / "acs_summary/config/acs_run_config_dt.cfg"
        self.assertEqual(report_config.read_text(), selected)
        self.check_retained()

    def test_fresh_and_resumed_normal_runs_with_linux_complete(self):
        complete = self.app / "linux_run_complete.flag"
        marker = self.app / "dt_normal_config_seen.flag"
        snapshot = self.app / "dt_normal_config_snapshot.cfg"
        self.config.write_text(CUSTOM)
        for state, expected in (("active", "old"), ("normal", "old"), ("fresh", "new")):
            with self.subTest(marker=state):
                marker.write_bytes((state + "\r\n").encode())
                snapshot.write_text(CUSTOM + "set dt_driver_info=1\n")
                complete.touch()
                self.driver.write_text("old driver information\n")
                self.boot("earlycon")
                self.assertEqual(self.driver.read_text(), f"{expected} driver information\n")
                self.check_retained()

    def test_linux_boot_defers_to_active_normal_run(self):
        marker = self.app / "dt_normal_config_seen.flag"
        snapshot = self.app / "dt_normal_config_snapshot.cfg"
        marker.write_text("normal\n")
        snapshot.write_text(CUSTOM + "set dt_driver_info=1\n")
        self.config.write_text(CUSTOM)
        blocked = self.boot("dt_linux_only earlycon")
        self.assertIn("Resume bbr/bsa", blocked)
        self.assertTrue(marker.exists())
        self.assertTrue(snapshot.exists())
        self.assertEqual(self.driver.read_text(), "old driver information\n")
        resumed = self.boot("earlycon")
        self.assertNotIn(BANNER, resumed)
        self.assertEqual(self.driver.read_text(), "new driver information\n")
        self.assertFalse(marker.exists())
        self.check_retained()


if __name__ == "__main__":
    unittest.main()
