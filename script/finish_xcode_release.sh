#!/usr/bin/env bash
# Resume an existing Xcode Developer ID upload without uploading the App again.
set -euo pipefail
set +x
umask 077
[[ $# == 1 && -d "$1" ]] || { echo 'Usage: finish_xcode_release.sh path/to/App.xcarchive' >&2; exit 2; }
archive="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/.."
info="$archive/Info.plist"
field() { /usr/bin/plutil -extract "$1" raw "$info"; }
[[ "$(field ApplicationProperties.CFBundleIdentifier)" == local.hansearch.mac ]] || { echo 'Wrong bundle in Xcode archive.' >&2; exit 1; }
[[ "$(field Distributions.0.uploadDestination)" == 'Developer ID' ]] || { echo 'This is not a Developer ID upload.' >&2; exit 1; }
[[ "$(field Distributions.0.teamID)" == "${HAN_TEAM_ID:?Supply the Team ID of the archive}" ]] || { echo 'Archive Team ID mismatch.' >&2; exit 1; }
receipt="$(field Distributions.0.identifier)"
[[ "$receipt" =~ ^[A-Fa-f0-9-]{36}$ ]] || { echo 'Invalid Xcode submission identifier.' >&2; exit 1; }
if field Distributions.1.identifier >/dev/null 2>&1; then
  echo "More than one submission. Export the intended App in Organizer, then supply HAN_NOTARIZED_APP." >&2
  exit 2
fi
mkdir -p work
job="$PWD/work/notarization-$receipt"
mkdir -p "$job"
mkdir "$job/active" || { echo 'This archive is already being processed.' >&2; exit 1; }
trap 'rmdir "$job/active"' EXIT
if [[ -f "$job/finished" ]]; then cat "$job/finished"; exit 0; fi
app="$job/Spotlight Han.app"
submitted="$archive/Submissions/$receipt/Spotlight Han.app"
if [[ ! -d "$app" ]]; then
  [[ -d "$submitted" && ! -L "$submitted" ]] || { echo 'Expected a submitted App inside the archive.' >&2; exit 1; }
  codesign --verify --strict --deep "$submitted"
  ditto "$submitted" "$app"
fi
echo "Xcode archive submission: $receipt"
if ! xcrun stapler validate "$app" >/dev/null 2>&1; then
  # Xcode may still show Processing when Apple's ticket service is ready.
  # Only operate on a private copy of the actual submitted signature.
  if ! xcrun stapler staple "$app" >"$job/staple.log" 2>&1; then
    export_dir="$(mktemp -d "$job/export.XXXXXX")"
    if ! xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$export_dir" >"$job/export.log" 2>&1; then
      rmdir "$export_dir" 2>/dev/null || true
      if grep -qi 'is processing' "$job/export.log"; then
        echo "Processing at $(date +%FT%T%z). No new submission."
        exit 75
      fi
      tail -8 "$job/export.log" >&2
      exit 1
    fi
    app="$export_dir/Spotlight Han.app"
  fi
fi
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"
export HAN_NOTARIZED_APP="$app"
if ./script/package_release.sh --preflight >/dev/null 2>&1; then
  if [[ -e "$job/started-dmg" ]]; then
    echo "Check the previous DMG submission in $job/dmg.log before retrying." >&2
    exit 1
  fi
  touch "$job/started-dmg"
  ./script/package_release.sh --distribution 2>&1 | tee "$job/dmg.log"
  tail -1 "$job/dmg.log" > "$job/finished"
elif [[ ! -e "$job/preview" ]]; then
  ./script/package_release.sh --signed-preview 2>&1 | tee "$job/preview.log"
  tail -1 "$job/preview.log" > "$job/preview"
  echo 'Notarized App and ZIP ready. Configure notarytool for the DMG.' >&2
  exit 69
else
  cat "$job/preview"
  echo 'Configure notarytool for the DMG.' >&2
  exit 69
fi
