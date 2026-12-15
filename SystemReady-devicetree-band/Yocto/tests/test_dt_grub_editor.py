# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026, Arm Limited or its affiliates.
"""Boot an unpacked DT WIC image and exercise its editor on the serial console.

Requires qemu-system-aarch64 and the Python pexpect package. From Yocto/ run:

    DT_TEST_WIC=/path/to/image.wic DT_TEST_FIRMWARE=/path/to/AAVMF_CODE.fd \\
    DT_TEST_VARS=/path/to/AAVMF_VARS.fd python3 tests/test_dt_grub_editor.py -v

For QEMU U-Boot, set DT_TEST_FIRMWARE to u-boot.bin and omit DT_TEST_VARS.
The guest writes to a temporary disk overlay and a private copy of AAVMF VARS.
"""

import os
from pathlib import Path
import re
import shutil
import tempfile
import unittest


UEFI_STAGES = [
    "EBBR SCT (UEFI)", "Capsule information (FMP / ESRT)", "UEFI debug logs",
    "BSA (UEFI)", "PFDI (UEFI)", "UEFI network ping", "Capsule update", "Network boot",
]
LINUX_STAGES = [
    "Linux debug logs", "EBBR FWTS (Linux)", "BSA (Linux)", "Linux driver information",
    "DTB alignment", "Devicetree schema validation", "PSCI", "Spin table",
    "Linux kernel selftests", "ethtool", "Block I/O", "Post script",
    "UEFI runtime memory mapping", "Reserved memory",
]
PROFILES = {
    "bbr/bsa": UEFI_STAGES + LINUX_STAGES,
    "Linux Boot": LINUX_STAGES,
    "BBSR Compliance (Automation)": ["BBSR SCT", "BBSR FWTS", "BBSR TPM"],
    "SCMI Compliance": ["SCMI compliance"],
}


@unittest.skipUnless(os.environ.get("DT_TEST_WIC"), "set DT_TEST_WIC to boot the DT image")
class GrubEditorTest(unittest.TestCase):
    def setUp(self):
        import pexpect

        def image_path(path):
            # Escape literal commas in a QEMU -drive filename.
            return str(Path(path).resolve(strict=True)).replace(",", ",,")

        disk = image_path(os.environ["DT_TEST_WIC"])
        firmware = Path(os.environ["DT_TEST_FIRMWARE"]).resolve(strict=True)
        args = [
            "-machine", "virt,gic-version=2", "-cpu", "cortex-a57", "-m", "512",
            "-nographic", "-monitor", "none", "-nic", "none",
            "-drive", f"if=none,id=acs,format=raw,snapshot=on,file={disk}",
            "-device", "virtio-blk-pci,drive=acs",
        ]
        if os.environ.get("DT_TEST_VARS"):
            temp = tempfile.TemporaryDirectory()
            self.addCleanup(temp.cleanup)
            variables = Path(temp.name) / "vars.fd"
            shutil.copyfile(os.environ["DT_TEST_VARS"], variables)
            args += [
                "-drive", f"if=pflash,format=raw,readonly=on,file={image_path(firmware)}",
                "-drive", f"if=pflash,format=raw,file={image_path(variables)}",
            ]
        else:
            args += ["-bios", str(firmware)]

        self.guest = pexpect.spawn("qemu-system-aarch64", args, encoding="utf-8",
                                   codec_errors="replace", echo=False, timeout=90)
        self.addCleanup(self.guest.close, force=True)
        self.wait_for_grub()

    def wait_for_grub(self):
        self.guest.expect_exact("SCMI Compliance")
        self.assertNotIn("Configure DT tests [t]", self.guest.before)

    def screen(self, title, row=1):
        stages = PROFILES[title]
        header = re.escape(title) + rf" \| (?:Standard|Custom) \| {row}/{len(stages)}\b"
        self.guest.expect(header)
        self.assertNotIn("Configure DT tests [t]", self.guest.before)
        self.guest.expect_exact("S save")
        body = self.guest.before
        self.assertNotIn("1 Normal DT", body)
        entries = re.findall(r"(>?) \[([ x])\] ([^\r\n\x1b]+)", body)
        names = [name.rstrip() for _, _, name in entries]
        self.assertIn(stages[row - 1], names)
        # On small consoles the list scrolls. Its visible portion must be
        # contiguous and may only contain stages from this specific boot entry.
        first = stages.index(names[0])
        self.assertEqual(names, stages[first:first + len(names)])
        self.assertEqual([name.rstrip() for cursor, _, name in entries if cursor],
                         [stages[row - 1]])
        return [mark for _, mark, _ in entries]

    def open_entry(self, title, arrows=""):
        self.guest.send(arrows + "t")
        return self.screen(title)

    def leave(self, save=False):
        self.guest.send("s" if save else "q")
        self.guest.expect_exact("DT configuration saved." if save else
                                "Discarded pending changes.")
        self.wait_for_grub()

    def test_scoped_editor_save_and_discard(self):
        up, down = "\x1b[A", "\x1b[B"
        normal, linux = "bbr/bsa", "Linux Boot"
        bbsr, scmi = "BBSR Compliance (Automation)", "SCMI Compliance"

        self.open_entry(normal)
        self.leave()
        linux_before = self.open_entry(linux, up)
        self.leave()

        # Returning from the Linux editor leaves the Linux row highlighted.
        self.assertEqual(self.open_entry(linux), linux_before)
        self.leave()
        original = self.open_entry(bbsr, down * 2)
        # Former group shortcuts must leave BBSR and its cursor intact.
        for keys, row in (("1j", 2), ("2j", 3), ("3k", 2)):
            self.guest.send(keys)
            self.assertEqual(self.screen(bbsr, row=row), original)
        self.guest.send(" ")
        saved = original.copy()
        saved[1] = " " if original[1] == "x" else "x"
        self.assertEqual(self.screen(bbsr, row=2), saved)
        self.leave(save=True)

        self.assertEqual(self.open_entry(bbsr), saved)
        self.guest.send("j ")
        self.assertEqual(self.screen(bbsr, row=2), saved)
        self.assertEqual(self.screen(bbsr, row=2), original)
        self.leave()
        self.assertEqual(self.open_entry(bbsr), saved)
        self.leave()

        self.open_entry(scmi, down)
        self.leave()
        # An extra down at the last entry must still open the SCMI editor.
        self.open_entry(scmi, down)
        self.leave()
        self.assertEqual(self.open_entry(linux, up * 3), linux_before)
        self.leave()


if __name__ == "__main__":
    unittest.main()
