#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
swift build
BUILD_DIR="$(swift build --show-bin-path)"
mkdir -p work
if [[ -f "$BUILD_DIR/HanSearchCore.o" ]]; then
  core_flags=(-I "$BUILD_DIR" "$BUILD_DIR/HanSearchCore.o")
else
  core_flags=(-I "$BUILD_DIR/Modules" "$BUILD_DIR"/HanSearchCore.build/*.o)
fi
# Compile the exact same store/service sources once for every isolated executable.
# Keep per-test processes so defaults and authorization fakes never leak into the next test.
CHECKS="$(mktemp -d "$ROOT_DIR/work/store-checks.XXXXXX")"
trap 'rm -rf "$CHECKS"' EXIT
swiftc -parse-as-library -whole-module-optimization -Onone -enable-testing -emit-module -emit-object \
  -module-name HanStoreChecks -emit-module-path "$CHECKS/HanStoreChecks.swiftmodule" \
  -I "$BUILD_DIR" -I "$BUILD_DIR/Modules" Sources/HanSearch/Services/*.swift Sources/HanSearch/Stores/*.swift \
  -o "$CHECKS/HanStoreChecks.o"
run_store_check() {
  local name="$1" executable="$2"
  { echo '@testable import HanStoreChecks'; cat "script/check_$name.swift"; } > "$CHECKS/$name.swift"
  swiftc -parse-as-library "${core_flags[@]}" -I "$CHECKS" "$CHECKS/HanStoreChecks.o" \
    "$CHECKS/$name.swift" -o "$BUILD_DIR/$executable"
  "$BUILD_DIR/$executable"
}
run_store_check task_composer HanTaskComposerChecks
run_store_check source_refresh HanSourceRefreshChecks
run_store_check app_library HanAppLibraryChecks
run_store_check app_updates HanAppUpdateChecks
run_store_check search_habits HanSearchHabitChecks
run_store_check document_search HanDocumentSearchChecks
run_store_check persistent_index HanPersistentIndexChecks
run_store_check launcher_reopen HanLauncherReopenChecks
swiftc -parse-as-library Sources/HanSearch/Services/OnboardingProgress.swift script/check_onboarding.swift -o "$BUILD_DIR/HanOnboardingChecks"
"$BUILD_DIR/HanOnboardingChecks"
run_store_check taiwan_search HanTaiwanSearchChecks

run_store_check ocr_store HanOCRStoreChecks

run_store_check ocr_work_protection HanOCRWorkProtectionChecks

run_store_check quick_preview HanQuickPreviewChecks

run_store_check automation_access HanAutomationAccessChecks

swiftc -parse-as-library Sources/HanSearch/Services/LauncherFocusReturn.swift \
  script/check_launcher_focus.swift -o "$BUILD_DIR/HanLauncherFocusChecks"
"$BUILD_DIR/HanLauncherFocusChecks"

run_store_check file_workflows HanFileWorkflowChecks

swiftc -parse-as-library Sources/HanSearch/Views/LauncherSearchField.swift \
  script/check_launcher_search_field.swift -o "$BUILD_DIR/HanLauncherFieldChecks"
"$BUILD_DIR/HanLauncherFieldChecks"

swiftc -parse-as-library "${core_flags[@]}" Sources/HanSearch/Services/{AppIconCache,SearchResultDrag}.swift \
  Sources/HanSearch/Views/ResultDragRegion.swift Sources/HanSearch/App/LauncherPanel.swift \
  script/check_result_drag.swift -o "$BUILD_DIR/HanResultDragChecks"
"$BUILD_DIR/HanResultDragChecks"

run_store_check catalog_changes HanCatalogChangeChecks
