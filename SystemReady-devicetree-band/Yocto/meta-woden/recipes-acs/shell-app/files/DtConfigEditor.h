/** @file
  Interactive configuration of the next DT automation run.

  Copyright (c) 2026, Arm Limited or its affiliates. All rights reserved.
  SPDX-License-Identifier: Apache-2.0
**/

#ifndef DT_CONFIG_EDITOR_H_
#define DT_CONFIG_EDITOR_H_

#include <Uefi.h>
#include "dt_run_config.h"

typedef struct {
  CONST CHAR16  *Argument;
  CONST CHAR16  *Title;
  UINTN         First;
  UINTN         Last;
} DT_MENU_SCOPE;

EFI_STATUS
DtBootConfigPath (
  OUT CHAR16  **Path
  );

EFI_STATUS
DtEditMenu (
  IN CHAR16               *Path,
  IN OUT ACS_DT_CONFIG    *Config,
  IN CONST DT_MENU_SCOPE  *Scope
  );

EFI_STATUS
DtSaveConfig (
  IN CHAR16               *Path,
  IN CONST ACS_DT_CONFIG  *Config
  );

EFI_STATUS
DtRecoverConfig (
  IN CHAR16  *Path
  );

#endif
