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


# securityfs does not get automounted
#Already mounted on Yocto Linux
/bin/mount -t securityfs securityfs /sys/kernel/security

# Following modules are built into Yocto image and shipped
# as loadable in buildroot build.
if ! grep -qi "yocto" /proc/version ; then
  echo "Loading TPM kernel modules..."
  insmod /lib/modules/tpm_tis.ko
  insmod /lib/modules/tpm_tis_spi.ko
  insmod /lib/modules/tpm_tis_i2c_cr50.ko
  insmod /lib/modules/spi-tegra210-quad.ko
fi

# Add the YOCTO_FLAG variable
YOCTO_FLAG="/mnt/yocto_image.flag"

if [ -f "$YOCTO_FLAG" ]; then
  . /usr/bin/dt_run_config.sh || exit 1
  config=/mnt/acs_tests/config/acs_run_config_dt.cfg
  if [ -f /mnt/acs_tests/app/dt_bbsr_config_seen.flag ]; then
    config=/mnt/acs_tests/app/dt_bbsr_config_snapshot.cfg
    if [ ! -f "$config" ]; then
      echo "Cannot run BBSR tests: active configuration snapshot is missing: $config" >&2
      exit 1
    fi
    dt_load_config "$config" || exit 1
  else
    dt_prepare_config "$config" /run/dt_bbsr_config_snapshot.cfg || exit 1
  fi
  if ! dt_enabled dt_bbsr_sct && ! dt_enabled dt_bbsr_fwts && ! dt_enabled dt_bbsr_tpm; then
    echo "No BBSR tests selected."
    exit 0
  fi
  automation_enabled=True
  bbsr_fwts_enabled=False
  bbsr_tpm_enabled=False
  if dt_enabled dt_bbsr_fwts; then bbsr_fwts_enabled=True; fi
  if dt_enabled dt_bbsr_tpm; then bbsr_tpm_enabled=True; fi
else
  # Parse the SR run configuration.
  automation_enabled="`python3 /mnt/acs_tests/parser/Parser.py -automation`"
  if [ "$automation_enabled" == "True" ]; then
    bbsr_fwts_enabled="`python3 /mnt/acs_tests/parser/Parser.py -automation_bbsr_fwts_run`"
    bbsr_tpm_enabled="`python3 /mnt/acs_tests/parser/Parser.py -automation_bbsr_tpm_run`"
  fi
fi

# give linux time to finish initializing disks
sleep 5

if [ "$(which mokutil)" != "" ]; then
  SB_STATE=`mokutil --sb-state`
  echo $SB_STATE
  if [ "$SB_STATE" = "SecureBoot enabled" ]; then
    echo "The system is in SecureBoot mode"
  else
    echo "WARNING: The System is not in SecureBoot mode"
  fi
fi

RESULTS_DIR="/mnt/acs_results_template/acs_results"

# FWTS test execution

if [ "$automation_enabled" = "True" ] && [ "$bbsr_fwts_enabled" = "False" ]; then
  echo "BBSR FWTS disabled in config file"
elif [ -f /bin/bbsr_fwts_tests.ini ]; then
  test_list=$(grep -v "^#" /bin/bbsr_fwts_tests.ini | awk '{print $1}' | xargs)
  if [ -f "$YOCTO_FLAG" ]; then
    # The tpm2 checks in the FWTS list require ACPI.
    test_list=$(printf '%s\n' $test_list | grep -vw tpm2 | xargs)
    version="SystemReady devicetree band ACS v3.1.3"
  else
    version="SystemReady band ACS v3.1.1"
  fi
  echo "Test Executed are $test_list"
  mkdir -p "$RESULTS_DIR/bbsr/fwts"
  echo "$version" > "$RESULTS_DIR/bbsr/fwts/FWTSResults.log"
  fwts $test_list -f -r stdout >> "$RESULTS_DIR/bbsr/fwts/FWTSResults.log"
  sync /mnt
  sleep 5
fi

# TPM2 tests execution
if [ "$automation_enabled" = "False" ] || { [ "$automation_enabled" = "True" ] && [ "$bbsr_tpm_enabled" = "True" ]; }; then
  mkdir -p $RESULTS_DIR/bbsr/tpm2
  if [ -f /sys/kernel/security/tpm0/binary_bios_measurements ]; then
    echo "TPM2: dumping PCRs and event log"
    cp /sys/kernel/security/tpm0/binary_bios_measurements /tmp
    tpm2_eventlog /tmp/binary_bios_measurements > $RESULTS_DIR/bbsr/tpm2/eventlog.log
    echo "  Event log: $RESULTS_DIR/bbsr/tpm2/eventlog.log"
    tpm2_pcrread > $RESULTS_DIR/bbsr/tpm2/pcr.log
    echo "  PCRs: $RESULTS_DIR/bbsr/tpm2/pcr.log"
    rm /tmp/binary_bios_measurements
    if grep -q "pcrs:" "$RESULTS_DIR/bbsr/tpm2/eventlog.log"; then
        echo "PCR reg entry found at the end of eventlog, comparing eventlog vs pcr "
        #TPM2 logs event log v/s tpm.log check
        python3 /bin/verify_tpm_measurements.py $RESULTS_DIR/bbsr/tpm2/pcr.log $RESULTS_DIR/bbsr/tpm2/eventlog.log | tee $RESULTS_DIR/bbsr/tpm2/verify_tpm_measurements.log
    else
        echo "PCR reg entry not found at the end of event log, eventlog vs pcr comparision not possible "
    fi
    sync /mnt
    sleep 5
  else
     echo "TPM event log not found at /sys/kernel/security/tpm0/binary_bios_measurements"
  fi
