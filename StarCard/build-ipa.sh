#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/dist"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Payload/StarCard.app"
mkdir -p "$app"

# Compile the app sources separately from the Playgrounds package manifest.
sources=()
for src in StarCard.swiftpm/*.swift; do
  if [[ "$src" != */Package.swift ]]; then sources+=("$src"); fi
done
xcodebuild -version
sdkVersion=$(xcrun --sdk iphoneos --show-sdk-version)
echo "iPhoneOS SDK $sdkVersion"
if (( ${sdkVersion%%.*} < 26 )); then echo 'Use Xcode 26 or newer for Liquid Glass.' >&2; exit 1; fi
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos swiftc -sdk "$sdk" -target arm64-apple-ios17.0 \
  -swift-version 5 -O -whole-module-optimization -parse-as-library \
  -module-name AppModule \
  "${sources[@]}" -o "$app/StarCard"

# Direct swiftc builds do not process the Playgrounds placeholder icon.
xcrun --sdk iphoneos actool "$PWD/Assets.xcassets" \
  --platform iphoneos --minimum-deployment-target 17.0 \
  --target-device iphone --target-device ipad --app-icon AppIcon \
  --output-partial-info-plist "$work/icons.plist" --compile "$app"
test -s "$app/Assets.car"
xcrun assetutil --info "$app/Assets.car" > "$work/asset-info.json"
grep -F 'AppIcon.png' "$work/asset-info.json"
grep -F 'AppIcon-dark.png' "$work/asset-info.json"

python3 - "$app/Info.plist" "$work/icons.plist" <<'PY'
import plistlib, sys
from pathlib import Path
src = Path('StarCard.swiftpm')
info = plistlib.loads((src / 'Privacy.plist').read_bytes())
orient = ['UIInterfaceOrientation' + x for x in ('Portrait','LandscapeLeft','LandscapeRight')]
info.update({
    'CFBundleExecutable':'StarCard', 'CFBundleName':'StarCard',
    'CFBundleDisplayName':'StarCard', 'CFBundleSignature':'????',
    'DTPlatformName':'iphoneos', 'UIRequiredDeviceCapabilities':['arm64'],
    'CFBundleIdentifier':'app.starcard.localpicker',
    'CFBundleShortVersionString':'3.4.0', 'CFBundleVersion':'18',
    'CFBundleInfoDictionaryVersion':'6.0', 'CFBundlePackageType':'APPL',
    'CFBundleDevelopmentRegion':'zh_CN', 'CFBundleSupportedPlatforms':['iPhoneOS'],
    'MinimumOSVersion':'17.0', 'LSRequiresIPhoneOS':True, 'UIDeviceFamily':[1,2],
    'UISupportedInterfaceOrientations':orient,
    'UISupportedInterfaceOrientations~ipad':orient+['UIInterfaceOrientationPortraitUpsideDown'],
    'UILaunchScreen':{}, 'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':True}
})
target = Path(sys.argv[1])
info.update(plistlib.loads(Path(sys.argv[2]).read_bytes()))
for key in ('CFBundleIcons', 'CFBundleIcons~ipad'):
    icon = info[key]['CFBundlePrimaryIcon']
    if icon.get('CFBundleIconName') != 'AppIcon' or not icon.get('CFBundleIconFiles'):
        raise SystemExit(f'Missing primary icon in {key}')
    for name in icon['CFBundleIconFiles']:
        if not any(target.parent.glob(name + '*.png')):
            raise SystemExit(f'Missing icon file for {name}')
target.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_XML))
PY
printf 'APPL????' > "$app/PkgInfo"
plutil -lint "$app/Info.plist"
test -x "$app/StarCard"
xcrun lipo "$app/StarCard" -verify_arch arm64
xcrun vtool -show-build "$app/StarCard" | grep -E 'platform +IOS$'
if codesign -d "$app/StarCard" 2>/dev/null; then
  codesign --remove-signature "$app/StarCard"
fi
xcrun otool -l "$app/StarCard" > "$work/commands"
if grep -q LC_CODE_SIGNATURE "$work/commands"; then exit 1; fi
test ! -e "$app/_CodeSignature"
test ! -e "$app/embedded.mobileprovision"
ipa=StarCard.ipa
# Keep the manifest first, with plain paths and no extra ZIP attributes.
(
  cd "$work"
  zip -X -0 -q "$ipa" Payload/StarCard.app/Info.plist
  zip -X -0 -q -r "$ipa" Payload -x Payload/StarCard.app/Info.plist
  unzip -t "$ipa"

  # Only sign a disposable copy extracted from the finished IPA.
  unzip -q "$ipa" -d check
  copy="check/Payload/StarCard.app"
  test -x "$copy/StarCard"
  cmp "$app/StarCard" "$copy/StarCard"
  codesign --force --sign - --timestamp=none "$copy"
  codesign --verify --strict --verbose=2 "$copy"
)
mv "$work/$ipa" "$out/$ipa"
shasum -a 256 "$out/$ipa"
