#!/usr/bin/env bash
# --local is for CI. Signed previews are explicit and never used as a
# fallback when the notarization or distribution checks fail.
set -euo pipefail
set +x
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
mode="${1:---local}"
case "$mode" in
  --local|--signed-preview|--distribution|--preflight) ;;
  *) echo 'Usage: package_release.sh [--local|--signed-preview|--preflight|--distribution]' >&2; exit 2 ;;
esac
python3 script/verify_clock_shortcut.py
plutil -lint Config/SpotlightHan.entitlements
team="${HAN_TEAM_ID:-}"
profile="${HAN_NOTARY_PROFILE:-Spotlight-Han}"
approved_app="${HAN_NOTARIZED_APP:-}"
if [[ -n "$approved_app" ]]; then
  # A resumed Xcode submission preflights its signing identity and notary
  # profile with the approved App already selected.
  [[ "$mode" != --local ]] || { echo 'Choose a Developer ID packaging mode for an already notarized App.' >&2; exit 2; }
  [[ -d "$approved_app" && ! -L "$approved_app" ]] || { echo 'Expected an exported App bundle.' >&2; exit 2; }
fi
if [[ "$mode" != --local ]]; then
  [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo "Supply HAN_TEAM_ID for the paid Apple team." >&2; exit 2; }
  matches="$(security find-identity -v -p codesigning | awk -v team="$team" '/"Developer ID Application: / && index($0,"(" team ")\"") {print $2}')"
  identity="$(printf '%s\n' "$matches" | head -1)"
  if [[ -n "${HAN_SIGN_SHA1:-}" ]]; then
    identity="$HAN_SIGN_SHA1"
    grep -Fqx "$identity" <<<"$matches" || { echo "Requested signing identity is unavailable." >&2; exit 1; }
  elif [[ "$matches" != "$identity" ]]; then
    echo "Multiple Developer ID Application identities. Select one with HAN_SIGN_SHA1." >&2; exit 1
  fi
  [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo 'Missing Developer ID Application identity with private key.' >&2; exit 1; }
  if [[ "$mode" != --signed-preview ]]; then
    xcrun notarytool history --keychain-profile "$profile" --output-format json >/dev/null
    echo 'Developer ID Application and notarytool profile available.'
    [[ "$mode" != --preflight ]] || exit 0
  fi
  export HAN_DISTRIBUTION=1 CODE_SIGN_IDENTITY="$identity"
  kind=distribution
  if [[ "$mode" == --signed-preview ]]; then kind=signed-unnotarized; fi
  if [[ "$mode" == --signed-preview && -n "$approved_app" ]]; then kind=app-notarized-dmg-pending; fi
else
  export HAN_DISTRIBUTION=0 CODE_SIGN_IDENTITY=-
  kind=local
fi
mkdir -p work outputs/releases
stage="$(mktemp -d "$ROOT_DIR/work/release-staging.XXXXXX")"
app="$stage/Spotlight Han.app"
export HANSEARCH_BUILD_CONFIGURATION=release HANSEARCH_APP_BUNDLE="$app"
unset HANSEARCH_CLOCK_SHORTCUT
if [[ -n "$approved_app" ]]; then
  # Xcode's export has its own CodeDirectory hash. A rebuild or a re-sign
  # here would discard the exact signature covered by the Apple ticket.
  ditto "$approved_app" "$app"
  codesign --verify --deep --strict --verbose=2 "$app"
  codesign -d --extract-certificates="$stage/leaf-" "$app" 2>/dev/null
  leaf="$(shasum -a 1 "$stage/leaf-0" | awk '{print toupper($1)}')"
  [[ "$leaf" == "$identity" ]] || { echo 'Unexpected Developer ID certificate.' >&2; exit 1; }
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=4 "$app"
  syspolicy_check distribution "$app"
else
  ./script/build_and_run.sh --build-only
