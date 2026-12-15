# Copyright (c) 2026, Arm Limited or its affiliates.
# SPDX-License-Identifier: Apache-2.0
#
# Called once before the first test. The config loader owns the run marker used after a reboot.
# Usage: dt_prepare_run.nsh FSx: normal|bbsr
echo -off
if "%2" == "--archive" then
    goto ArchiveOne
endif
if not "%2" == "normal" then
    if not "%2" == "bbsr" then
        exit /b 1
    endif
endif
set -v dt_previous_selective %1\acs_tests\app\dt_%2_last_selective.flag
if "%dt_selection_enabled%" == "0" then
    if not exist %dt_previous_selective% then
        exit /b 0
    endif
endif
if not exist %1\yocto_image.flag then
    exit /b 1
endif

set -v dt_history %1\acs_run_history
if not exist %dt_history% then
    mkdir %dt_history%
    if not %lasterror% == 0 then
        goto Failed
    endif
endif
# A retry gets a new directory. Any files already backed up remain intact.
for %n run (1 99999)
    if not exist %dt_history%\%2-%n then
        set -v dt_archive %dt_history%\%2-%n
        goto StartArchive
    endif
endfor
goto Failed

:StartArchive
mkdir %dt_archive%
if not %lasterror% == 0 then
    goto Failed
endif
set -v dt_results %1\acs_results_template\acs_results
if exist %dt_results%\acs_summary then
    %1\acs_tests\app\dt_prepare_run.nsh %1 --archive %dt_results%\acs_summary
    if not %lasterror% == 0 then
        goto Failed
    endif
endif
if "%2" == "bbsr" then
    for %p in bbsr edk2-test-parser\edk2-test-parser-bbsr.log
        if exist %dt_results%\%p then
            %1\acs_tests\app\dt_prepare_run.nsh %1 --archive %dt_results%\%p
            if not %lasterror% == 0 then
                goto Failed
            endif
        endif
    endfor
    goto SetMode
endif

# Leave independent BBSR, SCMI, OS logs, and operator inputs in place.
for %p in app_output uefi_dump uefi fwts linux_dump linux_tools sct_results post-script network_boot network_logs linux_acs\bsa_acs_app edk2-test-parser\edk2-test-parser.log linux\BsaResultsKernel.log
    if exist %dt_results%\%p then
        %1\acs_tests\app\dt_prepare_run.nsh %1 --archive %dt_results%\%p
        if not %lasterror% == 0 then
            goto Failed
        endif
    endif
endfor
for %f in capsule-update.log capsule-on-disk.log capsule_test_results.log smbiosview_before_update.log smbiosview_after_update.log CapsuleApp_ESRT_table_info_before_update.log CapsuleApp_ESRT_table_info_after_update.log CapsuleApp_FMP_table_info_before_update.log CapsuleApp_FMP_table_info_after_update.log
    if exist %1\acs_results_template\fw\%f then
        %1\acs_tests\app\dt_prepare_run.nsh %1 --archive %1\acs_results_template\fw\%f
        if not %lasterror% == 0 then
            goto Failed
        endif
    endif
endfor
for %f in linux_run_complete.flag https_boot_pending.flag network_boot_success.flag network_boot_failed.flag network_boot_in_progress.flag capsule_update_check.flag capsule_update_done.flag capsule_update_ignore.flag capsule_update_unsupport.flag capsule_update_error.flag dt_capsule_report_ready.flag
    if exist %1\acs_tests\app\%f then
        %1\acs_tests\app\dt_prepare_run.nsh %1 --archive %1\acs_tests\app\%f
        if not %lasterror% == 0 then
            goto Failed
        endif
    endif
endfor

:SetMode
if "%dt_selection_enabled%" == "1" then
    echo 1 > %dt_previous_selective%
    if not exist %dt_previous_selective% then
        goto Failed
    endif
else
    rm %dt_previous_selective%
    if exist %dt_previous_selective% then
        goto Failed
    endif
endif
exit /b 0

:ArchiveOne
# Some U-Boot implementations do not implement EFI_FILE_INFO rename.
# Copy to the new, private history directory before removing the live source.
mv %3 %dt_archive%\
if %lasterror% == 0 then
    exit /b 0
endif
if not exist %3 then
    goto Failed
endif
cp -r -q %3 %dt_archive%\
if not %lasterror% == 0 then
    goto Failed
endif
%1\EFI\BOOT\DtRunConfig.efi --verify-copy %3 %dt_archive%
if not %lasterror% == 0 then
    goto Failed
endif
rm -q %3
exit /b %lasterror%

:Failed
echo ERROR: Could not archive results on %1. Check the volume and free space before retrying.
exit /b 1
