# Deadpan — Sprint 2.5 review

Item 1046, fixture captures 2026-12-03. Production views rendered headlessly; no windows, installed app or real sessions accessed. About is the About section in Settings; the native About menu also names Deadpan and includes the tagline and Chris Marker / La Jetée note.

| View | Light | Dark |
|---|---|---|
| Upload | [Light](upload-light.png) | [Dark](upload-dark.png) |
| About / Settings | [Light](about-light.png) | [Dark](about-dark.png) |
| Grid | [Light](grid-light.png) | [Dark](grid-dark.png) |
| Preview | [Light](preview-light.png) | [Dark](preview-dark.png) |
| Theater | [Light](theater-light.png) | [Dark](theater-dark.png) |
| Processing | [Light](processing-light.png) | [Dark](processing-dark.png) |
| Narrow header | [Light](header-narrow-light.png) | [Dark](header-narrow-dark.png) |
| Keys | [Light](legend-light.png) | [Dark](legend-dark.png) |
| Notice | [Light](notice-light.png) | [Dark](notice-dark.png) |

Reproduce: `bash tools/render-screens.sh` (writes `.build-lane/shots`).

Targeted tests (29 passed):

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build-lane/clang" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build-lane/swift" swift test --package-path StillMarkerCore --scratch-path "$PWD/.build-lane/core" --disable-sandbox --filter 'LegacyMigrationTests|SessionStoreTests|AppViewModelTests'
```

App-wide source typecheck passed, with existing macOS 13 NSImage Sendable and capture warnings. Unsigned Xcode build could not resolve packages because the sandbox denies writes to home-level Clang/SwiftPM caches; product assembly is not verified. Real sandbox bookmark transfer is intentionally untested here; tests inject stale and denied resolution and verify same-file re-picking preserves saved picks and nudges.

Migration copies the old support tree before publishing session.json, preserves the old container, and marks the attempt (including a blocked/missing source) so it does not repeat. Existing destination sessions skip migration. Preferences import only keys absent from the new defaults. The internal provenance namespace remains unchanged for exported metadata compatibility.
