#!/usr/bin/env bash
# Pass a second checkout or a snapshot of Package.swift, Tests and Sources to measure a baseline.
set -euo pipefail
script_dir="$(cd "$(dirname "$0")" && pwd)"
mode=()
case "${1:-}" in
    --app-pipeline|--scanned-paths) mode=("$1"); shift ;;
esac
root="${1:-$script_dir/..}"
swift build --package-path "$root" -c release --target HanSearchCore >&2
bin="$(swift build --package-path "$root" -c release --show-bin-path)"
if [[ -f "$bin/HanSearchCore.o" ]]; then
    flags=(-I "$bin" "$bin/HanSearchCore.o")
else
    flags=(-I "$bin/Modules" "$bin"/HanSearchCore.build/*.o)
fi
if grep -q "struct ApplicationQuery" "$root/Sources/HanSearchCore/ApplicationCatalog.swift"; then
    flags+=(-D PREPARED_APPS)
elif [[ "${mode[0]:-}" == --app-pipeline ]]; then
    echo "This checkout does not support an injected application catalog." >&2
    exit 1
fi
swiftc -O -parse-as-library "${flags[@]}" "$script_dir/benchmark_search.swift" -o "$bin/SearchBenchmark"
echo "# $(sw_vers -productVersion) $(sysctl -n machdep.cpu.brand_string) $(sysctl -n hw.memsize) bytes $(swift --version | head -1) Release"
"$bin/SearchBenchmark" "${mode[@]+"${mode[@]}"}"
