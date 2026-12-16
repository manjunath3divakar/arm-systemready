// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026, Arm Limited or its affiliates.

#include <errno.h>
#include <stdio.h>
#include <string.h>
#include "dt_run_config.h"

/* Print space-separated effective key names for the Linux dispatch scripts. */
int main(int argc, char **argv)
{
    unsigned char buffer[DT_CONFIG_MAX_SIZE + 1];
    ACS_DT_CONFIG config = {0};
    unsigned int i;
    FILE *file;
    int linux_only = argc == 3 && strcmp(argv[2], "linux") == 0;

    if (argc != 2 && !linux_only) {
        fprintf(stderr, "Usage: %s CONFIG [linux]\n", argv[0]);
        return 1;
    }

    file = fopen(argv[1], "rb");
    if (file == NULL) {
        if (errno != ENOENT) {
            perror(argv[1]);
            return 1;
        }
        /* Images without a config use the normal automation defaults. */
    } else {
        size_t size = fread(buffer, 1, sizeof(buffer), file);
        if (ferror(file)) {
            perror(argv[1]);
            fclose(file);
            return 1;
        }
        fclose(file);
        unsigned long line = dt_config_parse(buffer, size, &config);
        if (line) {
            fprintf(stderr, "%s: invalid DT run config at line %lu\n", argv[1], line);
            /* Let fresh runs distinguish malformed text from read errors. */
            return 2;
        }
    }

    for (i = 0; i < DT_KEY_COUNT; i++) {
        if (linux_only && i != DT_SELECTION_ENABLED &&
            (i < DT_LINUX_DEBUG || i > DT_RESERVED_MEMORY))
            continue;
        if (dt_config_enabled(&config, i))
            printf("%s ", dt_config_keys[i]);
    }
    putchar('\n');
    return 0;
}
