SUMMARY = "UEFI Shell Application"
DESCRIPTION = "This recipe builds UEFI Shell Application"

require recipes-acs/edk2-firmware/edk2-firmware-rev.bb

PROVIDES:remove = "virtual/uefi-firmware"
PROVIDES:remove = "virtual/bootloader"

LICENSE = "CLOSED"
COMPATIBLE_MACHINE:genericarm64 = "genericarm64"

COMPATIBLE_HOST = "aarch64.*-linux"
EDK2_ARCH = "AARCH64"
EDK2_PLATFORM = "Shell"
EDK2_PLATFORM_DSC = "ShellPkg/ShellPkg.dsc"
EDK2_BUILD_MODE = "RELEASE"

FILESEXTRAPATHS:prepend := "${THISDIR}/../dt-run-config/files:"
SRC_URI += "file://dt_run_config.h;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtConfigEditor.h;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtConfigMenu.c;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtConfigSave.c;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtConfigVolume.c;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtVerifyCopy.c;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtRunConfig.c;subdir=edk2/ShellPkg/Application/DtRunConfig \
            file://DtRunConfig.inf;subdir=edk2/ShellPkg/Application/DtRunConfig"

do_patch:append() {
    # Build the DT configuration reader in the same ShellPkg build as Shell.efi.
    if ! grep -Fq 'ShellPkg/Application/DtRunConfig/DtRunConfig.inf' ${S}/ShellPkg/ShellPkg.dsc; then
        printf '\n[Components.AARCH64]\n  ShellPkg/Application/DtRunConfig/DtRunConfig.inf\n' >> ${S}/ShellPkg/ShellPkg.dsc
    fi
}

do_install() {
    install -d ${D}/firmware
    install ${B}/Build/${EDK2_PLATFORM}/${EDK2_BUILD_MODE}_${EDK_COMPILER}/${EDK2_ARCH}/ShellPkg/Application/Shell/Shell/OUTPUT/Shell.efi ${D}/firmware/
    install ${B}/Build/${EDK2_PLATFORM}/${EDK2_BUILD_MODE}_${EDK_COMPILER}/${EDK2_ARCH}/DtRunConfig.efi ${D}/firmware/
}
