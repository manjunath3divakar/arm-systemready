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
set -v dt_candidate %1\acs_tests\app\dt_%2_config_candidate.cfg
set -v dt_changed_marker %1\acs_tests\app\dt_normal_config_changed.flag
set -v dt_user_config %1\acs_tests\config\acs_run_config_dt.cfg
set -v dt_config_changed 0

if exist %dt_user_config%.pending then
    echo "Interrupted config save. Highlight a DT boot entry in GRUB and press t to recover."
    exit /b 1
endif

# Validate the current editable file on every boot, including while a run
# is active. Leave the previous handoff intact until validation succeeds.
if exist %dt_candidate% then
    rm -q %dt_candidate%
    if exist %dt_candidate% then
        goto StoreError
    endif
endif
if not exist %dt_user_config% then
    goto DefaultConfig
endif
cp -q %dt_user_config% %dt_candidate%
if not %lasterror% == 0 then
    goto StoreError
endif
%1\EFI\BOOT\DtRunConfig.efi %dt_candidate%
if %lasterror% == 2 then
    echo "DT configuration contains invalid values or strings."
    echo "Running default configuration."
    goto DefaultConfig
endif
if not %lasterror% == 0 then
    echo "Unable to read the DT run configuration. Automation stopped."
    exit /b 1
endif
goto CheckSelection

:DefaultConfig
if exist %dt_candidate% then
    rm -q %dt_candidate%
    if exist %dt_candidate% then
        goto StoreError
    endif
endif
echo set dt_selection_enabled=0 >a %dt_candidate%
if not exist %dt_candidate% then
    goto StoreError
endif
%1\EFI\BOOT\DtRunConfig.efi %dt_candidate%
if not %lasterror% == 0 then
    goto StoreError
endif

:CheckSelection
if not exist %dt_seen_marker% then
    goto PublishSnapshot
endif
if exist %dt_run_snapshot% then
    %1\EFI\BOOT\DtRunConfig.efi --compare %2 %dt_run_snapshot% %dt_candidate%
    if %lasterror% == 0 then
        goto SelectionReady
    endif
    if not %lasterror% == 3 then
        goto StoreError
    endif
endif
# Record the changed selection before replacing the snapshot. A reset
# before Linux consumes the marker still leaves its work eligible to run.
if "%2" == "normal" then
    if not exist %dt_changed_marker% then
        echo changed >a %dt_changed_marker%
        if not exist %dt_changed_marker% then
            goto StoreError
        endif
    endif
endif
echo "DT test selection changed. Using the current configuration."

:PublishSnapshot
cp -q %dt_candidate% %dt_run_snapshot%
if not %lasterror% == 0 then
    goto StoreError
endif
if not exist %dt_run_snapshot% then
    goto StoreError
endif
# Confirm that the published snapshot selects the same tests for Linux.
%1\EFI\BOOT\DtRunConfig.efi --compare %2 %dt_candidate% %dt_run_snapshot%
if not %lasterror% == 0 then
    goto StoreError
endif
if not exist %dt_seen_marker% then
    # Linux consumes "fresh" on its first visit to this normal run.
    if "%2" == "normal" then
        echo fresh >a %dt_seen_marker%
    else
        echo %2 >a %dt_seen_marker%
    endif
    if not exist %dt_seen_marker% then
        goto StoreError
    endif
endif
echo "Selected tests will overwrite their previous logs."
echo "Logs from previous runs are retained for any skipped tests."

:SelectionReady
if "%2" == "normal" then
    if exist %dt_changed_marker% then
        set -v dt_config_changed 1
    endif
endif
rm -q %dt_candidate%
exit /b 0

:StoreError
echo "Cannot save the DT run configuration on the ACS volume."
exit /b 1
