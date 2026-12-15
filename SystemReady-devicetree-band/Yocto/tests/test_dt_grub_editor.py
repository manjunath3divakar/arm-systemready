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


@unittest.skipUnless(os.environ.get("DT_TEST_WIC"), "set DT_TEST_WIC to boot the DT image")
class GrubEditorTest(unittest.TestCase):
    def test_bbsr_save_and_discard(self):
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
        with tempfile.TemporaryDirectory() as temp:
            if os.environ.get("DT_TEST_VARS"):
                variables = Path(temp) / "vars.fd"
                shutil.copyfile(os.environ["DT_TEST_VARS"], variables)
                args += [
                    "-drive", f"if=pflash,format=raw,readonly=on,file={image_path(firmware)}",
                    "-drive", f"if=pflash,format=raw,file={image_path(variables)}",
                ]
            else:
                args += ["-bios", str(firmware)]

            guest = pexpect.spawn("qemu-system-aarch64", args, encoding="utf-8",
                                  codec_errors="replace", echo=False, timeout=90)
            try:
                def bbsr_screen(key):
                    guest.send(key)
                    guest.expect_exact("BBSR |")
                    guest.expect_exact("S save")
                    rows = re.findall(r"\[([ x])\] ([^\r\n]+)", guest.before)
                    self.assertEqual([name for _, name in rows], ["BBSR SCT", "BBSR FWTS", "BBSR TPM"])
                    return [mark for mark, _ in rows]

                def open_bbsr():
                    guest.expect_exact("Configure DT tests")
                    guest.send("t")
                    guest.expect_exact("Normal DT |")
                    guest.expect_exact("S save")
                    return bbsr_screen("2")

                open_bbsr()
                bbsr_screen("a")
                bbsr_screen("j")
                saved = ["x", " ", "x"]
                self.assertEqual(bbsr_screen(" "), saved)
                guest.send("s")
                guest.expect_exact("DT configuration saved.")

                self.assertEqual(open_bbsr(), saved)
                self.assertEqual(bbsr_screen("n"), [" ", " ", " "])
                guest.send("q")
                guest.expect_exact("Discarded pending changes.")

                self.assertEqual(open_bbsr(), saved)
                guest.send("q")
                guest.expect_exact("Configure DT tests")
            finally:
                guest.close(force=True)


if __name__ == "__main__":
    unittest.main()
