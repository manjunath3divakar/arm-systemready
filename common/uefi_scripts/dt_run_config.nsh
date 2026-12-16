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
    echo "Interrupted config save. Highlight a DT boot entry in GRUB and press t to recover."
    exit /b 1
endif

# Validate the exact bytes that Linux and subsequent UEFI boots will consume.
if not exist %dt_user_config% then
    goto DefaultConfig
endif
cp -q %dt_user_config% %dt_run_snapshot%
if not %lasterror% == 0 then
    goto StoreError
endif
%1\EFI\BOOT\DtRunConfig.efi %dt_run_snapshot%
if %lasterror% == 2 then
    echo "DT configuration contains invalid values or strings."
    echo "Running default configuration."
    goto DefaultConfig
endif
if not %lasterror% == 0 then
    echo "Unable to read the DT run configuration. Automation stopped."
    exit /b 1
endif
goto PublishSnapshot

:DefaultConfig
# Replace only the run snapshot. UEFI and Linux must use the same selection.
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
%1\EFI\BOOT\DtRunConfig.efi %dt_run_snapshot%
if not %lasterror% == 0 then
    goto StoreError
endif

:PublishSnapshot
# Publish after validating the snapshot. UEFI resumes by marker existence.
# Linux consumes "fresh" on its first visit to this normal run.
if "%2" == "normal" then
    echo fresh >a %dt_seen_marker%
else
    echo %2 >a %dt_seen_marker%
endif
if not exist %dt_seen_marker% then
    goto StoreError
endif
echo "Selected tests will overwrite their previous logs."
echo "Logs from previous runs are retained for any skipped tests."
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
