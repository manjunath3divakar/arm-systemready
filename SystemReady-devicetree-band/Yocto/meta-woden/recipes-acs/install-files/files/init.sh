#!/bin/bash

# Copyright (c) 2023-2026, Arm Limited or its affiliates. All rights reserved.
# SPDX-License-Identifier : Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#  http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

echo "init.sh"

echo "Mounting efivarfs ..."
mount -t efivarfs efivarfs /sys/firmware/efi/efivars

if ! grep -q "ttySC0" /etc/securetty; then
  echo "ttySC0" >> /etc/securetty
  echo "added ttySC0"
fi

if ! grep -q "ttyAML0" /etc/securetty; then
  echo "ttyAML0" >> /etc/securetty
  echo "added ttyAML0"
fi

sleep 5

DT_VERSION="SystemReady devicetree band ACS v3.1.3"
KERNEL_VERSION="7.2.3"

echo "Attempting to mount the results partition ..."
BLOCK_DEVICE_NAME=$(blkid -L BOOT_ACS)
if [ -z "$BLOCK_DEVICE_NAME" ]; then
    echo "BOOT_ACS not found. Stopping automation." >&2
    exit 1
fi
if ! mountpoint -q /mnt; then
    mount -o rw "$BLOCK_DEVICE_NAME" /mnt || exit 1
fi
if [ ! -f /mnt/yocto_image.flag ]; then
    echo "Expected the DT ACS boot volume on /mnt. Stopping automation." >&2
    exit 1
fi
if [ -f /mnt/acs_tests/bbr/boot_tolinuxprompt.flag ]; then
  echo "Booted after Secure Boot clearance. Skipping ACS tests, Booting to Linux terminal..."
  rm -f /mnt/acs_tests/bbr/boot_tolinuxprompt.flag /mnt/acs_tests/bbr/bbsr_inprogress.flag \
      /mnt/acs_tests/app/dt_bbsr_config_seen.flag || exit 1
  echo "Please press <Enter> to continue ..."
  echo -e -n "\n"
  exit 0
fi

APP_DIR=/mnt/acs_tests/app
RESULTS=/mnt/acs_results_template/acs_results
# GRUB, the EFI shell, or the operator can append kernel parameters to a boot entry.
read -r -a boot_args < /proc/cmdline || exit 1
mode=
dt_config_default=0
for arg in "${boot_args[@]}"; do
    case "$arg" in
        noacs) mode=noacs; break ;;
        secureboot|scmi_acs|dt_linux_only) mode=$arg ;;
        dt_config_default) dt_config_default=1 ;;
    esac
done
if [ "$mode" = noacs ]; then
    echo "Skipping Linux ACS tests (noacs)."
    exit 0
fi

