# Add DT-band GRUB console/debug commands used during ACS bring-up.

GRUB_BUILDIN = "boot linux ext2 fat serial part_msdos part_gpt normal \
                pgp gcry_sha512 gcry_rsa ntfs ntfscomp hfsplus help \
                terminal terminfo tpm lsefi gettext echo read search_fs_file \
                search_fs_uuid search_label \
                efi_gop iso9660 configfile search loadenv test chain \
                efifwsetup halt lsefimmap lsefisystab minicmd reboot dt_psci_arg"


# GRUB's autogen.sh picks up contribution modules before it generates Automake input.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:${THISDIR}/../dt-run-config/files:"
SRC_URI += "file://0001-normal-open-dt-editor-for-highlighted-entry.patch \
            file://dt_psci_arg.c;subdir=acs-contrib/systemready \
            file://Makefile.core.def;subdir=acs-contrib/systemready \
            file://dt_run_config.h;subdir=acs-contrib/systemready"
export GRUB_CONTRIB = "${WORKDIR}/acs-contrib"
