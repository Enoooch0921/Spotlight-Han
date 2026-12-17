#!/usr/bin/env bash
# Compile instrumentation in a private package. The distribution never includes this code.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
probe="$(mktemp -d "$PWD/work/MotionProbe.XXXXXX")"
echo "$probe"
cp -R Package.swift Sources Tests Assets Config LICENSE "$probe/"
mkdir "$probe/script"
cp script/build_and_run.sh "$probe/script/"
python3 - "$probe" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[1])
p=root/'Sources/HanSearch/App/HanSearchApp.swift'
s=p.read_text()
s=s.replace('let store = SearchStore()', 'let store = SearchStore(loadSources: false, catalogCacheURL: Probe.root.appendingPathComponent("cache"), documentIndexURL: Probe.root.appendingPathComponent("index/data.sqlite"))')
s=s[:s.index("        hotkey.action =")] + s[s.index("        keyMonitor = NSEvent"):]
s=s[:s.index("        let launchEvent =")]+'''        Task { @MainActor in await self.runMotionProbe() }
    }
'''+s[s.index('    func applicationWillTerminate'):]
# Override only the pointer coordinate used for choosing a screen. Keep the
# live NSScreen objects, event monitoring, window server and key focus.
s=s.replace('NSMouseInRect(NSEvent.mouseLocation,', 'NSMouseInRect(Probe.pointer ?? NSEvent.mouseLocation,')
s=s.replace('panel.screen?.frame.contains(NSEvent.mouseLocation)', 'panel.screen?.frame.contains(Probe.pointer ?? NSEvent.mouseLocation)')
s=s.replace('store.refreshIfNeeded()', 'store.appLibrary.refresh()')
s=s.replace('store.checkClockSetupOnReturn(); store.loginItem.refresh()', '')
if 'loadSources: false' not in s or 'store.appUpdater.start()' in s or 'store.refreshIfNeeded()' in s:
    raise SystemExit("Probe isolation failed. Check launcher initialization.")
p.write_text(s+"\n"+Path("script/check_launcher_motion.swift").read_text())
p=root/'Sources/HanSearch/Stores/SearchStore.swift'
p.write_text(p.read_text().replace('let appLibrary = AppLibraryStore()', 'let appLibrary = AppLibraryStore(loader: { Probe.apps }, opener: { Probe.openFixture($0) })'))
p=root/'script/build_and_run.sh'
p.write_text(p.read_text().replace('local.hansearch.mac', 'local.hansearch.probe.'+root.name.split('.')[-1]))
PY
if command -v ffmpeg >/dev/null; then
  ffmpeg -loglevel error -f lavfi -i color=size=320x180:rate=24 -t 4 -an -c:v libx264 "$probe/Fixture.mp4"
fi
export HAN_PROBE="$probe" HANSEARCH_APP_BUNDLE="$probe/Launcher Probe.app" HANSEARCH_BUILD_CONFIGURATION=release
export HAN_DISTRIBUTION=0 CODE_SIGN_IDENTITY=-
"$probe/script/build_and_run.sh" --build-only > "$probe/build.log" 2>&1 || { grep "error:" "$probe/build.log" | cut -c1-220; exit 1; }
[[ "$(plutil -extract CFBundleIdentifier raw "$HANSEARCH_APP_BUNDLE/Contents/Info.plist")" == "local.hansearch.probe.${probe##*.}" ]] || { echo 'Probe Bundle ID mismatch.' >&2; exit 1; }
if [[ "${HAN_AX_PROBE:-0}" == 1 ]]; then
  swiftc -parse-as-library script/check_launcher_accessibility.swift -o "$probe/ax-check"
  "$probe/ax-check" "$HANSEARCH_APP_BUNDLE" 2>"$probe/stderr" | tee "$probe/measurements.txt"
  exit 0
fi
if [[ "${HAN_FOCUS_PROBE:-0}" == 1 ]]; then
  swiftc -parse-as-library script/check_launcher_focus_live.swift -o "$probe/focus-check"
  "$probe/focus-check" "$HANSEARCH_APP_BUNDLE" 2>"$probe/stderr" | tee "$probe/measurements.txt"
  exit 0
fi
"$HANSEARCH_APP_BUNDLE/Contents/MacOS/HanSearch" 2>"$probe/stderr" | tee "$probe/measurements.txt"
