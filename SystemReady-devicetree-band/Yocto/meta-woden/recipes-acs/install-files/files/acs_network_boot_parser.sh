#!/bin/sh

# @file
# Copyright (c) 2025, Arm Limited or its affiliates. All rights reserved.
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


RESULTS_DIR="/mnt/acs_results_template/acs_results/network_boot"
RESULTS_LOG="${RESULTS_DIR}/network_boot_results.log"
APP_DIR="/mnt/acs_tests/app"

mkdir -p "${RESULTS_DIR}" || exit 1

status="FAILED"
if [ -f "${APP_DIR}/network_boot_failed.flag" ]; then
    detail="Network boot handoff: FAILED (firmware could not launch the network image)"
elif [ ! -f "${APP_DIR}/network_boot_success.flag" ]; then
    detail="Network boot handoff: FAILED (network image did not confirm completion)"
elif [ ! -f "${RESULTS_LOG}" ] || ! grep -Fqx '[INFO] network_boot_checks' "${RESULTS_LOG}"; then
    detail="network_boot_results.log: FAILED (setup log missing under ${RESULTS_DIR})"
else
    detail="Logs captured: PASSED (lsblk, blkid and dmesg logs exist)"
    status="PASSED"
    for evidence in lsblk.txt blkid.txt dmesg.txt; do
        if [ ! -f "${RESULTS_DIR}/${evidence}" ] || [ ! -s "${RESULTS_DIR}/${evidence}" ]; then
            detail="Logs captured: FAILED (missing or empty log: ${evidence})"
            status="FAILED"
            break
        fi
    done
fi

result=$(printf '%s\n' "${detail}" "Network_Boot_Result: ${status}")
if [ -f "${RESULTS_LOG}" ]; then
    cat "${RESULTS_LOG}" || exit 1
    # A reset can occur after recording the result and before clearing flags.
    previous=$(tail -n 2 "${RESULTS_LOG}") || exit 1
    if [ "${previous}" = "${result}" ]; then
        exit 0
    fi
fi
printf '%s\n' "${result}" >> "${RESULTS_LOG}" || exit 1
printf '%s\n' "${result}"
