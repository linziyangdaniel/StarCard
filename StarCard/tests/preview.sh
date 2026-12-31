#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
app="$work/Preview.app"
mkdir -p "$app" previews
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -target "$(uname -m)-apple-ios17.0-simulator" \
  -swift-version 5 -parse-as-library -module-name Preview -D SHARE_PREVIEW \
  StarCard.swiftpm/{CopyOptions,ShareBatch,SharePresenter,FilePlan,Frame,Pairing,Library,Metadata,CardWriter}.swift tests/CopyPreview.swift -o "$app/Preview"
python3 - "$app/Info.plist" <<'PY'
import sys,plistlib
with open(sys.argv[1], 'wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='app.starcard.preview', CFBundleName='Preview',
        CFBundleExecutable='Preview', CFBundlePackageType='APPL', CFBundleVersion='1',
        CFBundleShortVersionString='1.0', UIDeviceFamily=[1,2], MinimumOSVersion='17.0',
        UILaunchScreen={}, UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':True}), f)
PY
cp DNG-Test/PAIR_01.{JPG,DNG} "$app/"
codesign --force --sign - "$app"
xcrun simctl list devices available -j > "$work/devices.json"
for device in iPhone iPad; do
  id=$(python3 - "$work/devices.json" "$device" <<'PY'
import json,sys
devices=json.load(open(sys.argv[1]))['devices']
choices=[d for os in sorted(devices,reverse=True) if 'iOS-26-' in os for d in devices[os] if d['name'].startswith(sys.argv[2])]
best=next((d for d in choices if d['name']=='iPhone 17' or d['name'].startswith('iPad Air 11')),choices[0])
print(best['name'],file=sys.stderr)
print(best['udid'])
PY
)
  xcrun simctl bootstatus "$id" -b
  xcrun simctl install "$id" "$app"
  style=light
  if [[ $device == iPad ]]; then style=dark; fi
  xcrun simctl ui "$id" appearance "$style"
  xcrun simctl launch "$id" app.starcard.preview -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
  sleep 7
  xcrun simctl io "$id" screenshot "previews/$device.png"
  sleep 9
  xcrun simctl io "$id" screenshot "previews/$device-share.png"
  xcrun simctl shutdown "$id"
done
