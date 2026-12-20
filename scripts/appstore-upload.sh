#!/bin/bash
# Archive Lukusali for iOS and macOS and upload both builds to App Store Connect.
#
# Usage:
#   TEAM_ID=ABCDE12345 ASC_KEY_ID=XXXXXXXXXX ASC_ISSUER_ID=<uuid> scripts/appstore-upload.sh [iOS|macOS]
#
# TEAM_ID       Apple Developer team ID (developer.apple.com → Membership).
# ASC_KEY_ID    App Store Connect API key ID (Users and Access → Integrations).
# ASC_ISSUER_ID Issuer ID shown on the same page.
# The key file must be at ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8.
# Raise CURRENT_PROJECT_VERSION in project.yml before each new upload.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TEAM_ID:?Set TEAM_ID to your Apple Developer team ID}"
: "${ASC_KEY_ID:?Set ASC_KEY_ID to your App Store Connect API key ID}"
: "${ASC_ISSUER_ID:?Set ASC_ISSUER_ID to your App Store Connect issuer ID}"
OUT="${OUT:-build/appstore}"
PLATFORMS="${1:-iOS macOS}"
EXPORT_OPTIONS="$(mktemp -t lukusali-export).plist"
sed 's#<string>upload</string>#<string>export</string>#' Support/ExportOptions-AppStore.plist > "$EXPORT_OPTIONS"
mkdir -p "$OUT"
xcodegen -q
for P in $PLATFORMS; do
  echo "== $P: archive"
  xcodebuild -project Lukusali.xcodeproj -scheme "Lukusali-$P" -configuration Release \
    -destination "generic/platform=$P" -archivePath "$OUT/Lukusali-$P.xcarchive" \
    DEVELOPMENT_TEAM="$TEAM_ID" -allowProvisioningUpdates archive | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)"
  echo "== $P: export"
  rm -rf "$OUT/export-$P"
  xcodebuild -exportArchive -archivePath "$OUT/Lukusali-$P.xcarchive" \
    -exportOptionsPlist "$EXPORT_OPTIONS" -exportPath "$OUT/export-$P" -allowProvisioningUpdates \
    | grep -E "error:|EXPORT (SUCCEEDED|FAILED)"
  if [ "$P" = iOS ]; then PKG="$OUT/export-$P/Lukusali.ipa"; TYPE=ios; else PKG="$OUT/export-$P/Lukusali.pkg"; TYPE=macos; fi
  echo "== $P: upload"
  xcrun altool --upload-package "$PKG" --type "$TYPE" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
done
echo "Done. The builds appear in App Store Connect → TestFlight after processing (usually 10–30 minutes)."
