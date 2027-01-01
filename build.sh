#!/bin/bash
set -euo pipefail
xcodebuild -version
root="$PWD"
python3 prepare.py
cd upstream/ios/OpenNOWiOS
python3 BuildScripts/prepare-native-libraries.py
xcodebuild build -project OpenNOWiOS.xcodeproj -scheme OpenNOWiOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$root/dd" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" \
  CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" MARKETING_VERSION=1.2.0
cd "$root"
mkdir -p dist Payload
app=Payload/OpenNOWiOS.app
ditto dd/Build/Products/Release-iphoneos/OpenNOWiOS.app "$app"
for binary in "$app/OpenNOWiOS" "$app/Frameworks/WebRTC.framework/WebRTC"; do
  xcrun lipo "$binary" -verify_arch arm64
  xcrun vtool -show-build "$binary"
done
[ "$(plutil -extract MinimumOSVersion raw "$app/Info.plist")" = 16.4 ]
ditto -c -k --keepParent Payload dist/OpenNOW-Air-unsigned.ipa
unzip -tq dist/OpenNOW-Air-unsigned.ipa
cp AirLink.html dist/
(cd dist && shasum -a 256 AirLink.html OpenNOW-Air-unsigned.ipa > SHA256SUMS.txt)
