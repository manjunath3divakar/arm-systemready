# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026, Arm Limited or its affiliates.
"""Exercise the image recipe's GRUB and EFI Shell boot-file generator."""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest


YOCTO = Path(__file__).resolve().parents[1]
GENERATOR = YOCTO / "meta-woden/recipes-images/images/files/dt_boot_menu.py"
SCRIPTS = YOCTO.parents[1] / "common/uefi_scripts"
PARTUUID = "4940b40e-89c5-495c-a5e2-316748c69b40"
ARGS = f"root=PARTUUID={PARTUUID} rootfstype=ext4 roottimeout=30 console=ttyAMA0,115200"
FRESH = f"""set default=boot
set timeout=10
menuentry 'boot'{{
    linux /Image {ARGS}
}}
"""
OLD_ARGS = ARGS.replace("ext4", "ext4 earlycon video=efifb:off")
OLD_FIVE = f"""set default=bbr/bsa
set timeout=10
menuentry 'Linux Boot'{{
    set dt_recovery=
    if ! dt_psci_arg normal; then
        set dt_recovery=noacs
    fi
    linux /Image $dt_psci_arg {OLD_ARGS} $dt_recovery
    initrd /core-image-initramfs-boot-genericarm64.cpio.gz
}}
menuentry 'bbr/bsa' {{chainloader /EFI/BOOT/Shell.efi}}
menuentry 'BBSR Compliance (Automation)' {{chainloader /EFI/BOOT/Shell.efi -nostartup bbsr_startup.nsh}}
menuentry 'SCMI Compliance' {{
    linux /Image {ARGS} $dt_psci_arg scmi_acs
    initrd /core-image-initramfs-boot-genericarm64.cpio.gz
}}
menuentry 'Configure DT tests [t]' --id=acs-dt-config --hotkey=t {{
    chainloader /EFI/BOOT/Shell.efi -nostartup -exit DtRunConfig.efi --edit
}}
"""


class BootMenuGenerationTest(unittest.TestCase):
    def test_fresh_old_and_repeated_generation(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            deploy = root / "deploy"
            deploy.mkdir()
            shutil.copy(SCRIPTS / "startup_dt.nsh", deploy / "startup.nsh")
            shutil.copy(SCRIPTS / "bbsr_startup.nsh", deploy / "bbsr_startup.nsh")

            def generate(name, source):
                output = root / name
                output.mkdir()
                config = root / f"{name}.cfg"
                config.write_text(source)
                subprocess.run([sys.executable, str(GENERATOR), str(config),
                                str(deploy), str(output)], check=True)
                return {filename: (output / filename).read_bytes()
                        for filename in ("grub.cfg", "startup.nsh", "bbsr_startup.nsh")}

            fresh = generate("fresh", FRESH)
            grub = fresh["grub.cfg"].decode()
            entries = re.findall(r"^menuentry\s+'([^']+)'\s+[^\n]*?--class[ =]([^\s{]+)",
                                 grub, flags=re.MULTILINE)
            self.assertEqual(entries, [("Linux Boot", "acs-dt-linux"), ("bbr/bsa", "acs-dt-normal"),
                                       ("BBSR Compliance (Automation)", "acs-dt-bbsr"),
                                       ("SCMI Compliance", "acs-dt-scmi")])
            self.assertEqual(len(re.findall(r"^menuentry\s", grub, flags=re.MULTILINE)), 4)
            self.assertEqual(re.findall(r"^set default=(.+)$", grub, flags=re.MULTILINE), ["1"])
            self.assertIn("set timeout=10", grub)
            self.assertNotIn("--hotkey=t", grub)
            self.assertEqual(grub.count("function acs_dt_configure"), 1)
            self.assertIn("dt_linux_only", grub)
            self.assertIn("scmi_acs", grub)

            for name, content in fresh.items():
                # Preserve this disk's kernel arguments on *all* GRUB and EFI handoffs.
                boots = [line.split() for line in content.decode().splitlines()
                         if re.match(r"^\s*(?:linux /Image|Image )", line, re.IGNORECASE)
                         and "ramdisk-buildroot.img" not in line]
                self.assertTrue(boots, name)
                for tokens in boots:
                    with self.subTest(file=name, tokens=tokens):
                        for token in ARGS.split():
                            self.assertEqual(tokens.count(token), 1)

            self.assertEqual(generate("old", OLD_FIVE), fresh)
            self.assertEqual(generate("second", grub), fresh)


if __name__ == "__main__":
    unittest.main()
