# Sprint 2d-2 review fixtures

Item 1044, captured 2026-12-03 from production SwiftUI/AppKit view sources with synthetic frames. No windows or app launch. Both appearances were inspected. Upload includes the first-run legend; the separate legend capture makes the key labels easy to review. The narrow header exercises all export controls with 12 picks.

| View | Light | Dark |
|---|---|---|
| Grid | [Light](grid-light.png) | [Dark](grid-dark.png) |
| Header at 800 pt | [Light](header-narrow-light.png) | [Dark](header-narrow-dark.png) |
| Keys | [Light](legend-light.png) | [Dark](legend-dark.png) |
| Upload | [Light](upload-light.png) | [Dark](upload-dark.png) |

Reproduce captures with `bash tools/render-screens.sh`. Output goes to `.build-lane/shots`; no production defaults are written (the renderer uses volatile defaults).

Targeted verification:

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build-lane/clang" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build-lane/swift" swift test --package-path StillMarkerCore --scratch-path "$PWD/.build-lane/core" --disable-sandbox --filter 'WindowPreferencesTests|GridTests|AppViewModelTests'
bash tools/test-workspace-tools.sh
```

31 XCTest cases and four coordinator checks passed. Persistence tests use unique UserDefaults suites. Copy tests use a memory sink and a synthetic 2048×1024 source; they verify both representations, exact timestamp, error reporting and cancellation. App-wide source typecheck also passed.

Native save-panel interaction, real pasteboard integration and live display rearrangement remain human QA; this lane deliberately did not launch or install the app. The contact-sheet core's export behavior is reused unchanged. No full suite was run under the lane rules.
