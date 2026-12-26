#!/bin/bash
# rebase.sh <new decrypted Zalo.ipa> <last Zalỏ.ipa> <ZaloPV.dylib> <ZaloPVCompat.dylib> <out.ipa>
# Puts Zalỏ on a newer Zalo: the icons, the name and the keys of Info.plist come from the last
# Zalỏ, everything else from the new Zalo. Entitlements stay as Zalo has them.
set -euo pipefail
T="${TOOLS:-/usr/local/lib/python3.13/dist-packages/cyan/tools/Linux/x86_64}"; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir "$W/new" "$W/old"; unzip -qo "$1" -d "$W/new"; unzip -qo "$2" -d "$W/old"
N="$W/new/Payload/Zalo.app"; O="$W/old/Payload/Zalo.app"
cp "$3" "$N/Frameworks/ZaloPV.dylib"; cp "$4" "$N/Frameworks/ZaloPVCompat.dylib"
for f in "$O"/PV_*.png "$O"/cyan* "$O"/pv_*; do cp "$f" "$N/"; done
python3 - "$N/Info.plist" "$O/Info.plist" <<'P'
import plistlib,sys
a=plistlib.load(open(sys.argv[1],'rb'));b=plistlib.load(open(sys.argv[2],'rb'))
for k in('BGTaskSchedulerPermittedIdentifiers','CADisableMinimumFrameDurationOnPhone','CFBundleDisplayName','CFBundleName','CFBundleIcons','CFBundleIcons~ipad','NSPhotoLibraryAddUsageDescription','UIDesignRequiresCompatibility'): a[k]=b[k]
a.pop('UIRequiredDeviceCapabilities',None); plistlib.dump(a,open(sys.argv[1],'wb'),fmt=plistlib.FMT_BINARY)
P
sign(){ # <binary> <dylib path>...
  local b="$1"; shift; "$T/ldid" -e "$b" > "$W/e" 2>/dev/null || true
  for l in "$@"; do "$T/insert_dylib" --weak --inplace --all-yes "$l" "$b" >/dev/null; done
  if [ -s "$W/e" ]; then "$T/ldid" -S"$W/e" "$b"; else "$T/ldid" -S "$b"; fi; }
sign "$N/Zalo" @rpath/ZaloPV.dylib @rpath/ZaloPVCompat.dylib
for x in "$N"/PlugIns/*.appex; do sign "$x/$(basename "$x" .appex)" @executable_path/../../Frameworks/ZaloPVCompat.dylib; done
for f in "$N"/Frameworks/*.framework; do sign "$f/$(basename "$f" .framework)"; done
rm -f "$5"; (cd "$W/new" && zip -qry -X "$W/out.ipa" Payload); cp "$W/out.ipa" "$5"; echo "built $5"
