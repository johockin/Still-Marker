# Sprint 2a: native results grid

The grid is one NSViewRepresentable (`NativeGridBridge` in ResultsView), backed by
`NativeResultsGrid` in StillMarkerCore. Its NSScrollView contains an NSCollectionView
with reusable native drawing cells. The header, preview/refinement, export coordinator,
session persistence, error notices and file-drop handling retain their Sprint 1 code.

## Verification map

| Requirement | Implementation / evidence |
| --- | --- |
| Pixel-level extraction follow | CVDisplayLink → one coalesced main-thread callback → clip-view offset. Frame-rate independent easing is tested; no SwiftUI state changes on display ticks. |
| Immediate manual override | Wheel input interrupts before `super`; native live-scroll notifications and scroller tracking also interrupt. Momentum/no-phase mice use a cancellable end debounce. Only a human scroll ending within 2px of bottom re-arms. Layout/append cannot. State-machine and native callback tests cover this. |
| Hover 1.8× | CALayer above the entire collection; fixed cell-centred position, 140ms CABasicAnimation scale, no hit-testing, no row clipping. Disabled during extraction/manual scroll. Test covers gating, scale, stable position, animation and interruption. |
| Pick border / badge / timecode | GridCardView draws aspect-fit image, gold border/check badge and hover timecode. Loupe uses the same renderer, including pick state. |
| Click / keyboard | Collection mouseDown opens preview; arrows move native focus; Space/P toggles focused/hovered pick; Return opens preview. Existing preview keyboard/refinement logic is unchanged. Keyboard callbacks tested. |
| Escape return | SwiftUI recreates the grid after preview and requests the source index, including frame zero during extraction. Native reveal centres/clamps using shared geometry and disengages follow. Index 777 reveal tested. |
| Zoom / auto size | Existing header retains 100–320 bounds and ±40 controls. Stored zero retains frame-count sizing (220/180/140/120). GridGeometry caps cell width at 360; sizing/boundaries/columns/index rectangles tested. |
| Progressive loading | New extraction frames append with insertItems; NSCollectionView realizes only visible cells. Test appends 8 → 1,000 frames and checks bounded visible-cell count. |
| Header and drop | Existing VStack header sits above bridge; outer file-URL onDrop and overlay unchanged in ResultsView. |
| No per-frame SwiftUI diffing | Native display link, scroll events, tracking areas, reusable cells and CALayer overlay own all animation. There is no ForEach, LazyVGrid, hosting cell, GeometryReader preference or scroll binding. Data publications cross the bridge, but scrolling never publishes SwiftUI state. |

## Headless checks

Run from the worktree (outputs stay inside the ignored `.build-lane` directory):

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build-lane/clang" \
TEST_RUNNER_STILLMARKER_SHOTS="$PWD/.build-lane/shots" \
swift test --package-path StillMarkerCore \
  --scratch-path "$PWD/.build-lane/swift" --disable-sandbox --filter GridTests
```

Eight tests pass. `testHeadless300FrameRenderAtTwoZooms` uses the production view,
`bitmapImageRepForCachingDisplay` and `cacheDisplay`, with a 300-frame synthetic
fixture at zoom 100 and 300. It always checks both renders; setting the environment
variable additionally writes `grid-300-zoom-100.png` and `grid-300-zoom-300.png`.
No app/window is launched. Both PNGs were inspected in this lane.

Debug xcodebuild was attempted with derived data, packages and caches in this
worktree. Package resolution cannot create its nested sandbox here
(`sandbox-exec: sandbox_apply: Operation not permitted`). The package compiled and
its targeted tests ran. All app Swift sources separately passed `swiftc -typecheck
-disable-sandbox` against the built package. Existing NSImage/Sendable availability
warnings remain in preview code; it was not changed.

The full suite is left to the lane/review runner per the Codex lane rules. Real
trackpad feel, display-link scheduling and on-screen animation have not been
visually exercised; this is deliberately a headless build, not perceptual QA.
No changes were made to the main checkout or installed app.