fi
plist="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == local.hansearch.mac ]] || { echo 'Unexpected App identifier.' >&2; exit 1; }
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid marketing version.' >&2; exit 1; }
[[ "$(plutil -extract CFBundleVersion raw "$plist")" =~ ^[0-9]+$ ]] || { echo 'Invalid build number.' >&2; exit 1; }
[[ "$(plutil -extract CFBundleExecutable raw "$plist")" == HanSearch ]] || { echo 'Unexpected executable name.' >&2; exit 1; }
arch="$(lipo -archs "$app/Contents/MacOS/HanSearch")"
case "$arch" in
  arm64|x86_64) ;;
  'x86_64 arm64'|'arm64 x86_64') arch=universal ;;
  *) exit 1 ;;
esac
base="Spotlight-Han-$version-macOS-$arch"
out="$ROOT_DIR/outputs/releases/v$version-$arch-$kind"
if [[ -e "$out" ]]; then out="$out-b$(plutil -extract CFBundleVersion raw "$plist")"; fi
if [[ -e "$out" ]]; then out="$out-$(date +%Y%m%d-%H%M%S)"; fi
mkdir "$stage/delivery" "$stage/dmg"
delivery="$stage/delivery"
zip="$delivery/$base.zip"
dmg="$delivery/$base.dmg"
sign_info="$(codesign -dvvv "$app" 2>&1)"
grep -Eq '^CodeDirectory .*flags=0x[[:xdigit:]]+\(([^,]+,)*runtime(,|\))' <<<"$sign_info"
codesign -d --entitlements - --xml "$app" 2>/dev/null | python3 -c '
import plistlib, sys
entitlements = plistlib.loads(sys.stdin.buffer.read())
if entitlements != {
    "com.apple.security.automation.apple-events": True,
    "com.apple.security.personal-information.calendars": True,
}:
    raise SystemExit("Unexpected Release entitlements")
if not plistlib.load(open(sys.argv[1], "rb")).get("NSCalendarsFullAccessUsageDescription", "").strip():
    raise SystemExit("Missing Calendar full access usage description")
' "$plist"
if [[ "$mode" != --local ]]; then
  grep -q '^Authority=Developer ID Application:' <<<"$sign_info"
  grep -q "^TeamIdentifier=$team$" <<<"$sign_info"
  grep -q '^Timestamp=' <<<"$sign_info"
fi
submit() {
  local artifact="$1" report="$stage/$2-notary.json" submission="$stage/$2-submission.json" id
  # Record the receipt before waiting. A broken connection or a long queue
  # must not force a new upload just to retrieve the submission identifier.
  xcrun notarytool submit "$artifact" --keychain-profile "$profile" --no-wait --output-format json > "$submission"
  id="$(plutil -extract id raw "$submission")"
  [[ "$id" =~ ^[A-Fa-f0-9-]{36}$ ]] || { echo 'Missing or invalid notary submission ID.' >&2; exit 1; }
  echo "Submitted $2: $id (receipt: $submission)"
  xcrun notarytool wait "$id" --keychain-profile "$profile" --output-format json > "$report"
  [[ "$(plutil -extract id raw "$report")" == "$id" ]] || { echo 'Notarization receipt ID mismatch.' >&2; exit 1; }
  [[ "$(plutil -extract status raw "$report")" == Accepted ]] || { echo "Not accepted. Inspect $report" >&2; exit 1; }
  echo "Accepted $2" >> "$stage/verification.txt"
  plutil -extract id raw "$report" >> "$stage/verification.txt"
}
archive() { ditto -c -k --keepParent --sequesterRsrc "$app" "$1"; }
if [[ -n "$approved_app" ]]; then
  echo 'App notarized by Apple. Ticket and Gatekeeper verified on the supplied export.' > "$stage/verification.txt"
  grep -E '^CDHash=' <<<"$sign_info" >> "$stage/verification.txt"
