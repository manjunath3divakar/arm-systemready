# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026, Arm Limited or its affiliates.
"""Exercise the parser shared by GRUB, EFI Shell and the DT Linux entry point."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


YOCTO = Path(__file__).resolve().parents[1]
RECIPES = YOCTO / "meta-woden" / "recipes-acs"
TEMPLATE = YOCTO.parents[1] / "common" / "config" / "acs_run_config_dt.cfg"


class RunConfigTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.temp.cleanup)
        cls.reader = Path(cls.temp.name) / "dt_config_read"
        subprocess.run([
            "cc", "-std=c11", "-Wall", "-Wextra", "-Werror",
            "-I", str(RECIPES / "dt-run-config" / "files"),
            str(RECIPES / "install-files" / "files" / "dt_config_read.c"),
            "-o", str(cls.reader),
        ], check=True)

    def read_config(self, data, *args):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config"
            if data is not None:
                path.write_bytes(data)
            return subprocess.run([self.reader, path, *args], capture_output=True, text=True)

    def test_shipped_and_absent_configs_use_the_full_profile(self):
        template = TEMPLATE.read_bytes()
        keys = {line.split("=")[0].split()[1] for line in template.decode().splitlines()
                if line.startswith("set ")}
        for data in (template, None):
            with self.subTest(absent=data is None):
                result = self.read_config(data)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(set(result.stdout.split()), keys - {"dt_selection_enabled"})

    def test_subset_in_supported_editor_encodings(self):
        config = "set dt_selection_enabled=1\r\nset dt_ethtool = 1\r\nset dt_block_io=1"
        for data in (config.encode("ascii"), config.encode("utf-8-sig"),
                     b"\xff\xfe" + config.encode("utf-16-le")):
            with self.subTest(prefix=data[:4]):
                result = self.read_config(data)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(set(result.stdout.split()),
                                 {"dt_selection_enabled", "dt_ethtool", "dt_block_io"})

    def test_direct_linux_standard_profile(self):
        expected = {
            "dt_linux_debug", "dt_ebbr_fwts", "dt_bsa_linux", "dt_driver_info",
            "dt_dtb_alignment", "dt_validate", "dt_psci", "dt_spin_table",
            "dt_kselftest", "dt_ethtool", "dt_block_io", "dt_post_script",
            "dt_runtime_mapping", "dt_reserved_memory",
        }
        for data in (TEMPLATE.read_bytes(), None):
            with self.subTest(absent=data is None):
                result = self.read_config(data, "linux")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(set(result.stdout.split()), expected)

    def test_direct_linux_custom_profile_in_dispatcher(self):
        selected = ["dt_capsule_update", "dt_network_boot", "dt_ebbr_sct",
                    "dt_bbsr_tpm", "dt_scmi", "dt_psci", "dt_ethtool"]
        config = "".join(f"set {key}=1\n" for key in ["dt_selection_enabled", *selected])
        helper = RECIPES / "install-files" / "files" / "dt_run_config.sh"
        env = dict(os.environ, PATH=f"{self.reader.parent}:{os.environ['PATH']}")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config"
            path.write_text(config)
            # Source the same shell helper as init.sh and dispatch all selected keys.
            script = ('. "$1"; dt_load_config "$2" "$3" || exit 1; shift 3; '
                      'for key do if dt_enabled "$key"; then echo "$key"; fi; done')
            for scope, expected in (("linux", {"dt_ethtool", "dt_psci"}), ("", set(selected))):
                with self.subTest(scope=scope):
                    result = subprocess.run(
                        ["sh", "-c", script, "test", str(helper), str(path), scope, *selected],
                        env=env, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(set(result.stdout.split()), expected)

    def test_master_on_with_all_stages_off(self):
        result = self.read_config(b"set dt_selection_enabled=1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.split(), ["dt_selection_enabled"])

    def test_interrupted_menu_save_blocks_live_config_but_allows_active_snapshot(self):
        helper = RECIPES / "install-files" / "files" / "dt_run_config.sh"
        env = dict(os.environ, PATH=f"{self.reader.parent}:{os.environ['PATH']}")
        with tempfile.TemporaryDirectory() as tmp:
            public = Path(tmp) / "acs_run_config_dt.cfg"
            snapshot = Path(tmp) / "dt_normal_config_snapshot.cfg"
            pending = public.with_suffix(".cfg.pending")
            pending.touch()
            config = "set dt_selection_enabled=1\nset dt_ethtool=1\n"
            snapshot.write_text(config)

            def load(path):
                return subprocess.run([
                    "sh", "-c", '. "$1"; dt_load_config "$2" && dt_enabled dt_ethtool',
                    "test", str(helper), str(path),
                ], env=env, capture_output=True, text=True)

            # A reset can leave the public file absent, partial, or already valid.
            for content in (None, "set dt_", config):
                with self.subTest(content=content):
                    if content is not None:
                        public.write_text(content)
                    self.assertNotEqual(load(public).returncode, 0)
            self.assertEqual(load(snapshot).returncode, 0)
            pending.unlink()
            self.assertEqual(load(public).returncode, 0)

    def test_invalid_config_stops_dispatch(self):
        master = b"set dt_selection_enabled=1\n"
        for data in (b"", b"set dt_ethtool=1", master * 2, master + b"set dt_ethtool=2",
                     master + b"echo unrecognized", master + b"set dt_unknown=1",
                     master + b"set dt_ethtool=1\x00", b"#" * 65537):
            with self.subTest(prefix=data[:45]):
                result = self.read_config(data)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
