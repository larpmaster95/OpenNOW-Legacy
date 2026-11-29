#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/build-native-protocol-libs.py
xcodegen generate
xcodebuild -project OpenNOWLegacy.xcodeproj -scheme OpenNOWLegacy -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build IPHONEOS_DEPLOYMENT_TARGET=12.0 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
app=build/Build/Products/Release-iphoneos/OpenNOWLegacy.app
# Fail rather than silently ship an app with a raised deployment target.
minimum=$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$app/Info.plist")
[[ "$minimum" == 12.0 ]] || { echo "Unexpected minimum OS: $minimum"; exit 1; }
test -f "$app/Frameworks/WebRTC.framework/WebRTC"
xcrun vtool -show-build "$app/OpenNOWLegacy"
mkdir -p dist/Payload
rm -rf dist/Payload/OpenNOWLegacy.app
cp -R "$app" dist/Payload/
(cd dist; rm -f OpenNOWLegacy-unsigned.ipa; zip -qry OpenNOWLegacy-unsigned.ipa Payload)
