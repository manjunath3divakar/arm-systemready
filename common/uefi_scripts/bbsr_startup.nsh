#!/bin/sh

# @file
# Copyright (c) 2021-2026, Arm Limited or its affiliates. All rights reserved.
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

echo -off

# The SR band keeps its existing configuration path below.
set -v dt_bbsr_image 0
for %x in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 then
    if exist FS%x:\yocto_image.flag then
        set -v dt_fs FS%x:
        set -v dt_bbsr_image 1
        # Honor pending cleanup when the BBSR entry is selected directly.
        if exist %dt_fs%\acs_tests\bbr\clear_secureboot.flag or exist %dt_fs%\acs_tests\bbr\boot_tolinuxprompt.flag then
            %dt_fs%\EFI\BOOT\startup.nsh
            exit /b %lasterror%
        endif
        if not exist FS%x:\acs_tests\app\dt_run_config.nsh then
            echo "DT run configuration loader is missing."
            exit /b 1
        endif
        FS%x:\acs_tests\app\dt_run_config.nsh FS%x: bbsr
        if not %lasterror% == 0 then
            exit /b 1
        endif
        if "%dt_bbsr_sct%" == "0" and "%dt_bbsr_fwts%" == "0" and "%dt_bbsr_tpm%" == "0" then
            echo "No BBSR tests selected."
            if exist %dt_fs%\acs_tests\app\dt_bbsr_config_seen.flag then
                rm %dt_fs%\acs_tests\app\dt_bbsr_config_seen.flag
            endif
            if exist %dt_fs%\acs_tests\bbr\bbsr_inprogress.flag then
                echo "Finishing Secure Boot cleanup for the interrupted BBSR run."
                echo "" > %dt_fs%\acs_tests\bbr\clear_secureboot.flag
                if not exist %dt_fs%\acs_tests\bbr\clear_secureboot.flag then
                    echo "Could not schedule BBSR Secure Boot cleanup."
                    exit /b 1
                endif
                rm %dt_fs%\acs_tests\bbr\bbsr_inprogress.flag
                reset
                exit /b 1
            endif
            exit /b 0
        endif
        if not exist %dt_fs%\acs_tests\bbr\bbsr_inprogress.flag then
            echo "" > %dt_fs%\acs_tests\bbr\bbsr_inprogress.flag
            if not exist %dt_fs%\acs_tests\bbr\bbsr_inprogress.flag then
                echo "Could not record that BBSR is in progress."
                exit /b 1
            endif
        endif
        goto ProfileReady
    endif
endfor
:ProfileReady

#UpdateVars.efi is present only in the SystemReady-devicetree-band ACS image
#The below block for UpdateVars shall be executed only for SystemReady-devicetree-band
for %q in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 then
    if exist FS%q:\acs_tests\app\UpdateVars.efi then
        FS%q:
        cp -q FS%q:\acs_tests\bbsr-keys\*.auth FS%q:\acs_tests\app\
        cd FS%q:\acs_tests\app
        echo "Printing SecureBoot state"
        setvar SecureBoot
        echo " "
        setvar SecureBoot > secure.state
        echo "00" >v secure_boot_on
        parse secure.state 01 1 -s 0  >v secure_boot_on
        if %secure_boot_on% == 01 then
            echo "System is already in secureboot mode"
            goto StartTest
        endif
        #The state is normal. Attempt to provision secureboot keys
        echo "The System is in normal mode"
        echo "Provisioning the SecureBoot keys..."
        echo " "
        UpdateVars db TestDB1.auth
        UpdateVars dbx TestDBX1.auth
        UpdateVars KEK TestKEK1.auth
        UpdateVars PK TestPK1.auth
        echo "Printing SecureBoot state"
        setvar SecureBoot
        echo " "
        setvar SecureBoot > new_secure.state
        echo "00" >v new_secure_boot_on
        parse new_secure.state 01 1 -s 0  >v new_secure_boot_on
        if %new_secure_boot_on% == 01 then
            echo "Automatic provision of secureboot keys is success."
            echo "The System is now in SecureBoot mode"
            echo " "
            goto StartTest
        else
            echo "Automatic provision of secureboot keys is failed."
            echo "Provision the secureboot keys manually and choose this option again in the grub menu"
            echo " "
            echo "The system will reset in 20 seconds"
            if "%dt_bbsr_image%" == "1" then
                rm %dt_fs%\acs_tests\bbr\bbsr_inprogress.flag
                rm %dt_fs%\acs_tests\app\dt_bbsr_config_seen.flag
            endif
            #Stall for 20 seconds
            stall 2000000
            reset
        endif
    endif
