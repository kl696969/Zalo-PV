#!/bin/bash
set -euo pipefail
app=build/Composer.app
id=com.iosvn.testing.composer
mkdir -p "$app"
device="$(xcrun simctl list -j devices available | python3 -c 'import json,sys; print(next(d["udid"] for k,v in sorted(json.load(sys.stdin)["devices"].items(),reverse=True) if "iOS" in k and int(k.split("iOS-")[-1].split("-")[0])>=26 for d in v if "iPhone" in d["name"]))')"
echo "Testing $device on $(xcrun --sdk iphonesimulator --show-sdk-version)"
xcrun simctl boot "$device"
# Build the fixture in parallel with installation of the media generator.
python3 -m venv build/env
build/env/bin/pip -q install --disable-pip-version-check imageio-ffmpeg==0.6.0 &
install=$!
trap 'xcrun simctl shutdown "$device" || true' EXIT
python3 - <<'PY'
import plistlib
with open('build/Composer.app/Info.plist','wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='com.iosvn.testing.composer',CFBundleName='Composer',CFBundleExecutable='Composer',CFBundlePackageType='APPL',CFBundleVersion='1',CFBundleShortVersionString='1.0',NSAppTransportSecurity={'NSAllowsLocalNetworking':True},MinimumOSVersion='15.1',UILaunchScreen={}),f)
PY
mkdir -p build/Original.app
python3 - <<'PY'
import plistlib
with open('build/Original.app/Info.plist','wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='com.iosvn.testing.original', CFBundleName='Original', CFBundleExecutable='Original', CFBundlePackageType='APPL',CFBundleVersion='1',CFBundleShortVersionString='1.0',MinimumOSVersion='15.1',UILaunchScreen={},NSPhotoLibraryUsageDescription='Test image picker'),f)
PY
xcrun --sdk iphonesimulator clang -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target "$(uname -m)-apple-ios15.1-simulator" -fobjc-arc -Wno-deprecated-declarations -Wno-incomplete-implementation -IZaloTweak/src AlbumTests/OriginalCheck.m -framework CallKit -framework ImageIO -framework PhotosUI -framework CoreGraphics -framework QuartzCore -framework UniformTypeIdentifiers -framework AVKit -framework UIKit -framework Foundation -framework AVFoundation -framework Photos -framework CoreMedia -o build/Original.app/Original
codesign --force --sign - --timestamp=none build/Original.app
xcrun --sdk iphonesimulator clang -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target "$(uname -m)-apple-ios15.1-simulator" -fobjc-arc -Wno-deprecated-declarations -Wno-incomplete-implementation -IZaloTweak/src AlbumTests/ComposerCheck.m AlbumTests/KeepCheck.m ZaloTweak/src/PVKeep.m ZaloTweak/src/PVComposer.m ZaloTweak/src/PVGlass.m ZaloTweak/src/PVInk.m -framework CallKit -framework Network -framework CoreText -framework ImageIO -framework PhotosUI -framework CoreGraphics -framework QuartzCore -framework UniformTypeIdentifiers -framework AVKit -framework UIKit -framework Foundation -framework AVFoundation -framework Photos -framework CoreMedia -o "$app/Composer"
wait "$install"
ff="$(build/env/bin/python -c 'import imageio_ffmpeg;print(imageio_ffmpeg.get_ffmpeg_exe())')"
"$ff" -loglevel error -f lavfi -i testsrc2=size=${WALL_SIZE:-576x1024}:rate=30 -f lavfi -i sine=frequency=440 -t 4 -c:v libx264 -c:a aac -y "$app/test.mp4"
"$ff" -loglevel error -i "$app/test.mp4" -vn -c:a pcm_s16le -y build/test.wav
"$ff" -loglevel error -i "$app/test.mp4" -an -c:v copy -y build/silent.mp4
# Files for the recall check, served on this machine.
mkdir -p build/serve
"$ff" -loglevel error -i "$app/test.mp4" -vn -c:a aac -f adts -y build/serve/voice.aac
cp "$app/test.mp4" build/serve/film.mp4
head -c 40000 /dev/zero | tr '\0' 'x' > build/serve/locked.bin
python3 -m http.server 8765 --bind 127.0.0.1 --directory build/serve >/dev/null 2>&1 &
server=$!
trap 'kill "$server" || true; xcrun simctl shutdown "$device" || true' EXIT
codesign --force --sign - --timestamp=none "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/Original.app
photos="$(xcrun simctl get_app_container "$device" com.iosvn.testing.original data)"
xcrun simctl launch --stderr="$PWD/build/photos.log" "$device" com.iosvn.testing.original
for _ in {1..160}; do
  [[ -s "$photos/Documents/result" ]] && break
  sleep .5
done
cat "$photos/Documents/result" || true
echo
if ! grep -q '^PASS' "$photos/Documents/result"; then tail -40 build/photos.log; exit 1; fi
xcrun simctl terminate "$device" com.iosvn.testing.original || true
xcrun simctl install "$device" "$app"
dir="$(xcrun simctl get_app_container "$device" "$id" data)"
xcrun simctl launch --stderr="$PWD/build/check.log" "$device" "$id"
for _ in {1..120}; do
  if [[ -s "$dir/Documents/result" ]]; then break; fi
  sleep .5
done
cat "$dir/Documents/result" || true
echo
if ! grep -q '^PASS' "$dir/Documents/result"; then tail -40 build/check.log; exit 1; fi
# Compile only the production file converter. No chat backend in the test.
{
 echo '#import <AVFoundation/AVFoundation.h>'
 echo '#import <AudioToolbox/AudioToolbox.h>'
 sed -n '/^static const double kRate/p; /^static double makeVoice(/,/^}/p' ZaloTweak/src/PVVoice.m
 cat <<'EOF'
int main(int argc,char **argv) {
 @autoreleasepool {
  for (int i=1; i<argc; ++i) {
   NSURL *file = [NSURL fileURLWithPath:@(argv[i])];
   NSURL *out = [file URLByAppendingPathExtension:@"aac"];
   double duration = makeVoice(file,out,16000,24000,0,600);
   printf("Voice fixture %d: %.3f seconds\n",i,duration);
   if (i==3 ? duration!=0 : fabs(duration-4)>.15) return 1;
  }
 }
 return 0;
}
EOF
} >build/check.m
clang -fobjc-arc -Wno-deprecated-declarations build/check.m -framework AVFoundation -framework Foundation -framework CoreMedia -framework AudioToolbox -o build/check
build/check "$app/test.mp4" build/test.wav build/silent.mp4
for f in "$app/test.mp4.aac" build/test.wav.aac; do "$ff" -v error -xerror -i "$f" -f null -; done