elif [[ "$mode" == --distribution ]]; then
  archive "$stage/submit.zip"
  submit "$stage/submit.zip" app
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=4 "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
archive "$zip"
ditto "$app" "$delivery/Spotlight Han.app"
ditto "$app" "$stage/dmg/Spotlight Han.app"
ln -s /Applications "$stage/dmg/Applications"
cp docs/install.zh-Hant.md "$delivery/INSTALL.zh-Hant.md"
cp docs/install.zh-Hant.md "$stage/dmg/INSTALL.zh-Hant.md"
hdiutil create -quiet -volname "Spotlight Han" -srcfolder "$stage/dmg" -format UDZO "$dmg"
if [[ "$mode" != --local ]]; then
  codesign --timestamp --sign "$identity" "$dmg"
  codesign --verify --strict "$dmg"
  dmg_info="$(codesign -dvvv "$dmg" 2>&1)"
  grep -q "^TeamIdentifier=$team$" <<<"$dmg_info"
  grep -q '^Timestamp=' <<<"$dmg_info"
fi
if [[ "$mode" == --distribution ]]; then
  submit "$dmg" dmg
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  codesign --verify --strict "$dmg"
  spctl --assess --type open --context context:primary-signature -vv "$dmg"
fi
hdiutil verify -quiet "$dmg"
ditto -x -k "$zip" "$stage/extracted"
mkdir "$stage/mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/mount" "$dmg" >/dev/null
trap 'hdiutil detach -quiet "$stage/mount"' EXIT
for source in "$stage/mount" "$stage/extracted" "$delivery"; do
  check="$source/Spotlight Han.app"
  codesign --verify --deep --strict "$check"
  cmp "$app/Contents/MacOS/HanSearch" "$check/Contents/MacOS/HanSearch"
  cmp Assets/Shortcuts/Spotlight-Han-System-Clock.shortcut "$check/Contents/Resources/Spotlight-Han-System-Clock.shortcut"
  if [[ "$mode" == --distribution || -n "$approved_app" ]]; then
    xcrun stapler validate "$check"
    spctl --assess --type execute --verbose=4 "$check"
  fi
done
hdiutil detach -quiet "$stage/mount"
trap - EXIT
if [[ "$mode" == --distribution || -n "$approved_app" ]]; then
  # Simulate an incoming quarantine on a disposable extracted copy only.
  incoming="$stage/extracted/Spotlight Han.app"
  xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");HanReleaseCheck;$(uuidgen)" "$incoming"
  syspolicy_check distribution "$incoming"
  spctl --assess --type execute --verbose=4 "$incoming"
  if [[ "$mode" == --signed-preview ]]; then
    echo 'DMG signed but not notarized. Use the stapled App or its ZIP for acceptance.' >> "$stage/verification.txt"
  fi
elif [[ "$mode" == --signed-preview ]]; then
  echo 'Developer ID signed preview only. Not notarized. Not for distribution.' > "$stage/verification.txt"
else
  echo "Local ad hoc build only. Developer ID and notarization not performed." > "$stage/verification.txt"
fi
printf '%s\n' "$sign_info" | grep -E '^(Identifier=|TeamIdentifier=|CodeDirectory|Timestamp=|Signature=|Authority=Developer ID Application)' >> "$stage/verification.txt"
cp "$stage/verification.txt" "$delivery/verification.txt"
(cd "$delivery" && shasum -a 256 "$base.zip" "$base.dmg" "Spotlight Han.app/Contents/MacOS/HanSearch" INSTALL.zh-Hant.md > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
mv "$delivery" "$out"
# Preserve submission receipts for diagnosis. Only discard copies made
# inside this run's private staging directory after all checks and delivery.
rm -r "$stage/Spotlight Han.app" "$stage/extracted/Spotlight Han.app" "$stage/dmg/Spotlight Han.app"
if [[ -f "$stage/submit.zip" ]]; then rm "$stage/submit.zip"; fi
echo "Validated $kind artifacts in $out"
