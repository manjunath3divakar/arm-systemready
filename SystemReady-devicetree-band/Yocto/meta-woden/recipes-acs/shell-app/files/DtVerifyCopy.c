/** @file
  Verify an archived file or directory before removing the original on
  firmware without file rename support.

  Copyright (c) 2026, Arm Limited or its affiliates.
  SPDX-License-Identifier: Apache-2.0
**/
#include <Uefi.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/ShellLib.h>
#include <Library/UefiLib.h>

#define CHUNK_SIZE  32768

// Read the next real child. A FAT directory entry, including its long
// filename, fits in one chunk. Propagate read/size errors to the caller.
STATIC
EFI_STATUS
NextChild (
  IN SHELL_FILE_HANDLE  Directory,
  OUT EFI_FILE_INFO     *Entry,
  OUT BOOLEAN           *End
  )
{
  EFI_STATUS  Status;
  UINTN       Size;

  do {
    Size = CHUNK_SIZE;
    Status = ShellReadFile (Directory, &Size, Entry);
    if (EFI_ERROR (Status)) {
      return Status;
    }

    *End = (Size == 0);
    if (*End) {
      break;
    }

    if ((Size < SIZE_OF_EFI_FILE_INFO + sizeof (CHAR16)) ||
        (StrnLenS (Entry->FileName, (Size - SIZE_OF_EFI_FILE_INFO) / sizeof (CHAR16)) ==
         (Size - SIZE_OF_EFI_FILE_INFO) / sizeof (CHAR16))) {
      return EFI_VOLUME_CORRUPTED;
    }
  } while ((StrCmp (Entry->FileName, L".") == 0) || (StrCmp (Entry->FileName, L"..") == 0));

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
VerifyPath (
  IN CONST CHAR16  *Source,
  IN CONST CHAR16  *Copy,
  IN UINT8         *Buffer,
  IN UINTN         Depth
  )
{
  SHELL_FILE_HANDLE  Original;
  SHELL_FILE_HANDLE  Archived;
  EFI_FILE_INFO      *A;
  EFI_FILE_INFO      *B;
  EFI_FILE_INFO      *Entry;
  EFI_STATUS         Status;
  UINT64             Remaining;
  UINTN              Bytes;
  UINTN              ARead;
  UINTN              BRead;
  UINTN              Children;
  UINTN              Copies;
  BOOLEAN            End;
  CHAR16             *Child;
  CHAR16             *Peer;

  if ((Depth > 128) || ShellGetExecutionBreakFlag ()) {
    return EFI_ABORTED;
  }

  Status = ShellOpenFileByName (Source, &Original, EFI_FILE_MODE_READ, 0);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Status = ShellOpenFileByName (Copy, &Archived, EFI_FILE_MODE_READ, 0);
  if (EFI_ERROR (Status)) {
    ShellCloseFile (&Original);
    return Status;
  }

  A = ShellGetFileInfo (Original);
  B = ShellGetFileInfo (Archived);
  if ((A == NULL) || (B == NULL)) {
    Status = EFI_DEVICE_ERROR;
  } else if (((A->Attribute ^ B->Attribute) & EFI_FILE_DIRECTORY) != 0) {
    Status = EFI_COMPROMISED_DATA;
  } else if ((A->Attribute & EFI_FILE_DIRECTORY) == 0) {
    if (A->FileSize != B->FileSize) {
      Status = EFI_COMPROMISED_DATA;
    }

    Remaining = A->FileSize;
    while (!EFI_ERROR (Status) && (Remaining != 0)) {
      Bytes = (UINTN)MIN (Remaining, CHUNK_SIZE);
      ARead = BRead = Bytes;
      Status = ShellReadFile (Original, &ARead, Buffer);
      if (!EFI_ERROR (Status)) {
        Status = ShellReadFile (Archived, &BRead, Buffer + CHUNK_SIZE);
      }

      if (!EFI_ERROR (Status) && ((ARead != Bytes) || (BRead != Bytes) ||
          (CompareMem (Buffer, Buffer + CHUNK_SIZE, Bytes) != 0))) {
        Status = EFI_COMPROMISED_DATA;
      }

      Remaining -= Bytes;
    }
  } else {
    Entry = (EFI_FILE_INFO *)Buffer;
    Children = Copies = 0;
    while (!EFI_ERROR (Status)) {
      Status = NextChild (Original, Entry, &End);
      if (EFI_ERROR (Status) || End) {
        break;
      }

      // The recursion reuses Buffer. Save the two paths first.
      Child = CatSPrint (NULL, L"%s\\%s", Source, Entry->FileName);
      Peer  = CatSPrint (NULL, L"%s\\%s", Copy, Entry->FileName);
      Status = ((Child == NULL) || (Peer == NULL)) ? EFI_OUT_OF_RESOURCES :
               VerifyPath (Child, Peer, Buffer, Depth + 1);
      if (Child != NULL) {
        FreePool (Child);
      }

      if (Peer != NULL) {
        FreePool (Peer);
      }

      Children++;
    }

    while (!EFI_ERROR (Status)) {
      Status = NextChild (Archived, Entry, &End);
      if (EFI_ERROR (Status) || End) {
        break;
      }

      Copies++;
    }

    if (!EFI_ERROR (Status) && (Children != Copies)) {
      Status = EFI_COMPROMISED_DATA;
    }
  }

  if (A != NULL) {
    FreePool (A);
  }

  if (B != NULL) {
    FreePool (B);
  }

  ShellCloseFile (&Archived);
  ShellCloseFile (&Original);
  return Status;
}

EFI_STATUS
DtVerifyCopy (
  IN CHAR16  *Source,
  IN CHAR16  *ArchiveDirectory
  )
{
  CONST CHAR16  *Name;
  CONST CHAR16  *Cursor;
  CHAR16        *Copy;
  UINT8         *Buffer;
  EFI_STATUS    Status;

  Name = Source;
  for (Cursor = Source; *Cursor != L'\0'; Cursor++) {
    if (*Cursor == L'\\') {
      Name = Cursor + 1;
    }
  }

  Copy = CatSPrint (NULL, L"%s\\%s", ArchiveDirectory, Name);
  if (Copy == NULL) {
    return EFI_OUT_OF_RESOURCES;
  }

  Buffer = AllocatePool (2 * CHUNK_SIZE);
  if (Buffer == NULL) {
    FreePool (Copy);
    return EFI_OUT_OF_RESOURCES;
  }

  Status = VerifyPath (Source, Copy, Buffer, 0);
  if (EFI_ERROR (Status)) {
    Print (L"Archive verification failed for %s (%r). Keeping the source.\r\n", Source, Status);
  }

  FreePool (Buffer);
  FreePool (Copy);
  return Status;
}