else
  echo "***************** BBSR TPM is disabled in config file************************"
fi

# Run edk2 test parser for DT BBSR SCT
if [ -f "$YOCTO_FLAG" ] && dt_enabled dt_bbsr_sct; then
  # EDK2 test parser
  if [ -f "$RESULTS_DIR/bbsr/sct_results/Overall/Summary.ekl" ] &&
     [ -f "$RESULTS_DIR/bbsr/sct_results/Sequence/BBSR.seq" ]; then
    echo "Running edk2-test-parser tool "
    mkdir -p $RESULTS_DIR/edk2-test-parser
    cd /usr/bin/edk2-test-parser
    ./parser.py --md $RESULTS_DIR/edk2-test-parser/edk2-test-parser-bbsr.log --config BBSR.yaml $RESULTS_DIR/bbsr/sct_results/Overall/Summary.ekl $RESULTS_DIR/bbsr/sct_results/Sequence/BBSR.seq > /dev/null 2>&1
    cd -
    echo "edk2-test-parser run completed"
    sync /mnt
    sleep 5
  else
    echo "BBSR SCT result does not exist, cannot run edk2-test-parser tool"
  fi
fi

# Ensure system information is available before parsing BBSR results. Reuse an
# existing dmidecode file; otherwise collect it because the secureboot flow
# exits before the normal Linux dump.
LINUX_DUMP_DIR="$RESULTS_DIR/linux_dump"
DMIDECODE_LOG="$LINUX_DUMP_DIR/dmidecode.txt"

if [ -s "$DMIDECODE_LOG" ]; then
  echo "Using existing dmidecode log at $DMIDECODE_LOG"
else
  mkdir -p "$LINUX_DUMP_DIR"
  echo "Collecting dmidecode for BBSR results"
  dmidecode > "$DMIDECODE_LOG" 2>&1
fi

# ACS log parser run

echo "Running acs log parser tool "
if [ -d "$RESULTS_DIR" ]; then
  if [ -d "$RESULTS_DIR/acs_summary" ]; then
      rm -r $RESULTS_DIR/acs_summary
  fi
  /usr/bin/log_parser/main_log_parser.sh $RESULTS_DIR /mnt/acs_tests/config/acs_config.txt /mnt/acs_tests/config/system_config.txt /mnt/acs_tests/config/acs_waiver.json
  # Creating config directory in the results (secure flow)
  mkdir -p "$RESULTS_DIR/acs_summary/config"
  # Copy waiver and system config into results
  if [ -f /mnt/acs_tests/config/acs_waiver.json ]; then
    cp /mnt/acs_tests/config/acs_waiver.json "$RESULTS_DIR/acs_summary/config/"
  fi
  if [ -f /mnt/acs_tests/config/system_config.txt ]; then
    cp /mnt/acs_tests/config/system_config.txt "$RESULTS_DIR/acs_summary/config/"
  fi
  if [ -f /mnt/acs_tests/config/acs_run_config.ini ]; then
    cp /mnt/acs_tests/config/acs_run_config.ini "$RESULTS_DIR/acs_summary/config/"
  fi
  if [ -f "$YOCTO_FLAG" ] && [ -f "$dt_config_path" ]; then
    cp "$dt_config_path" "$RESULTS_DIR/acs_summary/config/acs_run_config_dt.cfg"
  fi
  # Copying systemready-commit.log into result directory
  if [ -f /mnt/acs_tests/systemready-commit.log ]; then
    cp /mnt/acs_tests/systemready-commit.log "$RESULTS_DIR/acs_summary/config/"
  fi
  # Copying acs_config.txt into result directory
  if [ -f /mnt/acs_tests/config/acs_config.txt ]; then
    cp /mnt/acs_tests/config/acs_config.txt "$RESULTS_DIR/acs_summary/config/"
  fi

  echo "Please wait acs results are syncing on storage medium."
  sync /mnt
  sleep 60
fi

#init.sh will print BBSR run completed.
#echo "ACS test run completed"  
exit 0
