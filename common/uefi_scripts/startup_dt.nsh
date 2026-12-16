#!/bin/sh

# @file
# Copyright (c) 2021-2026, Arm Limited or its affiliates. All rights reserved.
# SPDX-License-Identifier : Apache-2.0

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

echo -off
connect -r

# Resolve the DT boot partition once, including when reset returns to the Shell.
for %x in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 then
    if exist FS%x:\yocto_image.flag then
        set -v dt_fs FS%x:
        goto FoundDT
    endif
endfor
echo "DT ACS boot partition not found."
exit /b 1

:FoundDT
%dt_fs%
cd \
# Complete a previous BBSR transaction before starting another profile.
if exist \acs_tests\bbr\boot_tolinuxprompt.flag then
    echo "Secure Boot just cleared. Booting Linux to the prompt."
    # Never block the cleanup handoff on a missing or malformed config.
    set -v dt_selection_enabled 1
    set -v dt_psci 0
    if exist \EFI\BOOT\DtRunConfig.efi then
        set -v dt_cleanup_config %dt_fs%\acs_tests\config\acs_run_config_dt.cfg
        if exist \acs_tests\app\dt_bbsr_config_seen.flag then
            set -v dt_cleanup_config %dt_fs%\acs_tests\app\dt_bbsr_config_snapshot.cfg
            if not exist %dt_cleanup_config% then
                echo "Active BBSR configuration is missing. Continuing to the Linux prompt."
                goto BootLinux
            endif
        else
            if exist %dt_cleanup_config%.pending then
                goto BootLinux
            endif
        endif
        %dt_fs%\EFI\BOOT\DtRunConfig.efi %dt_cleanup_config%
        if not %lasterror% == 0 then
            set -v dt_selection_enabled 1
            set -v dt_psci 0
        else
            if "%dt_selection_enabled%" == "1" then
                set -v dt_psci 0
            endif
        endif
    endif
    goto BootLinux
endif
if exist \acs_tests\bbr\clear_secureboot.flag then
    cd \acs_tests\app
    # Get SecureBoot value
    setvar SecureBoot > secure.state
    # Fallback to default value (assume disabled unless parsed as '01')
    echo "00" >v secure_boot_on
    # parse the value
    parse secure.state 01 1 -s 0 >v secure_boot_on
    echo "Detected SecureBoot value:"
    setvar SecureBoot
    # Proceed only if Secure Boot is enabled (01)
    if %secure_boot_on% == 01 then
        echo "Secure Boot is ENABLED. Clearing PK..."
        if exist UpdateVars.efi and exist NullPK.auth then
            UpdateVars PK NullPK.auth
            if %lasterror% == 0 then
                echo "PK cleared successfully."
                echo "Secure Boot value:"
                setvar SecureBoot
            else
                echo "UpdateVars.efi failed. Please verify NullPK.auth and platform state."
            endif
        else
            echo "ERROR: UpdateVars.efi or NullPK.auth not found in acs_tests\app"
        endif
    else
        echo "Secure Boot is already DISABLED (Setup Mode)... skipping PK clearance."
    endif
    # cleanup and reboot
    rm \acs_tests\bbr\clear_secureboot.flag
    echo > \acs_tests\bbr\boot_tolinuxprompt.flag
    echo "System will reboot in 5 seconds..."
    stall 500000
    reset
endif

if exist \acs_tests\bbr\bbsr_inprogress.flag then
    echo "Resuming BBSR compliance testing."
    %dt_fs%\EFI\BOOT\bbsr_startup.nsh
    exit /b %lasterror%
endif

if not exist \acs_tests\app\dt_run_config.nsh then
    echo "DT run configuration loader is missing."
    exit /b 1
endif
%dt_fs%\acs_tests\app\dt_run_config.nsh %dt_fs% normal
if not %lasterror% == 0 then
    exit /b 1
endif

if "%dt_network_boot%" == "1" then
    if exist %dt_fs%\acs_tests\app\https_boot_pending.flag then
        if exist %dt_fs%\acs_tests\app\https_boot.nsh then
            rm %dt_fs%\acs_tests\app\https_boot_pending.flag
            %dt_fs%\acs_tests\app\https_boot.nsh
        else
            echo "Network boot requested, but https_boot.nsh is missing."
        endif
        goto BootLinux
    endif
    if exist %dt_fs%\acs_tests\app\network_boot_failed.flag then
        goto BootLinux
    endif
    if exist %dt_fs%\acs_tests\app\network_boot_success.flag then
        goto BootLinux
    endif
    if exist %dt_fs%\acs_tests\app\network_boot_in_progress.flag then
        goto BootLinux
    endif