# BBSR validates selection in secure_init.sh. Even if its validation or tests
# fail, finish the already-started secure-boot cleanup before returning.
if [ "$mode" = secureboot ]; then
  echo "Call BBSR ACS in Linux"
  /usr/bin/secure_init.sh
  secure_status=$?
  if [ "$secure_status" -ne 0 ]; then
    echo "BBSR automation returned $secure_status." >&2
  else
    echo "BBSR ACS run is completed"
  fi
  # Read the four efivarfs attribute bytes and the one-byte Secure Boot value
  # sequentially. Some efivarfs files cannot seek.
  secureboot_var=/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c
  secureboot_bytes=$(od -An -v -tx1 -N6 < "$secureboot_var") || secureboot_bytes=
  secureboot_bytes=${secureboot_bytes//[[:space:]]/}
  if [[ ! $secureboot_bytes =~ ^[0-9a-f]{8}(00|01)$ ]]; then
    echo "Unable to read Secure Boot state. Keeping the BBSR marker for recovery." >&2
    exit 1
  fi
  secureboot_state=${secureboot_bytes:8}
  if [ "$secureboot_state" = "01" ]; then
    echo -e "\033[1;31m*** Secure Boot is ENABLED. Disabling Secure Boot.....     ***\033[0m"
    touch /mnt/acs_tests/bbr/clear_secureboot.flag && sync || exit 1
    rm -f /mnt/acs_tests/bbr/bbsr_inprogress.flag && sync || exit 1
    sleep 5
    umount /mnt || exit 1
    echo "Rebooting system to enter UEFI shell"
    sleep 5
    reboot || exit 1
    exit "$secure_status"
  else
    rm -f /mnt/acs_tests/bbr/bbsr_inprogress.flag "$APP_DIR/dt_bbsr_config_seen.flag" || exit 1
    echo "Secure Boot is not enabled. Skipping secureboot PK clearance"
    echo "Please press <Enter> to continue ..."
    echo -e -n "\n"
    exit "$secure_status"
  fi
fi

. /usr/bin/dt_run_config.sh || exit 1
editable_config=/mnt/acs_tests/config/acs_run_config_dt.cfg
result_notice="Selected tests will overwrite their previous logs.
Logs from previous runs are retained for any skipped tests."
if [ "$mode" = scmi_acs ]; then
    dt_prepare_config "$editable_config" /run/dt_scmi_config_snapshot.cfg "" "$dt_config_default" || exit 1
    if dt_enabled dt_scmi; then
        echo "$result_notice"
        DT_RUN_CONFIG="$dt_config_path" /usr/bin/scmi_init.sh
        exit $?
    fi
    echo "SCMI disabled in DT run config."
    exit 0
fi

# Normal automation uses the snapshot UEFI validated for this boot.
# A direct Linux Boot reads the editable selection for its own pass.
active_marker="$APP_DIR/dt_normal_config_seen.flag"
active_config="$APP_DIR/dt_normal_config_snapshot.cfg"
changed_marker="$APP_DIR/dt_normal_config_changed.flag"
scope=
run_state=
fresh_linux_start=0
if [ "$mode" = dt_linux_only ]; then
    scope=linux
    active_config=/run/dt_linux_config_snapshot.cfg
    dt_prepare_config "$editable_config" "$active_config" "$scope" "$dt_config_default" || exit 1
    fresh_linux_start=1
elif [ -f "$active_marker" ]; then
    if [ ! -f "$active_config" ] || [ ! -r "$active_config" ]; then
        echo "Cannot resume DT automation without its configuration snapshot: $active_config" >&2
        exit 1
    fi
    dt_load_config "$active_config" || exit 1
    run_state=$(tr -d '[:space:]' < "$active_marker") || exit 1
else
    dt_prepare_config "$editable_config" "$active_config" || exit 1
    fresh_linux_start=1
    run_state=fresh
    sync || exit 1
    printf '%s\n' "$run_state" > "$active_marker" && sync || exit 1
fi

retire_run_config() {
    if [ "$scope" != linux ]; then
        rm -f "$active_marker" "$changed_marker" && sync || return 1
    fi
    rm -f "$active_config"
}

network_flags=("$APP_DIR/network_boot_success.flag" "$APP_DIR/network_boot_failed.flag"
               "$APP_DIR/network_boot_in_progress.flag" "$APP_DIR/https_boot_pending.flag")
capsule_report_ready="$APP_DIR/dt_capsule_report_ready.flag"
capsule_terminal_flags=("$capsule_report_ready" "$APP_DIR/capsule_update_unsupport.flag"
                        "$APP_DIR/capsule_update_error.flag" "$APP_DIR/capsule_update_ignore.flag"
                        "$APP_DIR/capsule_update_done.flag")
selection_changed=0
if [ "$scope" != linux ] && [ -f "$changed_marker" ]; then
    selection_changed=1
    # Retire handoffs for deselected tests. Their existing results are kept.
    if ! dt_enabled dt_network_boot; then
        rm -f "${network_flags[@]}" || exit 1
    fi
    if ! dt_enabled dt_capsule_update; then
        rm -f "${capsule_terminal_flags[@]}" "$APP_DIR/capsule_update_check.flag" || exit 1
    fi
fi

if ! dt_normal_work_selected; then
    echo "No DT automation stages selected for this boot entry."
    retire_run_config || exit 1
    sync || exit 1
    exit 0
fi

if [ "$fresh_linux_start" = 1 ]; then
    echo "$result_notice"
fi

# A firmware-only selection needs the cumulative report, but no Linux pass.
linux_pass_needed=1
if [ "$scope" != linux ] && [ "$dt_selection_enabled" = 1 ] &&
   ! dt_enabled dt_network_boot && ! dt_enabled dt_capsule_update; then
    linux_keys=$(dt_config_read "$dt_config_path" linux) || exit 1
    if ! dt_normal_work_selected "$linux_keys"; then
        linux_pass_needed=0
    fi
fi

network_result_pending=0
if dt_enabled dt_network_boot; then
    for flag in "${network_flags[@]}"; do
        if [ -f "$flag" ]; then
            network_result_pending=1
            break
        fi
    done
fi

capsule_terminal=
if dt_enabled dt_capsule_update; then
    for flag in "${capsule_terminal_flags[@]}"; do
        if [ -f "$flag" ]; then
            capsule_terminal="$flag"
            break
        fi
    done
fi

# A fresh run starts a Linux pass even when an earlier run left the completion
# flag. Pending capsule and network work still uses the existing handoff.
if [ "$run_state" = fresh ]; then
    if [ "$linux_pass_needed" = 1 ] && [ "$network_result_pending" = 0 ] &&
       [ -z "$capsule_terminal" ] &&
       ! { dt_enabled dt_capsule_update && [ -f "$APP_DIR/capsule_update_check.flag" ]; }; then
        rm -f "$APP_DIR/linux_run_complete.flag" || exit 1
    fi
    printf 'active\n' > "$active_marker" && sync || exit 1
fi

# A changed selection can need another Linux pass after the previous pass
# completed. Pending network and capsule handoffs still stay in effect.
run_linux_pass=$selection_changed
if [ "$network_result_pending" = 0 ] && [ -z "$capsule_terminal" ] &&
   { [ "$scope" = linux ] || [ ! -f "$APP_DIR/linux_run_complete.flag" ]; }; then
    run_linux_pass=1
fi
if [ "$linux_pass_needed" = 1 ] && [ "$run_linux_pass" = 1 ]; then
    uefi_dmem="$RESULTS/uefi_dump/dmem.log"
    uefi_memmap="$RESULTS/uefi_dump/memmap.log"
    if [[ "$run_state" = fresh || "$run_state" = active ]] && [ "$fresh_linux_start" = 0 ] && ! dt_enabled dt_uefi_debug; then
        uefi_dmem="$RESULTS/linux_tools/uefi_dmem.log"
        uefi_memmap="$RESULTS/linux_tools/uefi_memmap.log"
    fi
    mkdir -p "$RESULTS/linux_tools" || exit 1
    if dt_enabled dt_linux_debug; then
        #LINUX DEBUG DUMP
        echo "Collecting Linux debug logs"
        LINUX_DUMP_DIR="/mnt/acs_results_template/acs_results/linux_dump"
        mkdir -p $LINUX_DUMP_DIR
        echo 1 > /proc/sys/kernel/printk
        timedatectl set-ntp true &> $LINUX_DUMP_DIR/set_ntp_time.log
        timedatectl &> $LINUX_DUMP_DIR/timedatectl.log
        echo 7 > /proc/sys/kernel/printk
        lspci -vvv &> $LINUX_DUMP_DIR/lspci.log
        lsusb    > $LINUX_DUMP_DIR/lsusb.log
        uname -a > $LINUX_DUMP_DIR/uname.log
        dmesg > $LINUX_DUMP_DIR/dmesg.log
        journalctl > $LINUX_DUMP_DIR/journalctl.log
        cat /proc/interrupts > $LINUX_DUMP_DIR/interrupts.log
        cat /proc/cpuinfo    > $LINUX_DUMP_DIR/cpuinfo.log
        cat /proc/meminfo    > $LINUX_DUMP_DIR/meminfo.log
        cat /proc/iomem      > $LINUX_DUMP_DIR/iomem.log
        ls -lR /sys/firmware > $LINUX_DUMP_DIR/firmware.log
        cp -r /sys/firmware $LINUX_DUMP_DIR/
        dmidecode  > $LINUX_DUMP_DIR/dmidecode.txt
        efibootmgr > $LINUX_DUMP_DIR/efibootmgr.log
        fwupdmgr get-devices          &> $LINUX_DUMP_DIR/fwupd_getdevices.log
        echo "0" | fwupdtool esp-list &> $LINUX_DUMP_DIR/fwupd_esplist.log
        fwupdmgr get-bios-settings    &> $LINUX_DUMP_DIR/fwupd_bios_setting.log
        fwupdmgr get-history          &> $LINUX_DUMP_DIR/fwupd_get_history.log
        tree -d /sys > "$LINUX_DUMP_DIR/sys_hierarchy.log"
        sync
        sleep 5
        echo "Linux debug logs run - Completed"
    fi

    if dt_enabled dt_ebbr_fwts; then
        # FWTS EBBR run
        mkdir -p /mnt/acs_results_template/acs_results/fwts
        if [ -f /lib/modules/*/kernel/smccc_test/smccc_test.ko ]; then
          echo "Loading FWTS SMCCC module"
          insmod /lib/modules/*/kernel/smccc_test/smccc_test.ko
        else
          echo "Error: FWTS SMCCC kernel Driver is not found."
        fi
        echo "Executing FWTS for EBBR"
        test_list=`cat /usr/bin/ir_bbr_fwts_tests.ini | grep -v "^#" | awk '{print $1}' | xargs`
        echo "Test Executed are $test_list"
        echo "$DT_VERSION" > /mnt/acs_results_template/acs_results/fwts/FWTSResults.log
        /usr/bin/fwts --ebbr `echo $test_list` smccc -r stdout >> /mnt/acs_results_template/acs_results/fwts/FWTSResults.log
        echo -e -n "\n"
        sync
        sleep 5
        echo "FWTS test execution - Completed"
    fi

    if dt_enabled dt_bsa_linux; then
        #LINUX BSA RUN
        mkdir -p /mnt/acs_results_template/acs_results/linux_acs/bsa_acs_app
        if [ -f /lib/modules/*/kernel/bsa_acs/bsa_acs.ko ]; then
          echo "Running Linux BSA tests"
          insmod /lib/modules/*/kernel/bsa_acs/bsa_acs.ko
          echo "$DT_VERSION" > /mnt/acs_results_template/acs_results/linux_acs/bsa_acs_app/BSALinuxResults.log
          bsa --skip-dp-nic-ms >> /mnt/acs_results_template/acs_results/linux_acs/bsa_acs_app/BSALinuxResults.log
          dmesg | sed -n 'H; /PE_INFO/h; ${g;p;}' > /mnt/acs_results_template/acs_results/linux_acs/bsa_acs_app/BsaResultsKernel.log
          sync
          sleep 5
          echo "Linux BSA test execution - Completed"
        else
          echo "Error: BSA kernel Driver is not found. Linux BSA tests cannot be run"
        fi
    fi

    if dt_enabled dt_driver_info; then
        echo "Collecting device and driver information"
        (
            cd "$RESULTS/linux_tools" || exit 1
            : > device_driver_info.log || exit 1
            /usr/bin/device_driver_info.sh
        )
        echo "device driver script run completed"
        sync
        sleep 5
    fi

    if dt_enabled dt_dtb_alignment; then
        # DTB ALIGNMENT TEST
        echo "Running DTB alignment test"
        if [ -f /usr/bin/dtb_alignment_test.py ]; then
          python3 /usr/bin/dtb_alignment_test.py --dmem-log "$uefi_dmem" --out /mnt/acs_results_template/acs_results/linux_tools/dtb_alignment_test.log
          ret=$?
          echo "INFO: dtb_alignment_test.py returned $ret"
        else
          echo "WARNING: /usr/bin/dtb_alignment_test.py not found"
        fi
        sync
        sleep 5
        echo "DTB alignment test - Completed"
    fi

    # These independent checks consume the DTS even when schema validation is off.
    if dt_enabled dt_validate || dt_enabled dt_spin_table || dt_enabled dt_runtime_mapping; then
        dtc -I fs -O dts -o "$RESULTS/linux_tools/device_tree.dts" /sys/firmware/devicetree/base 2>/dev/null
    fi
    if dt_enabled dt_validate; then
        mkdir -p /home/root/fdt
        if [ -f /sys/firmware/fdt ]; then
          echo "copying fdt "
          cp /sys/firmware/fdt /home/root/fdt
          sync

          # Device Tree Validate script
          if [ -f /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log ]; then
            mv /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log.old
          fi
          echo "Running dt-validate tool "
          dt-validate -s /usr/bin/processed_schema.json -m /home/root/fdt/fdt 2>> /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log
          if [ ! -s /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log ]; then
            echo "The FDT is compliant according to schema " >> /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log
          fi
          sed -i "1s/^/${DT_VERSION}\nDeviceTree bindings of Linux kernel version: ${KERNEL_VERSION} \ndtschema version: 2025.02 \n\n/" /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log
          # Run dt parser on dt-validate log to categorize failures
          /usr/bin/systemready-scripts/dt-parser.py /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log --print 2>&1 | tee /mnt/acs_results_template/acs_results/linux_tools/dt-validate-parser.log
        else
          echo  "Error: The FDT devicetree file, fdt, does not exist at /sys/firmware/fdt. Cannot run dt-schema tool" | tee /mnt/acs_results_template/acs_results/linux_tools/dt-validate.log
        fi
        sync
        sleep 5
    fi

    if dt_enabled dt_psci; then
        # Capturing System PSCI command output
        echo "Collecting psci command output"
        mkdir -p /mnt/acs_results_template/acs_results/linux_tools/psci
        mount -t debugfs none /sys/kernel/debug
        cat /sys/kernel/debug/psci > /mnt/acs_results_template/acs_results/linux_tools/psci/psci.log
        dmesg | grep psci > /mnt/acs_results_template/acs_results/linux_tools/psci/psci_kernel.log
        sync
        sleep 5
        echo "PSCI command output - Completed"
    fi

    if dt_enabled dt_spin_table; then
        spin_dmesg="$RESULTS/linux_dump/dmesg.log"
        if ! dt_enabled dt_linux_debug; then
            spin_dmesg=/run/dt_spin_table_dmesg.log
            dmesg > "$spin_dmesg"
        fi
        # Spin-table / PSCI device-tree method checker
        echo "Running Spin-table checker"
        if [ -x /usr/bin/spin_table_checker.sh ]; then
          /usr/bin/spin_table_checker.sh "$RESULTS/uefi_dump/ebbr_profile_table.log" "$spin_dmesg"
          ret=$?
          echo "spin_table_checker.sh returned $ret" | tee -a /mnt/acs_results_template/acs_results/linux_tools/spin_table_checker.log
        else
          echo "ERROR: /usr/bin/spin_table_checker.sh not found or not executable" | tee /mnt/acs_results_template/acs_results/linux_tools/spin_table_checker.log
        fi
        sync
        sleep 5
        echo "Spin-table checker run - Completed"
    fi

    if dt_enabled dt_kselftest; then
        # DT Kernel Self test run
        echo "Running DT Kernel Self Test"
        pushd /usr/kernel-selftest
        chmod +x dt/test_unprobed_devices.sh
        chmod +x kselftest/ktap_helpers.sh
        ./run_kselftest.sh -t dt:test_unprobed_devices.sh > /mnt/acs_results_template/acs_results/linux_tools/dt_kselftest.log
        popd
        sync
        sleep 5
        echo "DT Kernel Self test run - Completed"
    fi

    if dt_enabled dt_ethtool || dt_enabled dt_network_boot; then
        grep -qxF 'nameserver 8.8.8.8' /etc/resolv.conf || echo 'nameserver 8.8.8.8' >> /etc/resolv.conf
    fi
    if dt_enabled dt_ethtool; then
        # ETHTOOL test run
        echo "Running Ethtool test"
        # run ethtool-test.py, dump ethernet information, run self-tests if supported, and ping
        python3 /bin/ethtool-test.py /mnt/acs_tests/config/system_config.txt | tee ethtool-test.log
        # remove color characters from log and save
        awk '{gsub(/\x1B\[[0-9;]*[JKmsu]/, "")}1' ethtool-test.log > /mnt/acs_results_template/acs_results/linux_tools/ethtool-test.log
        sync
        sleep 5
        echo "Ethtool test run - Completed"
    fi

    if dt_enabled dt_block_io; then
        # READ_WRITE_BLOCK_DEVICE run
        # RUN read_write_check_blk_devices.py, parse block devices, and perform read if partition doesn't belond in precious partitions
        echo "Running BLK devices read and write check"
        python3 /bin/read_write_check_blk_devices.py | tee /mnt/acs_results_template/acs_results/linux_tools/read_write_check_blk_devices.log
        sync
        sleep 5
        echo "BLK devices read and write check - Completed"
    fi

    if dt_enabled dt_post_script; then
        # SYSTEMREADY-SCRIPTS running
        if [ -d "/mnt/acs_results_template" ]; then
          echo "Running post scripts check "
          cd /mnt/acs_results_template
          mkdir -p /mnt/acs_results_template/acs_results/post-script
          # Create .stamp file for avoding cache regen
          echo "linux-${KERNEL_VERSION}" > "/usr/bin/linux-${KERNEL_VERSION}/.stamp"
          echo "  Generating compatible strings"
          "/usr/bin/systemready-scripts/compatibles" "/usr/bin/linux-${KERNEL_VERSION}/bindings" > "/usr/bin/linux-${KERNEL_VERSION}/compatible-strings.txt"
          sync
          sleep 5
          echo "  Generating compatible strings - Completed"
          /usr/bin/systemready-scripts/check-sr-results.py --cache-dir /usr/bin \
           --linux-url "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-${KERNEL_VERSION}.tar.xz" --dir /mnt/acs_results_template 2>&1 | tee /mnt/acs_results_template/acs_results/post-script/post-script.log
          cd -
        fi
        sync
        sleep 10
        echo "Post scripts check - Completed"
    fi

    if dt_enabled dt_runtime_mapping; then
        # Run the runtime mapping checker that checks overlaps between RT_Code, RT_data and MMIO with DTS nodes
        echo "Running Runtime Device Mapping Conflict Test"
        if [ -f "/usr/bin/runtime_device_mapping_conflict_checker.py" ] ; then
          python3 /usr/bin/runtime_device_mapping_conflict_checker.py --memmap "$uefi_memmap"
          ret=$?
          echo "INFO: runtime_device_mapping_conflict_checker.py returned $ret"
        else
          echo "WARNING: Skipping Runtime Device Mapping Conflict Test (missing checker/DTS/memmap)"
        fi
    fi

    if dt_enabled dt_reserved_memory; then
        # Run the Devicetree reserved-memory and Memory Reservation Block checker
        echo "Running Devicetree Reserved Memory Map Compliance Test"
        if [ -f "/usr/bin/reserved_memory_map_checker.py" ] ; then
          python3 /usr/bin/reserved_memory_map_checker.py --memmap "$uefi_memmap"
          ret=$?
          echo "INFO: reserved_memory_map_checker.py returned $ret"
        else
          echo "WARNING: Skipping Devicetree Reserved Memory Map Compliance Test (missing checker)"
        fi
    fi

    if dt_enabled dt_network_boot && [ "$network_result_pending" = 0 ]; then
        /usr/bin/acs_https_network_boot.sh --prepare-only || exit 1
    fi
    # Only a multi-boot bbr/bsa run needs the Linux-to-UEFI handoff marker.
    if [ "$scope" != linux ]; then
        touch "$APP_DIR/linux_run_complete.flag" && sync || exit 1
        rm -f "$changed_marker" || exit 1
    fi
    sync || exit 1
    if dt_enabled dt_network_boot && [ "$network_result_pending" = 0 ] &&
       [ -f "$APP_DIR/https_boot_pending.flag" ]; then
        umount /mnt || exit 1
        reboot
        exit $?
    fi
fi

if [ "$network_result_pending" = 1 ]; then
    echo "Collecting the network boot result."
    /usr/bin/acs_network_boot_parser.sh || exit 1
    # The network request is created only after the first Linux pass.
    touch "$APP_DIR/linux_run_complete.flag" && sync || exit 1
    # Keep the outcome until transient flags are gone. Otherwise a reset can
    # turn a saved pass into an apparent incomplete run.
    rm -f "$APP_DIR/network_boot_in_progress.flag" "$APP_DIR/https_boot_pending.flag" && sync || exit 1
    rm -f "$APP_DIR/network_boot_success.flag" "$APP_DIR/network_boot_failed.flag" && sync || exit 1
fi

if dt_enabled dt_capsule_update && [ "$capsule_terminal" != "$capsule_report_ready" ]; then
    if [ -z "$capsule_terminal" ]; then
        if [ -f "$APP_DIR/capsule_update_check.flag" ] &&
           [ ! -e "$APP_DIR/.negative_capsule_generation_in_progress" ]; then
            echo "Capsule generation is complete. Resuming the pending UEFI capsule test."
            capsule_variant_status=0
        else
            /usr/bin/negative_capsule_generation.sh
            capsule_variant_status=$?
        fi
        capsule_failure_persisted=0
        if [ "$capsule_variant_status" -ne 0 ] && { [ -f /mnt/acs_tests/app/capsule_update_unsupport.flag ] || [ -f /mnt/acs_tests/app/capsule_update_error.flag ]; }; then
          capsule_failure_persisted=1
        fi

        sync
        sleep 5
        umount /mnt || exit 1
        sleep 5
        if [ "$capsule_variant_status" -eq 0 ]; then
          echo "System is rebooting for Capsule update"
          reboot
        elif [ "$capsule_failure_persisted" -eq 1 ]; then
          echo "System is rebooting to report Capsule update failure"
          reboot
        else
          echo "Capsule update failure could not be persisted; not rebooting"
          exit 1
        fi
        exit $?
    fi
    capsule_log_dir=/mnt/acs_results_template/fw
    mkdir -p "$capsule_log_dir" || exit 1
    capsule_results="$capsule_log_dir/capsule_test_results.log"
    if [ "$capsule_terminal" = "$APP_DIR/capsule_update_done.flag" ]; then
      fw_pattern="^ *FwVersion\s*-\s*(0x[0-9A-Fa-f]+)"
      fw_status_pattern="^ *LastAttemptStatus\s*-\s*(0x[0-9A-Fa-f]+)"
      fw_class_pattern="^ *FwClass\s*-\s*([0-9A-Fa-f\-]+)"
      guid_pattern='^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$'
      hex_pattern='^0x[[:xdigit:]]{1,8}$'
      extract_script_path="/usr/bin/extract_capsule_fw_version.py"
      before_update_log="$capsule_log_dir/CapsuleApp_ESRT_table_info_before_update.log"
      after_update_log="$capsule_log_dir/CapsuleApp_ESRT_table_info_after_update.log"

      printf '\n\nTesting ESRT FW version update\n' >> "$capsule_results" || exit 1
      overall_result=FAILED
      if [ -s "$before_update_log" ] && [ -s "$after_update_log" ]; then
        mapfile -t before_guids <<< "$(python3 "$extract_script_path" "$fw_class_pattern" "$before_update_log")"
        mapfile -t after_guids <<< "$(python3 "$extract_script_path" "$fw_class_pattern" "$after_update_log")"
        mapfile -t before_versions <<< "$(python3 "$extract_script_path" "$fw_pattern" "$before_update_log")"
        mapfile -t after_versions <<< "$(python3 "$extract_script_path" "$fw_pattern" "$after_update_log")"
        mapfile -t after_statuses <<< "$(python3 "$extract_script_path" "$fw_status_pattern" "$after_update_log")"
        entry_count=${#before_guids[@]}
        if (( entry_count > 0 && entry_count == ${#after_guids[@]} &&
              entry_count == ${#before_versions[@]} && entry_count == ${#after_versions[@]} &&
              entry_count == ${#after_statuses[@]} )) && [ -n "${before_guids[0]}" ]; then
          overall_result=PASSED
          for (( i=0; i<entry_count; i++ )); do
            guid_val=${before_guids[i]}
            prev_val=${before_versions[i]}
            cur_val=${after_versions[i]}
            status_val=${after_statuses[i]}
            echo "INFO: Fmp Payload GUID:$guid_val, prev version: $prev_val, current version: $cur_val, last attempted status: $status_val" >> "$capsule_results" || exit 1
            if [[ "$guid_val" =~ $guid_pattern && "${guid_val,,}" = "${after_guids[i],,}" &&
                  "$prev_val" =~ $hex_pattern && "$cur_val" =~ $hex_pattern && "$status_val" =~ $hex_pattern ]] &&
               (( cur_val > prev_val && status_val == 0 )); then
              echo "RESULTS: Fmp Payload  with GUID $guid_val was successfully update -- PASSED" >> "$capsule_results" || exit 1
            else
              echo "RESULTS: Fmp Payload  with GUID $guid_val failed to update -- FAILED" >> "$capsule_results" || exit 1
              overall_result=FAILED
            fi
          done
        else
          echo "INFO: Incomplete ESRT firmware version or status records" >> "$capsule_results" || exit 1
        fi
      else
        echo "INFO: Missing before or after ESRT evidence for the capsule update" >> "$capsule_results" || exit 1
      fi
      echo "RESULTS: Overall Capsule Update Result: $overall_result" >> "$capsule_results" || exit 1
      # Capsule On-Disk Update Reporting Variables check
      if [ -f /usr/bin/capsule_ondisk_reporting_vars_check.py ]; then
        echo "INFO: Running Capsule On-Disk Update Reporting Variables check"
        printf '\n\nTesting Capsule On-Disk Update Reporting Variables\n' >> "$capsule_results" || exit 1
        python3 /usr/bin/capsule_ondisk_reporting_vars_check.py
        ret=$?
        echo "INFO: capsule_ondisk_reporting_vars_check.py returned $ret"
      else
        echo "WARNING: /usr/bin/capsule_ondisk_reporting_vars_check.py not found, skipping"
      fi
    elif [ "$capsule_terminal" = "$APP_DIR/capsule_update_unsupport.flag" ]; then
      echo "Capsule update is unsupported on this platform"
      echo "Capsule update is unsupported on this platform" >> "$capsule_results" || exit 1
    elif [ "$capsule_terminal" = "$APP_DIR/capsule_update_error.flag" ]; then
      echo "Capsule update setup has failed"
      echo "Capsule update setup has failed" >> "$capsule_results" || exit 1
    else
      echo "Capsule update has been skipped."
    fi
    # An atomic rename keeps evidence of completion throughout report retries.
    rm -f "$APP_DIR/capsule_update_check.flag" || exit 1
    if [ "$capsule_terminal" != "$APP_DIR/capsule_update_done.flag" ]; then
        rm -f "$APP_DIR/capsule_update_done.flag" || exit 1
    fi
    mv "$capsule_terminal" "$capsule_report_ready" || exit 1
    sync || exit 1
fi

# Finalize both single-boot selections and completed reboot workflows.
if dt_enabled dt_ebbr_sct &&
   [ -f "$RESULTS/sct_results/Overall/Summary.ekl" ] &&
   [ -f "$RESULTS/sct_results/Sequence/EBBR.seq" ]; then
    echo "Running edk2-test-parser tool "
    mkdir -p /mnt/acs_results_template/acs_results/edk2-test-parser
    cd /usr/bin/edk2-test-parser
    ./parser.py --md /mnt/acs_results_template/acs_results/edk2-test-parser/edk2-test-parser.log --config EBBR.yaml /mnt/acs_results_template/acs_results/sct_results/Overall/Summary.ekl \
          /mnt/acs_results_template/acs_results/sct_results/Sequence/EBBR.seq > /dev/null 2>&1
    echo "edk2-test-parser run completed"
fi

echo "Running ACS log parser"
if [ -d "$RESULTS/acs_summary" ]; then
    rm -r "$RESULTS/acs_summary" || exit 1
fi
/usr/bin/log_parser/main_log_parser.sh "$RESULTS" /mnt/acs_tests/config/acs_config.txt \
    /mnt/acs_tests/config/system_config.txt /mnt/acs_tests/config/acs_waiver.json
parser_status=$?
mkdir -p "$RESULTS/acs_summary/config" || exit 1
for source_file in /mnt/acs_tests/config/acs_waiver.json /mnt/acs_tests/config/system_config.txt \
                   /mnt/acs_tests/config/acs_config.txt /mnt/acs_tests/systemready-commit.log; do
    if [ -f "$source_file" ]; then
        cp "$source_file" "$RESULTS/acs_summary/config/" || exit 1
    fi
done
cp "$dt_config_path" "$RESULTS/acs_summary/config/acs_run_config_dt.cfg" || exit 1
sync || exit 1
if [ "$parser_status" -ne 0 ]; then
    echo "ACS report generation returned $parser_status." >&2
    exit "$parser_status"
fi
# Commit successful finalization before retiring the capsule guard. If power
# is lost between these steps, a retry can only regenerate the report.
retire_run_config || exit 1
sync || exit 1
if dt_enabled dt_capsule_update; then
    rm -f "$capsule_report_ready" || exit 1
    sync || exit 1
fi
echo "ACS automated test suites run is completed."
echo "Please press <Enter> to continue ..."
