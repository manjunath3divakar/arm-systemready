# Copyright (c) 2026, Arm Limited or its affiliates. All rights reserved.
# SPDX-License-Identifier: Apache-2.0
# Arguments: ACS filesystem (e.g. FS0:) and boot entry (normal or bbsr).
echo -off
if not "%2" == "normal" then
    if not "%2" == "bbsr" then
        exit /b 1
    endif
endif
if not exist %1\EFI\BOOT\DtRunConfig.efi then
    echo "DT configuration reader is missing. Automation stopped."
    exit /b 1
endif
set -v dt_seen_marker %1\acs_tests\app\dt_%2_config_seen.flag
set -v dt_run_snapshot %1\acs_tests\app\dt_%2_config_snapshot.cfg
set -v dt_user_config %1\acs_tests\config\acs_run_config_dt.cfg
if exist %dt_seen_marker% then
    goto Resume
endif

if exist %dt_user_config%.pending then
    echo "Interrupted config save. Open Configure DT tests in GRUB to recover."
    exit /b 1
endif

# Validate the exact bytes that Linux and subsequent UEFI boots will consume.
if exist %dt_user_config% then
    cp -q %dt_user_config% %dt_run_snapshot%
    if not %lasterror% == 0 then
        goto StoreError
    endif
else
    # Redirected echo may preserve the previous command status.
    if exist %dt_run_snapshot% then
        rm %dt_run_snapshot%
        if exist %dt_run_snapshot% then
            goto StoreError
        endif
    endif
    echo set dt_selection_enabled=0 >a %dt_run_snapshot%
    if not exist %dt_run_snapshot% then
        goto StoreError
    endif
endif
%1\EFI\BOOT\DtRunConfig.efi %dt_run_snapshot%
if not %lasterror% == 0 then
    echo "Correct acs_tests/config/acs_run_config_dt.cfg on BOOT_ACS and start a new run."
    exit /b 1
endif
if not exist %1\acs_tests\app\dt_prepare_run.nsh then
    echo "DT run preparation script is missing. Automation stopped."
    exit /b 1
endif
%1\acs_tests\app\dt_prepare_run.nsh %1 %2
if not %lasterror% == 0 then
    exit /b 1
endif
# Publish only after the snapshot is closed and the previous run is archived.
# Creating this marker last also works on UEFI implementations without rename.
echo %2 >a %dt_seen_marker%
if not exist %dt_seen_marker% then
    goto StoreError
endif
exit /b 0

:Resume
if not exist %dt_run_snapshot% then
    echo "The active run configuration is missing. Restore it before resuming:"
    echo %dt_run_snapshot%
    exit /b 1
endif
%1\EFI\BOOT\DtRunConfig.efi %dt_run_snapshot%
if not %lasterror% == 0 then
    echo "Invalid active DT selection. Restore the saved run configuration to resume:"
    echo %dt_run_snapshot%
    exit /b 1
endif
exit /b 0

:StoreError
echo "Cannot save the DT run configuration on the ACS volume."
exit /b 1
