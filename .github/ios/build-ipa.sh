#!/bin/bash
# Builds an unsigned IPA of Tachidoku with the extension runtime inside: the Java VM's static
# libraries linked into the app (the xcconfig says which), and Runtime/ copied into the app
# bundle (java-home.aar, unpacked on first launch, and the extension host's JARs in app/).
#
#   .github/ios/build-ipa.sh <output dir>
#
# Needs RUNTIME_XCCONFIG (links the static libraries) and RUNTIME_DIR (what goes in Runtime/).
set -euo pipefail

PROJECT="${PROJECT:-Tachidoku.xcodeproj}"
SCHEME="${SCHEME:-Tachidoku}"
CONFIGURATION="${CONFIGURATION:-Release}"
OUTPUT_DIR="${1:-build/ipa}"
RUNTIME_XCCONFIG="${RUNTIME_XCCONFIG:?the xcconfig that links the runtime}"
RUNTIME_DIR="${RUNTIME_DIR:?the Runtime folder: java-home.aar and app/*.jar}"
APP_NAME="Tachidoku"
IPA_PATH="$OUTPUT_DIR/${APP_NAME}-unsigned.ipa"
ARCHIVE_PATH="$OUTPUT_DIR/${SCHEME}.xcarchive"
STAGING_DIR="$OUTPUT_DIR/staging"

if [[ ! -f "$PROJECT/project.pbxproj" ]]; then
  echo "Run this script from the app's repository root." >&2
  exit 1
fi

rm -rf "$ARCHIVE_PATH" "$STAGING_DIR" "$IPA_PATH"
mkdir -p "$OUTPUT_DIR" "$STAGING_DIR/Payload"

xcodebuild archive \
  -xcconfig "$RUNTIME_XCCONFIG" \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -skipPackagePluginValidation \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY= \
  EXPANDED_CODE_SIGN_IDENTITY= \
  DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= \
  COMPILER_INDEX_STORE_ENABLE=NO \
  | tee "$OUTPUT_DIR/archive.log"

APP_PATH="$ARCHIVE_PATH/Products/Applications/${APP_NAME}.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Archive did not contain $APP_PATH" >&2
  exit 1
fi

cp -R "$APP_PATH" "$STAGING_DIR/Payload/${APP_NAME}.app"
PACKAGED_APP="$STAGING_DIR/Payload/${APP_NAME}.app"

# Tachidoku.app/Runtime: java-home.aar (unpacked on first launch) and the host's JARs in app/.
# The VM finds its natives with dlsym, so they must stay exported.
mkdir -p "$PACKAGED_APP/Runtime"
cp -R "$RUNTIME_DIR/." "$PACKAGED_APP/Runtime/"
# Read nm's whole output first: `nm | grep -q` fails under pipefail when grep stops early.
exported=$(nm -gU "$PACKAGED_APP/$APP_NAME")
if ! grep -q ' _JNI_CreateJavaVM$' <<<"$exported"; then
  echo "The app binary doesn't export JNI_CreateJavaVM; the runtime isn't linked." >&2
  exit 1
fi
printf 'Bundled the extension runtime: %s in %s files\n' \
  "$(du -sh "$PACKAGED_APP/Runtime" | cut -f1)" \
  "$(find "$PACKAGED_APP/Runtime" -type f | wc -l | tr -d ' ')"

# An unsigned IPA carries no signature, for TrollStore or the user's own signing.
find "$PACKAGED_APP" -name embedded.mobileprovision -delete
find "$PACKAGED_APP" -name _CodeSignature -type d -prune -exec rm -rf {} +
while IFS= read -r -d '' item; do
  codesign --remove-signature "$item" >/dev/null 2>&1 || true
done < <(find "$PACKAGED_APP" \
  \( -type d \( -name '*.app' -o -name '*.appex' -o -name '*.framework' \) \
     -o -type f -name '*.dylib' \) -print0)

(
  cd "$STAGING_DIR"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent Payload "../${APP_NAME}-unsigned.ipa"
)

# Read the archive's listing whole: `unzip | grep -q` fails under pipefail when grep stops early.
contents=$(/usr/bin/unzip -Z1 "$IPA_PATH")
if ! grep -q "^Payload/${APP_NAME}.app/Info.plist$" <<<"$contents"; then
  echo "IPA validation failed: Payload/${APP_NAME}.app/Info.plist is missing." >&2
  exit 1
fi

printf 'Created %s\n' "$IPA_PATH"
du -sh "$IPA_PATH"
