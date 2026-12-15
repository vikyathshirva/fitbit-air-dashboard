#!/bin/sh
# Archive Pulse (with the watch app and widget extension) and upload it to
# App Store Connect. Requires an Apple Developer Program team signed in to
# Xcode. Usage: ios/release.sh <TEAM_ID> [build-number]
set -eu
cd "$(dirname "$0")"
TEAM="${1:?Apple Developer team id}"
BUILD="${2:-$(date +%Y%m%d%H%M)}"
ARCHIVE="build/Pulse.xcarchive"
command -v xcodegen >/dev/null && xcodegen generate --quiet
xcodebuild -project Pulse.xcodeproj -scheme Pulse -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic \
  CURRENT_PROJECT_VERSION="$BUILD" archive
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist ExportOptions.plist \
  -exportPath build/export -allowProvisioningUpdates
echo "Uploaded build $BUILD. Finish the submission in App Store Connect."
