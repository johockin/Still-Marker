#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
run="$PWD/.build-lane"
export CLANG_MODULE_CACHE_PATH="$run/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$run/swift"
export TEST_RUNNER_STILLMARKER_SHOTS="${TEST_RUNNER_STILLMARKER_SHOTS:-$run/shots}"
swift build --package-path StillMarkerCore --scratch-path "$run/core" --disable-sandbox
bin=$(swift build --package-path StillMarkerCore --scratch-path "$run/core" --disable-sandbox --show-bin-path)
sources=("Still Marker/ContentView.swift" "Still Marker/Theme.swift" "Still Marker/Views/"*.swift)
if [[ -f "$bin/libStillMarkerCore.a" ]]; then
    objects=("$bin/libStillMarkerCore.a")
else
    objects=("$bin/StillMarkerCore.build/"*.swift.o)
fi
swiftc -target "$(uname -m)-apple-macosx13.0" -Xfrontend -disable-sandbox -parse-as-library -I "$bin" -I "$bin/Modules" "${sources[@]}" tools/render-screens.swift "${objects[@]}" -o "$run/render-screens"
"$run/render-screens"
