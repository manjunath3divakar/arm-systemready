/** @file
  Edit the DT automation stage selection on a firmware text console.

  Copyright (c) 2026, Arm Limited or its affiliates. All rights reserved.
  SPDX-License-Identifier: Apache-2.0
**/

#include "DtConfigEditor.h"

#include <Library/PrintLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiLib.h>

STATIC CONST CHAR16 *CONST mStageNames[DT_KEY_COUNT] = {
  [DT_EBBR_SCT]        = L"EBBR SCT (UEFI)",
  [DT_CAPSULE_INFO]    = L"Capsule information (FMP / ESRT)",
  [DT_UEFI_DEBUG]      = L"UEFI debug logs",
  [DT_BSA_UEFI]        = L"BSA (UEFI)",
  [DT_PFDI]            = L"PFDI (UEFI)",
  [DT_UEFI_PING]       = L"UEFI network ping",
  [DT_CAPSULE_UPDATE]  = L"Capsule update",
  [DT_NETWORK_BOOT]    = L"Network boot",
  [DT_LINUX_DEBUG]     = L"Linux debug logs",
  [DT_EBBR_FWTS]       = L"EBBR FWTS (Linux)",
  [DT_BSA_LINUX]       = L"BSA (Linux)",
  [DT_DRIVER_INFO]     = L"Linux driver information",
  [DT_DTB_ALIGNMENT]   = L"DTB alignment",
  [DT_VALIDATE]        = L"Devicetree schema validation",
  [DT_PSCI]            = L"PSCI",
  [DT_SPIN_TABLE]      = L"Spin table",
  [DT_KSELFTEST]       = L"Linux kernel selftests",
  [DT_ETHTOOL]         = L"ethtool",
  [DT_BLOCK_IO]        = L"Block I/O",
  [DT_POST_SCRIPT]     = L"Post script",
  [DT_RUNTIME_MAPPING] = L"UEFI runtime memory mapping",
  [DT_RESERVED_MEMORY] = L"Reserved memory",
  [DT_BBSR_SCT]        = L"BBSR SCT",
  [DT_BBSR_FWTS]       = L"BBSR FWTS",
  [DT_BBSR_TPM]        = L"BBSR TPM",
  [DT_SCMI]            = L"SCMI compliance"
};

STATIC
VOID
EnableCustom (
  IN OUT ACS_DT_CONFIG  *Config
  )
{
  UINTN  Index;

  if (!Config->values[DT_SELECTION_ENABLED]) {
    // In Standard every stage is effectively enabled, even with a zero on disk.
    for (Index = 1; Index < DT_KEY_COUNT; Index++) {
      Config->values[Index] = 1;
    }

    Config->values[DT_SELECTION_ENABLED] = 1;
  }
}

// Leave the last column unused. Some serial terminals wrap there immediately.
STATIC
VOID
WriteLine (
  IN CONST CHAR16  *Text,
  IN UINTN         Columns,
  IN BOOLEAN       NewLine
  )
{
  CHAR16  Line[128];
  UINTN   Length;

  for (Length = 0; (Length + 1 < Columns) &&
                   (Length + 1 < ARRAY_SIZE (Line)) && (Text[Length] != 0); Length++) {
    Line[Length] = Text[Length];
  }

  Line[Length] = 0;
  gST->ConOut->OutputString (gST->ConOut, Line);
  if (NewLine) {
    gST->ConOut->OutputString (gST->ConOut, L"\r\n");
  }
}

