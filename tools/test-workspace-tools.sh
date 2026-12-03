#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
run="$PWD/.build-lane"
export CLANG_MODULE_CACHE_PATH="$run/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$run/swift"
swift build --package-path StillMarkerCore --scratch-path "$run/core" --disable-sandbox
bin=$(swift build --package-path StillMarkerCore --scratch-path "$run/core" --disable-sandbox --show-bin-path)
if [[ -f "$bin/libStillMarkerCore.a" ]]; then
    objects=("$bin/libStillMarkerCore.a")
else
    objects=("$bin/StillMarkerCore.build/"*.swift.o)
fi
swiftc -target "$(uname -m)-apple-macosx13.0" -Xfrontend -disable-sandbox -parse-as-library -I "$bin" -I "$bin/Modules" \
    "Still Marker/Views/ResultsExportCoordinator.swift" tools/test-workspace-tools.swift \
    "${objects[@]}" -o "$run/test-workspace-tools"
"$run/test-workspace-tools"
