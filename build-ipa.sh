#!/bin/bash
# Builds an unsigned Orbit.ipa for sideloading (Sideloadly, AltStore, SideStore, TrollStore…).
# The sideloading tool signs it with your Apple ID.
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
rm -rf build && mkdir -p build
xcodebuild -project Orbit.xcodeproj -scheme Orbit -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/Orbit.xcarchive archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" | tail -5
mkdir -p build/Payload
cp -R build/Orbit.xcarchive/Products/Applications/Orbit.app build/Payload/
(cd build && zip -qry Orbit.ipa Payload)
echo "Built build/Orbit.ipa. Drag it into Sideloadly (or AltStore) to install on your iPhone."
