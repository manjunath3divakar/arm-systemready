#!/usr/bin/env bash

# @file
# Copyright (c) 2021-2025, Arm Limited or its affiliates. All rights reserved.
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

set -e
TOP_DIR="$PWD"
pushd "$TOP_DIR/meta-woden"
kas shell kas/woden.yml --command "bitbake llvm-native && bitbake rust-native && bitbake glibc && bitbake glibc-locale && bitbake qemu-system-native && bitbake cargo-native && bitbake linux-yocto && bitbake woden-image"
cd build/tmp/deploy/images/genericarm64
image=woden-image-genericarm64.rootfs.wic
archive=systemready-dt_acs_live_image.wic.xz
if [ ! -s "$image" ]; then
    echo "Expected a nonempty image at $PWD/$image" >&2
    exit 1
fi

# Publish the archive only after compression completes successfully.
tmp_archive=$(mktemp "$archive.XXXXXX")
trap 'rm -f -- "$tmp_archive"' EXIT
xz -T0 -c -- "$image" > "$tmp_archive"
chmod --reference="$image" "$tmp_archive"
mv -f -- "$tmp_archive" "$archive"
echo "The built image is at $PWD/$archive"
popd
