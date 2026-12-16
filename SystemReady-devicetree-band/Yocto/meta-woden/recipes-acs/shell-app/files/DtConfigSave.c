/** @file
  Save the editable DT automation config on FAT, including on firmware
  without file rename or truncate support.

  Copyright (c) 2026, Arm Limited or its affiliates.
  SPDX-License-Identifier: Apache-2.0
**/
#include <Uefi.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/ShellLib.h>
#include <Library/UefiLib.h>

#include "DtConfigEditor.h"

STATIC
EFI_STATUS
ReadBytes (
  IN CONST CHAR16 *Path,
  OUT UINT8       **Bytes,
  OUT UINTN       *Size
  )
{
  EFI_STATUS        Status;
  EFI_STATUS        Closed;
  SHELL_FILE_HANDLE File;
  UINT64            Length;

  *Bytes = NULL;
  *Size  = 0;
  Status = ShellOpenFileByName (Path, &File, EFI_FILE_MODE_READ, 0);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Status = ShellGetFileSize (File, &Length);
  if (!EFI_ERROR (Status)) {
    if (Length > DT_CONFIG_MAX_SIZE) {
      Status = EFI_BAD_BUFFER_SIZE;
    } else {
      *Bytes = AllocatePool ((UINTN)Length + 1);
      if (*Bytes == NULL) {
        Status = EFI_OUT_OF_RESOURCES;
      } else {
        *Size  = (UINTN)Length;
        Status = ShellReadFile (File, Size, *Bytes);
        if (!EFI_ERROR (Status) && (*Size != Length)) {
          Status = EFI_DEVICE_ERROR;
        }
      }
    }
  }

  Closed = ShellCloseFile (&File);
  if (!EFI_ERROR (Status)) {
    Status = Closed;
  }
  if (EFI_ERROR (Status) && (*Bytes != NULL)) {
    FreePool (*Bytes);
    *Bytes = NULL;
  }
  return Status;
}

// ShellDeleteFile may report a positive warning while leaving the file in place.
STATIC
EFI_STATUS
RemoveFile (
  IN CONST CHAR16 *Path
  )
{
  EFI_STATUS        Status;
  SHELL_FILE_HANDLE File;
  EFI_FILE_INFO     *Info;

  Status = ShellOpenFileByName (Path, &File, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE, 0);
  if (Status == EFI_NOT_FOUND) {
    return EFI_SUCCESS;
  }
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Info = ShellGetFileInfo (File);
  if (Info == NULL) {
    ShellCloseFile (&File);
    return EFI_DEVICE_ERROR;
  }
  if ((Info->Attribute & EFI_FILE_DIRECTORY) != 0) {
    FreePool (Info);
    ShellCloseFile (&File);
    return EFI_ACCESS_DENIED;
  }

  FreePool (Info);
  Status = ShellDeleteFile (&File);
  return (Status == EFI_WARN_DELETE_FAILURE) ? EFI_ACCESS_DENIED : Status;
}

STATIC
EFI_STATUS
CheckContents (
  IN CONST CHAR16 *Path,
  IN CONST UINT8  *Bytes,
  IN UINTN        Size
  )
{
  EFI_STATUS Status;
  UINT8      *Actual;
  UINTN      Count;

  Status = ReadBytes (Path, &Actual, &Count);
  if (!EFI_ERROR (Status)) {
    if ((Count != Size) || (CompareMem (Bytes, Actual, Size) != 0)) {
      Status = EFI_COMPROMISED_DATA;
    }
    FreePool (Actual);
  }
  return Status;
}

STATIC
EFI_STATUS
WriteVerified (
  IN CONST CHAR16 *Path,
  IN CONST UINT8  *Bytes,
  IN UINTN        Size
  )
{
  EFI_STATUS        Status;
  EFI_STATUS        Closed;
  SHELL_FILE_HANDLE File;
  UINTN             Count;

  Status = RemoveFile (Path);
  if (EFI_ERROR (Status)) {
    return Status;
  }
  Status = ShellOpenFileByName (Path, &File, EFI_FILE_MODE_CREATE | EFI_FILE_MODE_WRITE | EFI_FILE_MODE_READ, 0);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Count = Size;
  Status = ShellWriteFile (File, &Count, (VOID *)Bytes);
  if (!EFI_ERROR (Status) && (Count != Size)) {
    Status = EFI_DEVICE_ERROR;
  }
  if (!EFI_ERROR (Status)) {
    Status = ShellFlushFile (File);
  }
  Closed = ShellCloseFile (&File);
  if (!EFI_ERROR (Status)) {
    Status = Closed;
  }
  return EFI_ERROR (Status) ? Status : CheckContents (Path, Bytes, Size);
}

