#!/bin/bash
set -euo pipefail
root="$PWD"
phase=${1:-all}
case "$phase" in
  all|prepare|compile|package) ;;
  *) echo "Unknown build phase" >&2; exit 2 ;;
esac
if [[ "$phase" == prepare || "$phase" == all ]]; then
python3 prepare.py
cd upstream/ios/OpenNOWiOS
python3 BuildScripts/prepare-native-libraries.py
cd "$root"
fi
if [[ "$phase" == compile || "$phase" == all ]]; then
cd upstream/ios/OpenNOWiOS
xcodebuild build -project OpenNOWiOS.xcodeproj -scheme OpenNOWiOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$root/dd" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" \
  CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" MARKETING_VERSION=1.2.0
cd "$root"
fi
if [[ "$phase" == package || "$phase" == all ]]; then
mkdir -p dist Payload
app=Payload/OpenNOWiOS.app
ditto dd/Build/Products/Release-iphoneos/OpenNOWiOS.app "$app"
for binary in "$app/OpenNOWiOS" "$app/PlugIns/OpenNOWWidget.appex/OpenNOWWidget" "$app/Frameworks/WebRTC.framework/WebRTC"; do
  xcrun lipo -archs "$binary" | grep -w arm64
  xcrun vtool -show-build "$binary"
done
minos=$(plutil -extract MinimumOSVersion raw "$app/Info.plist")
echo "MinimumOSVersion $minos"
[[ "$minos" == 16.4 || "$minos" == 16.4.0 ]]
ditto -c -k --keepParent Payload dist/OpenNOW-Air-unsigned.ipa
unzip -tq dist/OpenNOW-Air-unsigned.ipa
cp AirLink.html dist/
(cd dist && shasum -a 256 AirLink.html OpenNOW-Air-unsigned.ipa > SHA256SUMS.txt)
cat dist/SHA256SUMS.txt
fi
