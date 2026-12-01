#!/bin/bash
# Orbit setup: ./setup.sh [APPLE_TEAM_ID] [bundle-prefix]
#   No team ID?  Leave it out; pick your (free) Personal Team in Xcode › Signing.
set -euo pipefail
cd "$(dirname "$0")"
TEAM="${1:-}"
PREFIX="${2:-com.mohapatra}"
command -v xcodegen >/dev/null || { echo "Installing XcodeGen…"; brew install xcodegen; }
[ -n "$TEAM" ] && sed -i '' "s/DEVELOPMENT_TEAM: \"[^\"]*\"/DEVELOPMENT_TEAM: \"$TEAM\"/" project.yml
[ "$PREFIX" != "com.mohapatra" ] && sed -i '' "s/com\.mohapatra/$PREFIX/g" project.yml
xcodegen generate
open Orbit.xcodeproj
echo "Opened Orbit.xcodeproj. Pick the Orbit scheme, choose your iPhone or 'My Mac', press Run."
