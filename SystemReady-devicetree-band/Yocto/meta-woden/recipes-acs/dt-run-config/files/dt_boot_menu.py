# SPDX-License-Identifier: Apache-2.0
"""Generate the DT boot menu and EFI shell boot commands from Wic's Linux entry."""

import re
import sys
from pathlib import Path


INITRD = "/core-image-initramfs-boot-genericarm64.cpio.gz"
WIC_DEFAULT_SERIAL = "serial --unit=0 --speed=115200 --word=8 --parity=no --stop=1"
MENU_ENTRY = re.compile(r"""^\s*menuentry\s+(['"])(.*?)\1""")
# Preserve quotes and escaped spaces in kernel arguments supplied by the WKS.
WORD = re.compile(r"""(?:'[^']*'|"(?:\\.|[^"\\])*"|\\.|[^\s'"\\]+)+""")
MANAGED_ARGS = {"$dt_psci_arg", "$dt_recovery", "dt_linux_only", "earlycon", "video=efifb:off"}


def read_linux_entry(config):
    preamble = []
    title = None
    commands = []
    for line in config.splitlines():
        header = MENU_ENTRY.match(line)
        if header:
            title = header.group(2)
        elif title is None:
            if not re.match(r"^\s*(?:set\s+)?default\s*=", line):
                preamble.append(line)
        elif title in ("boot", "Linux Boot"):
            words = WORD.findall(line.strip())
            if words and words[0] in ("linux", "initrd", "devicetree"):
                commands.append(words)

    # Wic initializes PC COM0 even on AArch64. The DT image uses the firmware
    # console. Preserve custom serial settings and explicit terminal selection.
    if not any(re.match(r"^\s*terminal_(?:input|output)\s+", line) for line in preamble):
        preamble = [line for line in preamble if line.strip() != WIC_DEFAULT_SERIAL]

    kernels = [words[1:] for words in commands if words[0] == "linux"]
    if len(kernels) != 1 or len(kernels[0]) < 2:
        raise ValueError("expected one Linux boot command with kernel arguments in Wic grub.cfg")
    kernel, *args = kernels[0]
    args = [arg for arg in args if arg not in MANAGED_ARGS]
    if not any(arg.startswith("earlycon=") for arg in args):
        args.append("earlycon")
    args.append("video=efifb:off")

    initrds = [rd for cmd, *paths in commands if cmd == "initrd" for rd in paths]
    initrds = list(dict.fromkeys([*initrds, INITRD]))
    dtbs = [" ".join(words) for words in commands if words[0] == "devicetree"]
    return "\n".join(preamble).strip(), kernel, " ".join(args), initrds, dtbs


def render(config_path, deploy_dir, output_dir):
    preamble, kernel, args, initrds, dtbs = read_linux_entry(config_path.read_text())
    resources = ["initrd " + " ".join(initrds), *dtbs]
    linux_resources = "\n".join("    " + line for line in resources)
    scmi_resources = "\n".join("        " + line for line in resources)
    menu = f"""set default=1
menuentry 'Linux Boot' --class acs-dt-linux {{
    set dt_recovery=
    if ! dt_psci_arg linux; then
        echo Invalid or unreadable DT configuration. Booting to the Linux prompt.
        set dt_psci_arg=initcall_blacklist=psci_checker
        set dt_recovery=noacs
    fi
    linux {kernel} {args} $dt_psci_arg dt_linux_only $dt_recovery
{linux_resources}
}}
menuentry 'bbr/bsa' --class acs-dt-normal {{
    chainloader /EFI/BOOT/Shell.efi
}}
menuentry 'BBSR Compliance (Automation)' --class acs-dt-bbsr {{
    chainloader /EFI/BOOT/Shell.efi -nostartup bbsr_startup.nsh
}}
menuentry 'SCMI Compliance' --class acs-dt-scmi {{
    if dt_psci_arg scmi; then
        linux {kernel} {args} $dt_psci_arg scmi_acs
{scmi_resources}
    else
        echo Invalid or unreadable DT automation configuration
    fi
}}
function acs_dt_configure {{
    if chainloader /EFI/BOOT/Shell.efi -nostartup -exit DtRunConfig.efi --edit "$1"; then
        boot
    fi
}}
"""
    # EFI shell launches the kernel directly and uses backslashes for initrds.
    shell_initrds = " ".join("initrd=" + path.replace("/", "\\") for path in initrds)
    shell_cmd = f"{kernel.lstrip('/')} {shell_initrds} {args}"
    files = {"grub.cfg": preamble + "\n" + menu if preamble else menu}
    for filename, marker in (("startup.nsh", "Image LABEL=BOOT root=partuid"),
                             ("bbsr_startup.nsh", "Image LABEL=BOOT")):
        template = (deploy_dir / filename).read_text()
        if marker not in template:
            raise ValueError(f"missing DT kernel command placeholder in {filename}")
        files[filename] = template.replace(marker, shell_cmd)

    output_dir.mkdir(parents=True, exist_ok=True)
    for filename, contents in files.items():
        (output_dir / filename).write_text(contents)


if __name__ == "__main__":
    render(*(Path(arg) for arg in sys.argv[1:]))