endfor

:StartTest
if "%dt_bbsr_image%" == "1" then
    if "%dt_bbsr_sct%" == "0" then
        goto BootBbsrLinux
    endif
    goto DoneParser
endif
# Run the config parser
for %b in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 then
    if exist FS%b:\acs_tests\parser\Parser.efi then
        if exist FS%b:\acs_tests\config\acs_run_config.ini then
            FS%b:
            echo "Config File content"
            echo " "
            echo " "
            type acs_tests\config\acs_run_config.ini
            echo " "
            echo " "
            echo "Press any key to modify the Config file"
            echo "If no key is pressed then default configurations"
            FS%b:\acs_tests\bbr\SCT\Stallforkey.efi 10
            if %lasterror% == 0 then
                acs_tests\parser\parser.nsh
                acs_tests\parser\Parser.efi -automation
                goto DoneParser
            else
                acs_tests\parser\Parser.efi -automation
                goto DoneParser
            endif
        else
            echo "Config file not found at acs_tests/config/acs_run_config.ini"
        endif
    endif
endfor
:DoneParser
for %i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 then
    if exist FS%i:\acs_tests\bbr\bbsr_SctStartup.nsh then
        if not exist FS%i:\yocto_image.flag then
            # Record the BBSR run for the SR band.
            echo "" > FS%i:\acs_tests\bbr\bbsr_inprogress.flag
        endif
        echo "Running SCT test"
        if exist FS%i:\yocto_image.flag then
            FS%i:\acs_tests\bbr\bbsr_SctStartup.nsh
        else
            if "%config_enabled_for_automation_run%" == "" then
                echo "config_enabled_for_automation_run variable does not exist"
                FS%i:\acs_tests\bbr\bbsr_SctStartup.nsh false
            else
                if "%config_enabled_for_automation_run%" == "true" then
                    FS%i:\acs_tests\bbr\bbsr_SctStartup.nsh true
                else
                    FS%i:\acs_tests\bbr\bbsr_SctStartup.nsh false
                endif
            endif
        endif
        # DT Linux keeps the marker until it completes Secure Boot cleanup.
        if not exist FS%i:\yocto_image.flag then
            rm FS%i:\acs_tests\bbr\bbsr_inprogress.flag
        endif
    endif
endfor

:BootBbsrLinux
# Boot Linux with SecureBoot enabled
echo "Booting Linux (SecureBoot)"
for %l in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 then
    # Buildroot based build (SystemReady band)
    if exist FS%l:\Image and exist FS%l:\ramdisk-buildroot.img then
        FS%l:
        cd FS%l:\
        Image initrd=\ramdisk-buildroot.img rootwait verbose debug psci_checker=disable console=tty0 console=ttyS0  console=ttyAMA0 secureboot
    endif
    # Yocto based build (SystemReady-DT band)
    if exist FS%l:\Image and exist FS%l:\yocto_image.flag then
        FS%l:
        cd FS%l:\
        # Below command is placeholder that is populated with working parameters during SystemReady DT ACS build
        if "%dt_selection_enabled%" == "1" then
            Image LABEL=BOOT initcall_blacklist=psci_checker secureboot
        else
            Image LABEL=BOOT secureboot
        endif
    endif
endfor
echo "Image not found"

