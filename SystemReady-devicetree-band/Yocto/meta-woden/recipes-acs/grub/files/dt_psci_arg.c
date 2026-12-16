/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Copyright (c) 2026, Arm Limited or its affiliates. */

#include <grub/command.h>
#include <grub/dl.h>
#include <grub/env.h>
#include <grub/file.h>
#include <grub/misc.h>
#include <grub/mm.h>

#include "dt_run_config.h"

GRUB_MOD_LICENSE ("GPLv3+");

#define DT_EDITABLE_CONFIG "/acs_tests/config/acs_run_config_dt.cfg"
static const char normal_active[] = "/acs_tests/app/dt_normal_config_seen.flag";
static const char normal_snapshot[] = "/acs_tests/app/dt_normal_config_snapshot.cfg";
static grub_command_t command;

static grub_err_t
use_default_config (const char *path, unsigned long bad_line)
{
  /* Pass the fallback to Linux so it uses the same selection for this boot. */
  grub_err_t err = grub_env_set ("dt_psci_arg", "dt_config_default");

  if (!err)
    grub_printf ("Invalid DT configuration in %s at line %lu.\n"
                 "DT configuration contains invalid values or strings.\n"
                 "Running default configuration.\n", path, bad_line);
  return err;
}

static grub_err_t
select_psci (grub_command_t cmd __attribute__ ((unused)), int argc, char **argv)
{
  const char *config_path = DT_EDITABLE_CONFIG;
  grub_file_t file;
  int active_run = 0;
  grub_off_t size;
  unsigned char *buffer;
  grub_err_t err;
  unsigned long bad_line;
  ACS_DT_CONFIG config;
  int direct_linux, normal;

  if (argc != 1)
    return grub_error (GRUB_ERR_BAD_ARGUMENT, "expected linux, normal or scmi");
  normal = grub_strcmp (argv[0], "normal") == 0;
  direct_linux = grub_strcmp (argv[0], "linux") == 0;
  if (!direct_linux && !normal && grub_strcmp (argv[0], "scmi") != 0)
    return grub_error (GRUB_ERR_BAD_ARGUMENT, "unknown ACS boot entry");

  if (normal || direct_linux)
    {
      file = grub_file_open (normal_active, GRUB_FILE_TYPE_FS_SEARCH);
      if (file)
        {
          grub_file_close (file);
          /* Linux Boot leaves an unfinished bbr/bsa run at the Linux prompt. */
          if (direct_linux)
            return grub_env_set ("dt_psci_arg", "initcall_blacklist=psci_checker");
          active_run = 1;
          config_path = normal_snapshot;
        }
      else if (grub_errno == GRUB_ERR_FILE_NOT_FOUND)
        grub_errno = GRUB_ERR_NONE;
      else
        return grub_errno;
    }
  if (!active_run)
    {
      file = grub_file_open (DT_EDITABLE_CONFIG ".pending", GRUB_FILE_TYPE_FS_SEARCH);
      if (file)
        {
          grub_file_close (file);
          return grub_error (GRUB_ERR_BAD_ARGUMENT,
                             "interrupted config save; highlight a DT boot entry and press t to recover");
        }
      if (grub_errno != GRUB_ERR_FILE_NOT_FOUND)
        return grub_errno;
      grub_errno = GRUB_ERR_NONE;
    }
  file = grub_file_open (config_path, GRUB_FILE_TYPE_CONFIG);
  if (!file)
    {
      if (active_run || grub_errno != GRUB_ERR_FILE_NOT_FOUND)
        return grub_errno;
      grub_errno = GRUB_ERR_NONE;
      return grub_env_set ("dt_psci_arg", "");
    }

  size = grub_file_size (file);
  if (size == 0 || size > DT_CONFIG_MAX_SIZE)
    {
      grub_file_close (file);
      if (!active_run)
        return use_default_config (config_path, 1);
      return grub_error (GRUB_ERR_BAD_ARGUMENT, "invalid size of %s", config_path);
    }
  buffer = grub_malloc ((grub_size_t) size);
  if (!buffer)
    {
      grub_file_close (file);
      return grub_errno;
    }

  if (grub_file_read (file, buffer, size) != (grub_ssize_t) size)
    err = grub_error (GRUB_ERR_READ_ERROR, "cannot read %s", config_path);
  else
    {
      bad_line = dt_config_parse (buffer, (unsigned long) size, &config);
      if (bad_line && !active_run)
        err = use_default_config (config_path, bad_line);
      else if (bad_line)
        err = grub_error (GRUB_ERR_BAD_ARGUMENT, "invalid %s line %lu", config_path, bad_line);
      else if (!config.values[DT_SELECTION_ENABLED])
        err = grub_env_set ("dt_psci_arg", "");
      else if ((normal || direct_linux) && dt_config_enabled (&config, DT_PSCI))
        err = grub_env_set ("dt_psci_arg", "psci_checker=enable");
      else
        err = grub_env_set ("dt_psci_arg", "initcall_blacklist=psci_checker");
    }

  grub_free (buffer);
  grub_file_close (file);
  return err;
}

GRUB_MOD_INIT (dt_psci_arg)
{
  command = grub_register_command ("dt_psci_arg", select_psci, "linux|normal|scmi",
                                   "Read the DT selection before starting Linux.");
}

GRUB_MOD_FINI (dt_psci_arg)
{
  grub_unregister_command (command);
}
