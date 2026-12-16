/** @file
  Read DT ACS run settings or open the explicitly requested editor.

  Copyright (c) 2026, Arm Limited or its affiliates. All rights reserved.
  SPDX-License-Identifier: Apache-2.0
**/

#include <Uefi.h>
#include <Library/BaseLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/ShellCEntryLib.h>
#include <Library/ShellLib.h>
#include <Library/UefiLib.h>

#include "DtConfigEditor.h"

// Linux Boot shares its Linux stages with the full bbr/bsa run.
STATIC CONST DT_MENU_SCOPE  mScopes[] = {
  { L"normal", L"bbr/bsa",                      DT_EBBR_SCT,    DT_RESERVED_MEMORY },
  { L"linux",  L"Linux Boot",                   DT_LINUX_DEBUG, DT_RESERVED_MEMORY },
  { L"bbsr",   L"BBSR Compliance (Automation)", DT_BBSR_SCT,    DT_BBSR_TPM        },
  { L"scmi",   L"SCMI Compliance",              DT_SCMI,        DT_SCMI            }
};

STATIC
EFI_STATUS
ReadSettings (
  IN CHAR16          *Path,
  OUT ACS_DT_CONFIG  *Config,
  OUT BOOLEAN        *InvalidConfig
  )
{
  EFI_STATUS         Status;
  SHELL_FILE_HANDLE  File;
  UINT64             FileSize;
  UINTN              Size;
  UINT8              *Buffer;
  unsigned long      BadLine;

  *InvalidConfig = FALSE;
  Status = ShellOpenFileByName (Path, &File, EFI_FILE_MODE_READ, 0);
  if (Status == EFI_NOT_FOUND) {
    Print (L"DT config file absent. Using default automation.\r\n");
    return EFI_SUCCESS;
  }

  if (EFI_ERROR (Status)) {
    return Status;
  }

  Status = ShellGetFileSize (File, &FileSize);
  if (!EFI_ERROR (Status) && (FileSize > DT_CONFIG_MAX_SIZE)) {
    *InvalidConfig = TRUE;
    Print (L"DT configuration exceeds %u bytes.\r\n", DT_CONFIG_MAX_SIZE);
    Status = EFI_BAD_BUFFER_SIZE;
  }

  if (!EFI_ERROR (Status)) {
    Size   = (UINTN)FileSize;
    Buffer = AllocateZeroPool (Size + 1);
    if (Buffer == NULL) {
      Status = EFI_OUT_OF_RESOURCES;
    } else {
      Status = ShellReadFile (File, &Size, Buffer);
      if (!EFI_ERROR (Status) && (Size != FileSize)) {
        Status = EFI_DEVICE_ERROR;
      }

      if (!EFI_ERROR (Status)) {
        BadLine = dt_config_parse (Buffer, (unsigned long)Size, Config);
        if (BadLine != 0) {
          *InvalidConfig = TRUE;
          Print (L"Invalid DT configuration at line %u. Check the setting and master switch.\r\n", (UINT32)BadLine);
          Status = EFI_INVALID_PARAMETER;
        }
      }

      FreePool (Buffer);
    }
  }

  ShellCloseFile (&File);
  return Status;
}

// Return 0 for the same selection, 3 for a different one, or 1 on failure.
STATIC
INTN
CompareSettings (
  IN CHAR16  *Profile,
  IN CHAR16  *PreviousPath,
  IN CHAR16  *CurrentPath
  )
{
  CONST DT_MENU_SCOPE  *Scope;
  ACS_DT_CONFIG        Previous = { { 0 } };
  ACS_DT_CONFIG        Current = { { 0 } };
  BOOLEAN              InvalidConfig;
  EFI_STATUS           Status;
  UINTN                Index;

  Scope = NULL;
  for (Index = 0; Index < ARRAY_SIZE (mScopes); Index++) {
    if (StrCmp (Profile, mScopes[Index].Argument) == 0) {
      Scope = &mScopes[Index];
      break;
    }
  }

  if (Scope == NULL) {
    return 1;
  }

  Status = ReadSettings (CurrentPath, &Current, &InvalidConfig);
  if (EFI_ERROR (Status)) {
    return 1;
  }

  Status = ReadSettings (PreviousPath, &Previous, &InvalidConfig);
  if (EFI_ERROR (Status)) {
    return InvalidConfig ? 3 : 1;
  }

  if (Previous.values[DT_SELECTION_ENABLED] != Current.values[DT_SELECTION_ENABLED]) {
    return 3;
  }

  for (Index = Scope->First; Index <= Scope->Last; Index++) {
    if (dt_config_enabled (&Previous, (unsigned int)Index) !=
        dt_config_enabled (&Current, (unsigned int)Index)) {
      return 3;
    }
  }

  return 0;
}

