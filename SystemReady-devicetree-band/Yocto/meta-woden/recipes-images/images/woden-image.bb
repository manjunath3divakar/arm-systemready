inherit core-image

COMPATIBLE_HOST = "aarch64.*-linux"

WKS_FILE = "woden.wks.in"

# Minimal install, don't pull in packagegroup-base
IMAGE_INSTALL = "packagegroup-core-boot \
                 python3 \
                 fwts \
                 linux-firmware-qcom-x1e80100 \
                 bsa-acs-drv \
                 bsa-acs-app \
                 mokutil \
                 tpm2-tools \
                 tpm2-abrmd \
                 rng-tools \
                 gptfdisk \
                 coreutils \
                 ${CORE_IMAGE_EXTRA_INSTALL} \
"

EXTRA_IMAGEDEPENDS += "bsa-acs \
                       shell-app \
                       uefi-apps \
                       ledge-efi \
                       update-vars \
                       uefi-dump \
                       ebbr-sct \
                       bootfs-files \
                       pfdi-acs \
"
IMAGE_EFI_BOOT_FILES += "Bsa.efi;acs_tests/bsa/Bsa.efi \
                         bsa.nsh;acs_tests/bsa/bsa.nsh \
                         pfdi.efi;acs_tests/pfdi/pfdi.efi \
                         pfdi.nsh;acs_tests/pfdi/pfdi.nsh \
                         https_boot.nsh;acs_tests/app/https_boot.nsh \
                         ledge.efi;acs_tests/app/ledge.efi \
                         pingtest.nsh;acs_tests/debug/pingtest.nsh \
                         capsule_update.nsh;acs_tests/app/capsule_update.nsh \
                         bsa_dt.flag;acs_tests/bsa/bsa_dt.flag \
                         yocto_image.flag \
                         debug_dump.nsh;acs_tests/debug/debug_dump.nsh \
                         startup.nsh;EFI/BOOT/startup.nsh \
                         acs_config.txt;acs_tests/config/acs_config.txt \
                         dt_run_config.nsh;acs_tests/app/dt_run_config.nsh \
                         acs_run_config_dt.cfg;acs_tests/config/acs_run_config_dt.cfg \
                         DtRunConfig.efi;EFI/BOOT/DtRunConfig.efi \
                         system_config.txt;acs_tests/config/system_config.txt \
                         bbsr_startup.nsh;EFI/BOOT/bbsr_startup.nsh \
                         bbsr_SctStartup.nsh;acs_tests/bbr/bbsr_SctStartup.nsh \
                         CapsuleApp.efi;acs_tests/app/CapsuleApp.efi \
                         UpdateVars.efi;acs_tests/app/UpdateVars.efi \
                         UefiDump.efi;acs_tests/app/UefiDump.efi \
                         Shell.efi;EFI/BOOT/Shell.efi \
"
SYSTEMREADY_COMMIT_LOG ?= "${TOPDIR}/../recipes-acs/bootfs-files/files/systemready-commit.log"

DEPENDS += "sbsigntool-native"

do_sign_images() {
    rm -rf DO_SIGN
    mkdir DO_SIGN
    wic cp ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/ DO_SIGN/

    KEYS_DIR="DO_SIGN/acs_tests/bbsr-keys"
    echo "KEYS_DIR = $KEYS_DIR"

    #Sign the executables
    TEST_DB1_KEY=$KEYS_DIR/TestDB1.key
    TEST_DB1_CRT=$KEYS_DIR/TestDB1.crt

    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/acs_tests/bsa/Bsa.efi --output DO_SIGN/acs_tests/bsa/Bsa.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/acs_tests/pfdi/pfdi.efi --output DO_SIGN/acs_tests/pfdi/pfdi.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/EFI/BOOT/Shell.efi --output DO_SIGN/EFI/BOOT/Shell.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/EFI/BOOT/bootaa64.efi --output DO_SIGN/EFI/BOOT/bootaa64.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/acs_tests/app/CapsuleApp.efi --output DO_SIGN/acs_tests/app/CapsuleApp.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/EFI/BOOT/DtRunConfig.efi --output DO_SIGN/EFI/BOOT/DtRunConfig.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/acs_tests/app/UpdateVars.efi --output DO_SIGN/acs_tests/app/UpdateVars.efi
    sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/Image --output DO_SIGN/Image

    if [ -f DO_SIGN/acs_tests/app/ledge.efi ]; then
        sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/acs_tests/app/ledge.efi --output DO_SIGN/acs_tests/app/ledge.efi
    else
        echo "WARNING: ledge.efi not found for signing (skipping)"
    fi

    if [ -f DO_SIGN/acs_tests/app/UefiDump.efi ]; then
        sbsign --key $TEST_DB1_KEY --cert $TEST_DB1_CRT DO_SIGN/acs_tests/app/UefiDump.efi --output DO_SIGN/acs_tests/app/UefiDump.efi
    fi

    echo "Signing images complete."
    wic cp DO_SIGN/EFI ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/
    wic cp DO_SIGN/Image ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/

    # Copy signed EFI binaries back to deploy directory
    wic cp DO_SIGN/acs_tests ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/
    echo "Copy back complete"
}


