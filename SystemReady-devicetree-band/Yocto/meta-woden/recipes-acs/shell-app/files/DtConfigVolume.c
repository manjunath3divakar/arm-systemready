/** @file
  Locate the public DT configuration on the partition from which GRUB ran Shell.efi.

  Copyright (c) 2026, Arm Limited or its affiliates. All rights reserved.
  SPDX-License-Identifier: Apache-2.0
**/

#include <Uefi.h>
#include <Library/DevicePathLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/ShellLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiLib.h>
#include <Protocol/LoadedImage.h>

#include "DtConfigEditor.h"

EFI_STATUS
DtBootConfigPath (
  OUT CHAR16  **Path
  )
{
  EFI_STATUS                 Status;
  EFI_LOADED_IMAGE_PROTOCOL  *Image;
  EFI_LOADED_IMAGE_PROTOCOL  *Shell;
  EFI_DEVICE_PATH_PROTOCOL   *DevicePath;
  CHAR16                     *Root;
  CHAR16                     *Marker;

  *Path = NULL;
  Status = gBS->HandleProtocol (gImageHandle, &gEfiLoadedImageProtocolGuid, (VOID **)&Image);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  // PATH search can find this application on a different mapped volume.
  // Its parent is the Shell image that GRUB chainloaded from BOOT_ACS.
  Status = gBS->HandleProtocol (Image->ParentHandle, &gEfiLoadedImageProtocolGuid, (VOID **)&Shell);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  DevicePath = DevicePathFromHandle (Shell->DeviceHandle);
  if (DevicePath == NULL) {
    return EFI_NOT_FOUND;
  }

  Root = gEfiShellProtocol->GetFilePathFromDevicePath (DevicePath);
  if (Root == NULL) {
    return EFI_NOT_FOUND;
  }

  Marker = CatSPrint (NULL, L"%s\\yocto_image.flag", Root);
  if (Marker == NULL) {
    FreePool (Root);
    return EFI_OUT_OF_RESOURCES;
  }

  Status = ShellIsFile (Marker);
  if (!EFI_ERROR (Status)) {
    *Path = CatSPrint (NULL, L"%s\\acs_tests\\config\\acs_run_config_dt.cfg", Root);
    if (*Path == NULL) {
      Status = EFI_OUT_OF_RESOURCES;
    }
  }

  FreePool (Marker);
  FreePool (Root);
  return Status;
}