endif

if "%dt_ebbr_sct%" == "1" and exist %dt_fs%\acs_tests\bbr\SctStartup.nsh then
    echo "Running SCT test"
    %dt_fs%\acs_tests\bbr\SctStartup.nsh %1
endif

if "%dt_capsule_info%" == "1" and exist %dt_fs%\acs_tests\app\CapsuleApp.efi then
    %dt_fs%
    cd \acs_results_template\acs_results
    if not exist app_output then
        mkdir app_output
    endif
    cd app_output
    if exist CapsuleApp_FMP_protocol_info.log and exist CapsuleApp_ESRT_table_info.log then
        echo "CapsuleApp already run"
    else
        %dt_fs%\acs_tests\app\CapsuleApp.efi -P > CapsuleApp_FMP_protocol_info.log
        %dt_fs%\acs_tests\app\CapsuleApp.efi -E > CapsuleApp_ESRT_table_info.log
    endif
endif

if "%dt_uefi_debug%" == "1" then
    if exist %dt_fs%\acs_tests\debug\debug_dump.nsh then
        echo "Running UEFI debug dump"
        %dt_fs%\acs_tests\debug\debug_dump.nsh
    endif
else
    # These Linux checks need individual firmware observations on this boot.
    if "%dt_dtb_alignment%" == "1" or "%dt_runtime_mapping%" == "1" or "%dt_reserved_memory%" == "1" then
        %dt_fs%
        cd \acs_results_template\acs_results
        if not exist linux_tools then
            mkdir linux_tools
        endif
        if "%dt_dtb_alignment%" == "1" then
            dmem > linux_tools\uefi_dmem.log
            if not %lasterror% == 0 then
                echo "Unable to capture dmem for DTB alignment."
                exit /b 1
            endif
        endif
        if "%dt_runtime_mapping%" == "1" or "%dt_reserved_memory%" == "1" then
            memmap > linux_tools\uefi_memmap.log
            if not %lasterror% == 0 then
                echo "Unable to capture the UEFI memory map for Linux."
                exit /b 1
            endif
        endif
    endif
endif

if "%dt_bsa_uefi%" == "1" and exist %dt_fs%\acs_tests\bsa\bsa.nsh then
    echo "Running BSA test"
    %dt_fs%\acs_tests\bsa\bsa.nsh
endif

if "%dt_pfdi%" == "1" and exist %dt_fs%\acs_tests\pfdi\pfdi.nsh then
    echo "Running PFDI test"
    %dt_fs%\acs_tests\pfdi\pfdi.nsh
endif

if "%dt_uefi_ping%" == "1" and exist %dt_fs%\acs_tests\debug\pingtest.nsh then
    %dt_fs%
    cd \acs_results_template\acs_results
    if not exist network_logs then
        mkdir network_logs
    endif
    cd network_logs
    echo "Running ping test..."
    ifconfig -r
    echo "Waiting for network to come up..."
    stall 2000000
    echo "" > ping.log
    ping 8.8.8.8 >> ping.log
    type ping.log
    %dt_fs%\acs_tests\debug\pingtest.nsh ping.log > pingtest.log
    set -v pingreturn %lasterror%
    type pingtest.log
    if %pingreturn% == 0x0 then
        echo "Ping test passed."
    else
        echo "Ping test failed."
    endif
endif

if "%dt_capsule_update%" == "1" and exist %dt_fs%\acs_tests\app\capsule_update.nsh then
    echo "Running capsule update test"
    %dt_fs%\acs_tests\app\capsule_update.nsh
endif

:BootLinux
%dt_fs%
cd \
echo "Booting Linux"
if "%dt_selection_enabled%" == "1" then
    if "%dt_psci%" == "1" then
        Image LABEL=BOOT root=partuid psci_checker=enable
    else
        Image LABEL=BOOT root=partuid initcall_blacklist=psci_checker
    endif
else
    Image LABEL=BOOT root=partuid
endif
exit /b %lasterror%