DT_BOOT_MENU := "${THISDIR}/../../recipes-acs/dt-run-config/files/dt_boot_menu.py"
do_dir_deploy[file-checksums] += "${DT_BOOT_MENU}:True"

do_dir_deploy() {

    # copying bbr directory to /boot partition
    mkdir -p acs_tests
    wic cp acs_tests ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/
    wic cp ${DEPLOY_DIR_IMAGE}/bbr ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/acs_tests/
    wic cp ${DEPLOY_DIR_IMAGE}/bbsr-keys ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/acs_tests/
    wic cp ${DEPLOY_DIR_IMAGE}/core-image-initramfs-boot-genericarm64.cpio.gz ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/
    # Copy commit file to /acs_tests
    wic cp ${SYSTEMREADY_COMMIT_LOG} ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/acs_tests/

    do_sign_images;

    wic rm ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/acs_tests/bbsr-keys/*.crt
    wic rm ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/acs_tests/bbsr-keys/*.esl
    wic rm ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/acs_tests/bbsr-keys/*.key

    # create and copy empty acs_results_template directory to /results partition
    mkdir -p acs_results_template/acs_results
    mkdir -p acs_results_template/os-logs
    mkdir -p acs_results_template/fw
    wic cp acs_results_template ${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1/

    # Wic supplies the actual root PARTUUID. Rebuild the menu and both EFI
    # launchers from one Linux command, including when this task is rerun.
    BOOT_IMAGE="${DEPLOY_DIR_IMAGE}/${IMAGE_LINK_NAME}.wic:1"
    wic cp "$BOOT_IMAGE/EFI/BOOT/grub.cfg" "${DEPLOY_DIR_IMAGE}/grub2.cfg"
    python3 "${DT_BOOT_MENU}" "${DEPLOY_DIR_IMAGE}/grub2.cfg" "${DEPLOY_DIR_IMAGE}" dt-boot-menu
    for name in grub.cfg startup.nsh bbsr_startup.nsh; do
        wic cp "dt-boot-menu/$name" "$BOOT_IMAGE/EFI/BOOT/$name"
    done

    # Wic may also install a root-level startup.nsh on a fresh image.
    if [ -f DO_SIGN/startup.nsh ]; then
        wic rm "$BOOT_IMAGE/startup.nsh"
    fi

}

IMAGE_FEATURES += "empty-root-password"
IMAGE_INSTALL:append = "systemd-init-install \
                        pciutils \
                        python3-dtschema \
                        process-schema \
                        dmidecode \
                        efibootmgr \
                        ethtool \
                        tree \
                        util-linux \
                        lshw \
                        usbutils \
                        edk2-test-parser \
                        xz \
                        zip \
                        openssh \
                        openssh-sftp \
                        openssh-sftp-server \
                        kernel-module-tpm-ftpm-tee \
                        curl \
                        fwupd \
                        fwupd-efi \
                        udisks2 \
                        pango \
                        cairo \
                        gdk-pixbuf \
                        python3-matplotlib \
                        python3-chardet \
                        python3-jinja2 \
                        systemready-scripts \
                        dejavu-fonts \
                        python3-cssselect2 \
                        python3-fonttools \
                        python3-pydyf \
                        python3-pyphen \
                        python3-tinycss2 \
                        python3-tinyhtml5 \
                        python3-weasyprint \
                        python3-webencodings \
                        tar \
                        scmi-acs \
                        dosfstools \
"

addtask dir_deploy before do_populate_lic_deploy after do_image_complete
