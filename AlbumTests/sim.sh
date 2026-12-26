#!/bin/bash
set -euo pipefail
device="$(xcrun simctl list -j devices available | python3 -c 'import json,sys; print(next(d["udid"] for k,v in sorted(json.load(sys.stdin)["devices"].items(),reverse=True) if "iOS" in k for d in v if "iPhone" in d["name"]))')"
xcrun simctl boot "$device"
trap 'xcrun simctl shutdown "$device" || true' EXIT
app=build/AlbumCheck.app
mkdir -p "$app"
cp build/converted.mp4 "$app/"
id=com.iosvn.testing.album
python3 - <<'PY'
import plistlib, math, struct, wave
with wave.open('build/AlbumCheck.app/audio.wav','wb') as f:
    f.setparams((1,2,16000,0,'NONE','not compressed'))
    f.writeframes(b''.join(struct.pack('<h',int(2000 * math.sin(i*.12) * (0.3+0.2*math.sin(i/5000)+0.2*math.sin(i/3300)))) for i in range(32*16000)))
with open('build/AlbumCheck.app/Info.plist','wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='com.iosvn.testing.album', CFBundleName='AlbumCheck',CFBundleExecutable='AlbumCheck',
        CFBundlePackageType='APPL', CFBundleVersion='1',CFBundleShortVersionString='1.0',MinimumOSVersion='15.1',UILaunchScreen={},
        CADisableMinimumFrameDurationOnPhone=True, NSPhotoLibraryUsageDescription='Verify the synthetic test movie.',NSPhotoLibraryAddUsageDescription='Save the synthetic test movie.'),f)
PY
xcrun --sdk iphonesimulator clang -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target "$(uname -m)-apple-ios15.1-simulator" -fobjc-arc -Wno-deprecated-declarations -IZaloTweak/src AlbumTests/Simulator.m ZaloTweak/src/PVSurfaces.m ZaloTweak/src/PVComposer.m ZaloTweak/src/PVGlass.m ZaloTweak/src/PVShare.m ZaloTweak/src/PVListen.m ZaloTweak/src/PVAlbum.m ZaloTweak/src/PVClip.m ZaloTweak/src/PVPreview.m ZaloTweak/src/PVMedia.m ZaloTweak/src/PVOriginal.m -framework CallKit -framework ImageIO -framework PhotosUI -framework CoreGraphics -framework QuartzCore -framework UniformTypeIdentifiers -framework AVKit -framework UIKit -framework Foundation -framework AVFoundation -framework Photos -framework CoreMedia -o "$app/AlbumCheck"
codesign --force --sign - --timestamp=none "$app"
xcrun simctl bootstatus "$device" -b
bash AlbumTests/demo.sh "$device"
xcrun simctl install "$device" "$app"
dir="$(xcrun simctl get_app_container "$device" "$id" data)"
style_status="$dir/Documents/style-status"
xcrun simctl launch --stderr="$PWD/build/style-err" "$device" "$id" -styleTest
for _ in {1..170}; do
  for mode in dark light profile; do
    marker="$dir/Documents/capture-$mode"
    if [[ -f "$marker" && ! -f "$marker-done" ]]; then
      xcrun simctl io "$device" screenshot "build/screen-$mode.png" || true
      touch "$marker-done"
    fi
  done
  if [[ -s "$style_status" ]]; then break; fi
  sleep .5
done
cat "$style_status" || true
echo
if ! grep -q '^PASS' "$style_status"; then tail -30 build/style-err; exit 1; fi
cp "$dir/Documents/style.png" "build/style.png"
cp "$dir/Documents/inbox-dark.png" "$dir/Documents/inbox-light.png" build/
xcrun simctl terminate "$device" "$id"
share_status="$dir/Documents/share-status"
await_share() {
  for _ in {1..50}; do
    if [[ -s "$share_status" ]]; then
      if grep -q "^$1" "$share_status"; then cat "$share_status"; echo; return 0; fi
      if grep -q '^FAIL' "$share_status"; then break; fi
    fi
    sleep 1
  done
  cat "$share_status" || true
  tail -35 build/share-err || true
  return 1
}
xcrun simctl launch --stderr="$PWD/build/share-err" "$device" "$id" -shareTest
await_share READY
xcrun simctl launch "$device" com.apple.Preferences
await_share AWAY
xcrun simctl launch "$device" "$id"
await_share PASS
tail -25 build/share-err || true
xcrun simctl terminate "$device" "$id"
# The ephemeral test device contains only the generated test movie.
count_movies() {
  python3 - "$HOME/Library/Developer/CoreSimulator/Devices/$device/data/Media/DCIM" <<'PY'
import sys,pathlib
print(sum(1 for f in pathlib.Path(sys.argv[1]).rglob('*') if f.is_file() and f.suffix.lower() in {'.mp4','.mov','.m4v'} and f.stat().st_size>0))
PY
}
for state in grant revoke; do
  before=$(count_movies)
  xcrun simctl privacy "$device" "$state" photos-add "$id"
  if [ "$state" = grant ]; then flag=-allowed; else flag=-denied; fi
  xcrun simctl launch --stdout="$PWD/build/stdout" --stderr="$PWD/build/stderr" "$device" "$id" "$flag"
  dir="$(xcrun simctl get_app_container "$device" "$id" data)"
  marker="$dir/Documents/album-status"
  for i in {1..85}; do test ! -s "$marker" || break; sleep 1; done
  if [[ -f "$dir/Documents/listen.png" ]]; then cp "$dir/Documents/listen.png" "build/listen.png"; fi
  tail -15 build/stderr || true
  cat "$dir/Documents/step" || true; echo
  if [[ ! -s "$marker" ]]; then
    tail -40 build/stderr || true
    python3 - <<'PY'
from pathlib import Path
import json
for report in sorted((Path.home()/'Library/Logs/DiagnosticReports').glob('AlbumCheck*.ips'))[-2:]:
    obj=json.loads(report.read_text().split('\n',1)[1])
    print(obj.get('exception'),obj.get('termination'))
    for thread in obj.get('threads',[]):
        if thread.get('triggered'):
            print([frame.get('symbol') for frame in thread.get('frames',[])[:12]])
PY
    xcrun simctl spawn "$device" log show --style compact --last 120s --predicate 'process == "AlbumCheck"' | tail -18 || true
  fi
  if ! grep -q '^PASS' "$marker"; then tail -25 build/stderr || true; fi
  cat "$marker"; echo
  grep -q '^PASS' "$marker"
  sleep 2
  after=$(count_movies)
  echo "DCIM before=$before after=$after mode=$state"
  if [ "$state" = grant ]; then
    test "$after" -eq "$((before+3))"
  else
    test "$after" -eq "$before"
  fi
  mv "$marker" "build/$state.txt"
  xcrun simctl terminate "$device" "$id" || true
done