STATIC
EFI_STATUS
Validate (
  IN CONST UINT8         *Bytes,
  IN UINTN               Size,
  IN CONST ACS_DT_CONFIG *Expected OPTIONAL
  )
{
  UINT8         *Copy;
  ACS_DT_CONFIG Parsed;
  EFI_STATUS    Status;

  if (Size == 0 || Size > DT_CONFIG_MAX_SIZE) {
    return EFI_BAD_BUFFER_SIZE;
  }
  // The parser normalizes its input in place. Keep the exact backup bytes.
  Copy = AllocateCopyPool (Size, Bytes);
  if (Copy == NULL) {
    return EFI_OUT_OF_RESOURCES;
  }
  Status = EFI_SUCCESS;
  if ((dt_config_parse (Copy, (unsigned long)Size, &Parsed) != 0) ||
      ((Expected != NULL) && (CompareMem (Expected->values, Parsed.values, sizeof (Parsed.values)) != 0))) {
    Status = EFI_COMPROMISED_DATA;
  }
  FreePool (Copy);
  return Status;
}

// The input has already passed the shared parser. Preserve comments, key
// order and whitespace, convert supported host encodings to plain ASCII,
// and append omitted settings so the saved file lists every stage.
STATIC
EFI_STATUS
Render (
  IN CONST UINT8         *Original,
  IN UINTN               OriginalSize,
  IN CONST ACS_DT_CONFIG *Config,
  OUT UINT8              **Bytes,
  OUT UINTN              *Size
  )
{
  BOOLEAN Seen[DT_KEY_COUNT] = { FALSE };
  UINTN   Stride;
  UINTN   Offset;
  UINTN   Pos;
  UINTN   Start;
  UINTN   End;
  UINTN   Key;
  UINTN   Length;
  UINTN   I;
  UINT8   *Out;

  Stride = 1;
  Offset = 0;
  if ((OriginalSize >= 2) && (Original[0] == 0xFF) && (Original[1] == 0xFE)) {
    Offset = Stride = 2;
  } else if ((OriginalSize >= 3) && (Original[0] == 0xEF) && (Original[1] == 0xBB) && (Original[2] == 0xBF)) {
    Offset = 3;
  }

  Out = AllocatePool (DT_CONFIG_MAX_SIZE + 1);
  if (Out == NULL) {
    return EFI_OUT_OF_RESOURCES;
  }
  Length = 0;
  for (; Offset < OriginalSize; Offset += Stride) {
    Out[Length++] = Original[Offset];
  }

  Pos = 0;
  while (Pos < Length) {
    while ((Pos < Length) && dt_space (Out[Pos])) {
      Pos++;
    }
    if ((Pos < Length) && (Out[Pos] == 's')) {
      Pos += 3; // set
      while (dt_space (Out[Pos])) {
        Pos++;
      }
      Start = Pos;
      while ((Out[Pos] != '=') && !dt_space (Out[Pos])) {
        Pos++;
      }
      End = Pos;
      while (dt_space (Out[Pos])) {
        Pos++;
      }
      Pos++; // '='
      while (dt_space (Out[Pos])) {
        Pos++;
      }
      for (Key = 0; Key < DT_KEY_COUNT; Key++) {
        if (dt_key_matches (Out + Start, Out + End, dt_config_keys[Key])) {
          Out[Pos]  = (UINT8)('0' + Config->values[Key]);
          Seen[Key] = TRUE;
          break;
        }
      }
    }
    while ((Pos < Length) && (Out[Pos] != '\n')) {
      Pos++;
    }
    if (Pos < Length) {
      Pos++;
    }
  }

  for (Key = 0; Key < DT_KEY_COUNT; Key++) {
    if (Seen[Key]) {
      continue;
    }
    I = AsciiStrLen (dt_config_keys[Key]);
    if (Length + ((Length > 0) && (Out[Length - 1] != '\n')) + 4 + I + 3 > DT_CONFIG_MAX_SIZE) {
      FreePool (Out);
      return EFI_BAD_BUFFER_SIZE;
    }
    if ((Length > 0) && (Out[Length - 1] != '\n')) {
      Out[Length++] = '\n';
    }
    CopyMem (Out + Length, "set ", 4);
    Length += 4;
    CopyMem (Out + Length, dt_config_keys[Key], I);
    Length += I;
    Out[Length++] = '=';
    Out[Length++] = (UINT8)('0' + Config->values[Key]);
    Out[Length++] = '\n';
  }

  *Bytes = Out;
  *Size  = Length;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
RollBack (
  IN CONST CHAR16 *Path,
  IN CONST CHAR16 *Backup,
  IN CONST CHAR16 *Pending
  )
{
  EFI_STATUS Status;
  UINT8      *Bytes;
  UINTN      Size;

  Status = ReadBytes (Backup, &Bytes, &Size);
  if (!EFI_ERROR (Status)) {
    Status = Validate (Bytes, Size, NULL);
    if (!EFI_ERROR (Status) && EFI_ERROR (CheckContents (Path, Bytes, Size))) {
      Status = WriteVerified (Path, Bytes, Size);
    }
    FreePool (Bytes);
  }
  if (!EFI_ERROR (Status)) {
    Status = RemoveFile (Pending);
  }
  if (EFI_ERROR (Status)) {
    Print (L"DT config recovery failed (%r). Keep the .pending marker and restore %s from %s.\r\n", Status, Path, Backup);
  }
  return Status;
}

EFI_STATUS
DtRecoverConfig (
  IN CHAR16 *Path
  )
{
  CHAR16            *Backup;
  CHAR16            *Pending;
  SHELL_FILE_HANDLE Marker;
  EFI_STATUS        Status;

  Pending = CatSPrint (NULL, L"%s.pending", Path);
  if (Pending == NULL) {
    return EFI_OUT_OF_RESOURCES;
  }

  Status = ShellOpenFileByName (Pending, &Marker, EFI_FILE_MODE_READ, 0);
  if (Status == EFI_NOT_FOUND) {
    Status = EFI_SUCCESS;
  } else if (!EFI_ERROR (Status)) {
    ShellCloseFile (&Marker);
    Backup = CatSPrint (NULL, L"%s.bak", Path);
    if (Backup == NULL) {
      Status = EFI_OUT_OF_RESOURCES;
    } else {
      Status = RollBack (Path, Backup, Pending);
      FreePool (Backup);
    }
  }
  FreePool (Pending);
  return Status;
}

EFI_STATUS
DtSaveConfig (
  IN CHAR16              *Path,
  IN CONST ACS_DT_CONFIG *Config
  )
{
  STATIC CONST UINT8 Default[] = "set dt_selection_enabled=0\n";
  STATIC CONST UINT8 Marker[]  = "Restore the .bak file before removing this marker.\n";
  CHAR16             *Backup;
  CHAR16             *Pending;
  EFI_STATUS         Status;
  UINT8              *Original;
  UINT8              *New;
  UINTN              OriginalSize;
  UINTN              NewSize;

  Status = DtRecoverConfig (Path);
  if (EFI_ERROR (Status)) {
    return Status;
  }
  Status = ReadBytes (Path, &Original, &OriginalSize);
  if (Status == EFI_NOT_FOUND) {
    OriginalSize = sizeof (Default) - 1;
    Original = AllocateCopyPool (OriginalSize, Default);
    Status = (Original == NULL) ? EFI_OUT_OF_RESOURCES : EFI_SUCCESS;
  }
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Backup  = CatSPrint (NULL, L"%s.bak", Path);
  Pending = CatSPrint (NULL, L"%s.pending", Path);
  New     = NULL;
  Status  = (Backup == NULL || Pending == NULL) ? EFI_OUT_OF_RESOURCES : Validate (Original, OriginalSize, NULL);
  if (!EFI_ERROR (Status)) {
    Status = Render (Original, OriginalSize, Config, &New, &NewSize);
  }
  if (!EFI_ERROR (Status)) {
    Status = Validate (New, NewSize, Config);
  }
  if (!EFI_ERROR (Status)) {
    Status = WriteVerified (Backup, Original, OriginalSize);
  }
  if (!EFI_ERROR (Status)) {
    // A marker of any length means the backup is authoritative. Fresh run
    // entry points stop here rather than treating a missing config as stock.
    Status = WriteVerified (Pending, Marker, sizeof (Marker) - 1);
    if (EFI_ERROR (Status)) {
      // An open/create can leave a marker even if its write or flush failed.
      DtRecoverConfig (Path);
    }
  }
  if (!EFI_ERROR (Status)) {
    Status = WriteVerified (Path, New, NewSize);
    if (!EFI_ERROR (Status)) {
      Status = RemoveFile (Pending);
    }
    if (EFI_ERROR (Status)) {
      RollBack (Path, Backup, Pending);
    }
  }
  if (New != NULL) {
    FreePool (New);
  }
  if (Pending != NULL) {
    FreePool (Pending);
  }
  if (Backup != NULL) {
    FreePool (Backup);
  }
  FreePool (Original);
  return Status;
}
