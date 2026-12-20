#!/bin/bash
# Archive Lukusali for iOS and macOS and upload both builds to App Store Connect.
# Usage: TEAM_ID=ABCDE12345 scripts/appstore-upload.sh [iOS|macOS]
# Needs the Apple ID of a paid developer account added in Xcode → Settings → Accounts.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TEAM_ID:?Set TEAM_ID to your Apple Developer team ID (developer.apple.com → Membership)}"
OUT="${OUT:-build/appstore}"
PLATFORMS="${1:-iOS macOS}"
mkdir -p "$OUT"
xcodegen -q
for P in $PLATFORMS; do
  echo "== $P: archive"
  xcodebuild -project Lukusali.xcodeproj -scheme "Lukusali-$P" -configuration Release \
    -destination "generic/platform=$P" -archivePath "$OUT/Lukusali-$P.xcarchive" \
    DEVELOPMENT_TEAM="$TEAM_ID" -allowProvisioningUpdates archive | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)"
  echo "== $P: upload"
  xcodebuild -exportArchive -archivePath "$OUT/Lukusali-$P.xcarchive" \
    -exportOptionsPlist Support/ExportOptions-AppStore.plist -exportPath "$OUT/export-$P" -allowProvisioningUpdates
done
echo "Done. The builds appear in App Store Connect → TestFlight after processing (usually 10–30 minutes)."
