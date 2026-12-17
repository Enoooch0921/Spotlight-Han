#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
swift build --target HanSearchCore -j 2
BUILD_DIR="$(swift build --show-bin-path)"
if [[ -f "$BUILD_DIR/HanSearchCore.o" ]]; then
  core_flags=(-I "$BUILD_DIR" "$BUILD_DIR/HanSearchCore.o")
else
  core_flags=(-I "$BUILD_DIR/Modules" "$BUILD_DIR"/HanSearchCore.build/*.o)
fi
swiftc -parse-as-library "${core_flags[@]}" \
  Sources/HanSearch/Services/{AppLocalization,AutomationAccess}.swift \
  script/check_automation_access.swift -o "$BUILD_DIR/HanAutomationAccessChecks"
"$BUILD_DIR/HanAutomationAccessChecks"
