#!/bin/sh
# Copyright (c) 2026, Arm Limited or its affiliates.
# SPDX-License-Identifier: Apache-2.0
#
# Direct Linux boot bypasses dt_prepare_run.nsh. Archive the same active
# results once before doing any work, also when returning to the full profile.
set -eu
root=${1:?expected BOOT_ACS mount point}
profile=${2:?expected boot profile}
mode=${3:?expected selection mode}

case "$profile" in normal|scmi) ;; *) exit 1 ;; esac
case "$mode" in 0|1) ;; *) exit 1 ;; esac
[ -f "$root/yocto_image.flag" ] || exit 1
last="$root/acs_tests/app/dt_${profile}_last_selective.flag"
if [ "$mode" = 0 ] && [ ! -f "$last" ]; then
    exit 0
fi

history="$root/acs_run_history"
pending="$history/$profile-pending"
results="$root/acs_results_template/acs_results"
mkdir -p "$pending"

archive() {
    for path do
        if [ -e "$path" ]; then
            dest="$pending/${path##*/}"
            if [ -e "$dest" ]; then
                echo "Cannot archive $path: $dest already exists." >&2
                return 1
            fi
            mv "$path" "$dest"
        fi
    done
}

archive "$results/acs_summary"
if [ "$profile" = normal ]; then
    for name in app_output uefi_dump uefi fwts linux_dump linux_tools sct_results post-script network_boot network_logs \
                linux_acs/bsa_acs_app edk2-test-parser/edk2-test-parser.log linux/BsaResultsKernel.log; do
        archive "$results/$name"
    done
    for name in capsule-update.log capsule-on-disk.log capsule_test_results.log \
                smbiosview_before_update.log smbiosview_after_update.log \
                CapsuleApp_ESRT_table_info_before_update.log CapsuleApp_ESRT_table_info_after_update.log \
                CapsuleApp_FMP_table_info_before_update.log CapsuleApp_FMP_table_info_after_update.log; do
        archive "$root/acs_results_template/fw/$name"
    done
    for name in linux_run_complete.flag https_boot_pending.flag network_boot_success.flag network_boot_failed.flag \
                network_boot_in_progress.flag capsule_update_check.flag capsule_update_done.flag capsule_update_ignore.flag \
                capsule_update_unsupport.flag capsule_update_error.flag dt_capsule_report_ready.flag; do
        archive "$root/acs_tests/app/$name"
    done
else
    archive "$results/linux_acs/scmi_acs_app"
fi

sequence=1
while [ -e "$history/$profile-$sequence" ]; do
    sequence=$((sequence + 1))
done
mv "$pending" "$history/$profile-$sequence"
if [ "$mode" = 1 ]; then
    touch "$last"
else
    rm -f "$last"
fi
