#!/bin/bash
# PVRemote on a Mac: real Security, real NSUserDefaults. Needs clang and node.
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/remote; rm -rf "$out"; mkdir -p "$out"
node remote/ky.js kiem-tra
node AlbumTests/remote-files.js "$out"
sed '/#import "PVRemoteKey.h"/d' ZaloTweak/src/PVRemote.m > "$out/PVRemote.m"
sed '/#import "PVRemoteKey.h"/d' AlbumTests/RemoteCheck.m > "$out/RemoteCheck.m"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string com.iosvn.testing.remote' "$out/Info.plist" >/dev/null
clang -fobjc-arc -include Foundation/Foundation.h -include "$out/PVRemoteKey.h" -IZaloTweak/src "-DPV_REMOTE=\"$PWD/remote/noi-dung.json\"" \
  -Wl,-sectcreate,__TEXT,__info_plist,"$out/Info.plist" "$out/PVRemote.m" ZaloTweak/src/PVReset.m "$out/RemoteCheck.m" -framework Foundation -framework Security -o "$out/check"
defaults delete com.iosvn.testing.remote >/dev/null 2>&1 || true
DIR="$out" "$out/check"
clang -fobjc-arc -include Foundation/Foundation.h -IZaloTweak/src ZaloTweak/src/PVComments.m AlbumTests/CommentsCheck.m -framework Foundation -o "$out/comments"
HOME="$PWD/$out" CFFIXED_USER_HOME="$PWD/$out" "$out/comments"
clang -fobjc-arc -include Foundation/Foundation.h -IZaloTweak/src AlbumTests/ReplyCheck.m -framework Foundation -o "$out/reply" && "$out/reply"
clang -fobjc-arc -include Foundation/Foundation.h -IZaloTweak/src AlbumTests/AICheck.m -framework Foundation -o "$out/ai" && "$out/ai"
