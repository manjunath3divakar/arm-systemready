#!/bin/sh
# Copyright (c) 2026, Arm Limited or its affiliates. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

dt_check_config_ready() {
    if [ -e "$1.pending" ]; then
        echo "Interrupted config save. Highlight a DT boot entry in GRUB and press t to recover." >&2
        return 1
    fi
}

dt_load_config() {
    dt_config_path=${1:-/mnt/acs_tests/config/acs_run_config_dt.cfg}
    dt_check_config_ready "$dt_config_path" || return 1
    dt_selected_keys=$(dt_config_read "$dt_config_path" ${2:+"$2"}) || return 1
    if dt_enabled dt_selection_enabled; then
        dt_selection_enabled=1
    else
        dt_selection_enabled=0
    fi
}

dt_enabled() {
    case " $dt_selected_keys " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

dt_normal_work_selected() {
    for dt_selected in ${1-$dt_selected_keys}; do
        case "$dt_selected" in
            dt_selection_enabled|dt_bbsr_*|dt_scmi) ;;
            *) return 0 ;;
        esac
    done
    return 1
}