INTN
EFIAPI
ShellAppMain (
  IN UINTN    Argc,
  IN CHAR16   **Argv
  )
{
  EFI_STATUS  Status;
  ACS_DT_CONFIG  Config = { { 0 } };
  CHAR16      Name[32];
  UINTN       Index;
  BOOLEAN     Enabled;
  BOOLEAN     InvalidConfig;
  CHAR16      *Path;

  if ((Argc == 5) && (StrCmp (Argv[1], L"--compare") == 0)) {
    return CompareSettings (Argv[2], Argv[3], Argv[4]);
  }

  if ((Argc == 3) && (StrCmp (Argv[1], L"--edit") == 0)) {
    for (Index = 0; Index < ARRAY_SIZE (mScopes); Index++) {
      if (StrCmp (Argv[2], mScopes[Index].Argument) == 0) {
        break;
      }
    }

    if (Index == ARRAY_SIZE (mScopes)) {
      Print (L"Unknown DT editor scope '%s'. Choose normal, linux, bbsr or scmi.\r\n", Argv[2]);
      return 1;
    }

    Path = NULL;
    Status = DtBootConfigPath (&Path);
    if (!EFI_ERROR (Status)) {
      // Only the explicitly opened editor may recover an interrupted save.
      Status = DtRecoverConfig (Path);
    }

    if (!EFI_ERROR (Status)) {
      Status = ReadSettings (Path, &Config, &InvalidConfig);
    }

    if (!EFI_ERROR (Status)) {
      Status = DtEditMenu (Path, &Config, &mScopes[Index]);
    }

    if (EFI_ERROR (Status)) {
      Print (L"Cannot edit the DT run configuration: %r\r\n", Status);
      ShellPromptForResponse (ShellPromptResponseTypeEnterContinue, L"Press Enter to return to GRUB.\r\n", NULL);
    }

    if (Path != NULL) {
      FreePool (Path);
    }

    return EFI_ERROR (Status) ? 1 : 0;
  }

  if ((Argc != 2) || (Argv[1][0] == L'-')) {
    Print (L"Usage: DtRunConfig.efi <config-path> | --edit <normal|linux|bbsr|scmi>\r\n"
           L"       DtRunConfig.efi --compare <profile> <previous-config> <current-config>\r\n");
    return 1;
  }

  Status = ReadSettings (Argv[1], &Config, &InvalidConfig);
  if (EFI_ERROR (Status)) {
    // dt_run_config.nsh may replace a fresh malformed snapshot, never an I/O failure.
    if (InvalidConfig) {
      return 2;
    }
    Print (L"Unable to load %s: %r\r\n", Argv[1], Status);
    return 1;
  }

  for (Index = 0; Index < DT_KEY_COUNT; Index++) {
    Enabled = (BOOLEAN)dt_config_enabled (&Config, (unsigned int)Index);
    Status  = AsciiStrToUnicodeStrS (dt_config_keys[Index], Name, ARRAY_SIZE (Name));
    if (!EFI_ERROR (Status)) {
      Status = ShellSetEnvironmentVariable (Name, Enabled ? L"1" : L"0", TRUE);
    }

    if (EFI_ERROR (Status)) {
      Print (L"Could not publish DT setting %a: %r\r\n", dt_config_keys[Index], Status);
      return 1;
    }
  }

  return 0;
}
