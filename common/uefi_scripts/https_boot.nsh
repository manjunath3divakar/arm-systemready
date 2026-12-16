# @file
# Copyright (c) 2025-2026, Arm Limited or its affiliates. All rights reserved.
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

# A reset at any point after this leaves an attempt for Linux to collect.
echo > \acs_tests\app\network_boot_in_progress.flag
if not exist \acs_tests\app\network_boot_in_progress.flag then
  echo "Cannot record the network boot attempt."
  exit /b 1
endif
if exist \acs_tests\app\https_boot_pending.flag then
  rm \acs_tests\app\https_boot_pending.flag
  if exist \acs_tests\app\https_boot_pending.flag then
    echo "Cannot consume the pending network boot request."
    exit /b 1
  endif
endif

# Logs all actions to: \acs_results_template\acs_results\network_boot\https_network_boot_console.log
if not exist \acs_results_template then
  mkdir \acs_results_template
endif
if not exist \acs_results_template\acs_results then
  mkdir \acs_results_template\acs_results
endif
if not exist \acs_results_template\acs_results\network_boot then
  mkdir \acs_results_template\acs_results\network_boot
endif

set logdir \acs_results_template\acs_results\network_boot
set logfile %logdir%\https_network_boot_console.log

# start a console log
echo [INFO] start_network_boot > %logfile%
date >> %logfile%
time >> %logfile%

# load config
if exist \acs_tests\config\acs_https.conf.nsh then
  echo Loading config from \acs_tests\config\acs_https.conf.nsh >> %logfile%
  \acs_tests\config\acs_https.conf.nsh
else
  echo [ERROR] Config missing at \acs_tests\config\acs_https.conf.nsh >> %logfile%
  goto FailAndExit
endif

# log config variables if present
if not "%HTTPS_IMAGE_URL%" == "" then
  echo HTTPS_IMAGE_URL=%HTTPS_IMAGE_URL% >> %logfile%
endif

if not "%HTTPS_IMAGE_SCHEME%" == "" then
  echo Scheme: %HTTPS_IMAGE_SCHEME% >> %logfile%
else
  echo Scheme: (unknown) >> %logfile%
endif

# validate URL/hostpath variables
if "%HTTPS_IMAGE_HOSTPATH%" == "" then
  if "%HTTPS_IMAGE_URL%" == "" then
    echo [ERROR] No valid URL provided (HTTPS_IMAGE_HOSTPATH and HTTPS_IMAGE_URL empty) >> %logfile%
  else
    echo [ERROR] HTTPS_IMAGE_HOSTPATH not set. Provide a scheme-free host/path in the config. >> %logfile%
    echo Example: raw.githubusercontent.com/owner/repo/path/file.img >> %logfile%
  endif
  goto FailAndExit
endif

echo HOSTPATH=%HTTPS_IMAGE_HOSTPATH% >> %logfile%

if not exist \acs_tests\app\ledge.efi then
  echo [ERROR] ledge.efi missing on the ACS boot volume. >> %logfile%
  goto FailAndExit
endif
if "%HTTPS_IMAGE_SCHEME%" == "http" then
  echo Using HTTP mode (-f) >> %logfile%
  \acs_tests\app\ledge.efi -s -u %HTTPS_IMAGE_HOSTPATH% -f -l "ACS-Minimal Image"
else
  echo Using HTTPS/default mode >> %logfile%
  \acs_tests\app\ledge.efi -s -u %HTTPS_IMAGE_HOSTPATH% -l "ACS-Minimal Image"
endif
if not %lasterror% == 0 then
  echo [ERROR] ledge.efi failed rc=%lasterror% >> %logfile%
  goto FailAndExit
endif
echo ledge.efi launched successfully (rc=0). >> %logfile%
exit /b 0

:FailAndExit
echo Network boot failed, please check logs, exiting from the script >> %logfile%
echo > \acs_tests\app\network_boot_failed.flag
if not exist \acs_tests\app\network_boot_failed.flag then
  echo "Cannot record the network boot failure."
  exit /b 1
endif
exit /b 0
