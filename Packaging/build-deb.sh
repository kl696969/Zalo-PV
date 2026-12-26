#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# build-deb.sh <ZaloPV.dylib> <version> <out>: packages for a jailbroken iPhone with Zalo from the App Store.
# Only ZaloPV.dylib goes in. ZaloPVCompat.dylib mends what re-signing breaks, and here nothing was re-signed.
set -euo pipefail
dylib=$1 version=$2 out=$3 here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
for one in "rootless iphoneos-arm64 var/jb/" "rootfull iphoneos-arm " "roothide iphoneos-arm64e "; do
  IFS=' ' read -r kind arch root <<<"$one"
  w=$(mktemp -d); at="$w/${root}Library/MobileSubstrate/DynamicLibraries"
  mkdir -p "$w/DEBIAN" "$at"
  install -m 755 "$dylib" "$at/ZaloPV.dylib"
  install -m 644 "$here/../ZaloTweak/ZaloPV.plist" "$at/ZaloPV.plist"
  sed -e "s/^Version:.*/Version: $version/" -e "s/^Architecture:.*/Architecture: $arch/" "$here/../ZaloTweak/control" > "$w/DEBIAN/control"
  chmod 755 "$w" "$w/DEBIAN"
  dpkg-deb --root-owner-group -Zxz -b "$w" "$out/Zalo-$version-$kind.deb" >/dev/null
  rm -rf "$w"
done