STATIC
VOID
ShowMenu (
  IN CONST ACS_DT_CONFIG  *Config,
  IN CONST DT_MENU_SCOPE  *Scope,
  IN UINTN                Selected,
  IN OUT UINTN            *Top,
  IN EFI_STATUS           SaveStatus
  )
{
  EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL  *Output;
  UINTN                            Columns;
  UINTN                            Rows;
  UINTN                            Visible;
  UINTN                            Index;
  BOOLEAN                          Compact;
  BOOLEAN                          Custom;
  CHAR16                           Line[128];

  Output = gST->ConOut;
  if (EFI_ERROR (Output->QueryMode (Output, Output->Mode->Mode, &Columns, &Rows)) ||
      (Rows == 0) || (Columns == 0)) {
    Rows    = 25;
    Columns = 80;
  }

  Compact = (BOOLEAN)(Rows < 8);
  // Reserve header and help lines so the selected row remains visible.
  Visible = Compact ? ((Rows > 2) ? Rows - 2 : 1) : Rows - 4;
  if (Selected < *Top) {
    *Top = Selected;
  } else if (Selected - *Top >= Visible) {
    *Top = Selected - Visible + 1;
  }

  Custom = (BOOLEAN)Config->values[DT_SELECTION_ENABLED];
  Output->ClearScreen (Output);
  if (EFI_ERROR (SaveStatus)) {
    UnicodeSPrint (Line, sizeof (Line), L"Save failed: %r. S retry, Q discard.", SaveStatus);
  } else {
    UnicodeSPrint (
      Line, sizeof (Line), L"%s | %s | %u/%u%s",
      Scope->Title, Custom ? L"Custom" : L"Standard",
      (UINT32)(Selected - Scope->First + 1), (UINT32)(Scope->Last - Scope->First + 1),
      (Compact && !Custom) ? L" | Toggle for Custom" : L""
      );
  }

  WriteLine (Line, Columns, TRUE);
  if (!Compact) {
    WriteLine (
      Custom ? L"Checked stages run for the chosen boot entry." :
               L"Toggling a checkbox activates Custom. Standard runs this entry's usual stages.",
      Columns, TRUE
      );
  }

  for (Index = *Top; (Index <= Scope->Last) && (Index - *Top < Visible); Index++) {
    UnicodeSPrint (
      Line, sizeof (Line), L"%c [%c] %s", (Index == Selected) ? L'>' : L' ',
      dt_config_enabled (Config, (unsigned int)Index) ? L'x' : L' ', mStageNames[Index]
      );
    WriteLine (Line, Columns, TRUE);
  }

  if (Compact) {
    WriteLine (L"S save  Q discard  J/K move  Space toggle", Columns, FALSE);
  } else {
    WriteLine (L"Up/K  Down/J  Space/Enter toggle", Columns, TRUE);
    WriteLine (L"S save  Q/Esc discard", Columns, FALSE);
  }
}

EFI_STATUS
DtEditMenu (
  IN CHAR16               *Path,
  IN OUT ACS_DT_CONFIG    *Config,
  IN CONST DT_MENU_SCOPE  *Scope
  )
{
  ACS_DT_CONFIG  Draft;
  EFI_INPUT_KEY  Key;
  EFI_STATUS     Status;
  EFI_STATUS     SaveStatus;
  UINTN          Event;
  UINTN          Selected;
  UINTN          Top;
  CHAR16         Ch;

  Draft      = *Config;
  SaveStatus = EFI_SUCCESS;
  Selected   = Scope->First;
  Top        = Selected;
  for (;;) {
    ShowMenu (&Draft, Scope, Selected, &Top, SaveStatus);
    do {
      Status = gBS->WaitForEvent (1, &gST->ConIn->WaitForKey, &Event);
      if (EFI_ERROR (Status)) {
        return Status;
      }

      Status = gST->ConIn->ReadKeyStroke (gST->ConIn, &Key);
    } while (Status == EFI_NOT_READY);
    if (EFI_ERROR (Status)) {
      return Status;
    }

    Ch = Key.UnicodeChar;
    if ((Ch >= L'A') && (Ch <= L'Z')) {
      Ch += L'a' - L'A';
    }

    if ((Key.ScanCode == SCAN_ESC) || (Ch == 0x1b) || (Ch == L'q')) {
      Print (L"\r\nDiscarded pending changes.\r\n");
      return EFI_SUCCESS;
    }

    if (Ch == L's') {
      SaveStatus = DtSaveConfig (Path, &Draft);
      if (!EFI_ERROR (SaveStatus)) {
        *Config = Draft;
        Print (L"\r\nDT configuration saved.\r\n");
        return EFI_SUCCESS;
      }
    } else if ((Key.ScanCode == SCAN_UP) || (Ch == L'k')) {
      if (Selected > Scope->First) {
        Selected--;
      }
    } else if ((Key.ScanCode == SCAN_DOWN) || (Ch == L'j')) {
      if (Selected < Scope->Last) {
        Selected++;
      }
    } else if ((Ch == L' ') || (Ch == L'\r') || (Ch == L'\n')) {
      EnableCustom (&Draft);
      Draft.values[Selected] ^= 1;
    }
  }
}
