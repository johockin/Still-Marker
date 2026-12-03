# Sprint 2b-2: the theater keeps its calm pace

Frames advance one at a time every 1.5 seconds, giving Johnny time to spot and
pick them even when extraction finishes quickly. This restores the May 3 pacing
feedback while retaining Sprint 2b’s strip, gold bloom, vignette, grain and ETA.

- The first frame appears immediately. Extraction updates availability without
  advancing display. A view-lifecycle task sleeps 1.5 seconds between ticks;
  extraction updates and the separate ETA timeline cannot restart that clock.
- The strip contains up to 12 previously displayed frames. While paused it follows
  the inspected frame; it never exposes frames extracted ahead of playback.
- P and Space pick the shown frame and never change pause state. Thumbnail clicks
  still pick that thumbnail. Arrows pause and scrub only through shown history.
  Return resumes from the inspected frame with a fresh 1.5-second wait.
- The grid arrives only when the shown frame reaches the last extracted frame and
  extraction is complete. Escape opens the grid at any time, preserving picks and
  allowing extraction to continue. Cancel / Command-period remain available.
- ETA still describes extraction throughput after 30 seconds, including analysis
  time. It does not estimate the remaining slideshow duration.

## Verification

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build-lane/modules" \
TEST_RUNNER_STILLMARKER_SHOTS="$PWD/.build-lane/shots" \
swift test --disable-sandbox --package-path StillMarkerCore \
  --scratch-path "$PWD/.build-lane/swift" --filter 'TheaterTests|AppViewModelTests'
```

19 targeted tests passed: 8 TheaterTests and 11 AppViewModelTests. Coverage includes
clock-only advancement, no banking ticks or outrunning extraction, displayed-only
strip/scrub bounds, arrows pausing, Return resuming from the shown frame, P/Space
picking without changing pause state, completion waiting for catch-up, Escape,
ETA, persistence, cancellation and generation races.

Both 1000×640 production-scene headless shots were regenerated and visually
inspected. They show 24 extracted frames but only 20 displayed; the live frame is
20 and the paused frame is 9. Three picks, bloom, ETA and the new hint are visible.
Artifacts: `.build-lane/shots/theater-{live,paused}-picks.png`; captured test output:
`.build-lane/tests.log`. App source typecheck was blocked by the sandbox:
`sandbox-exec: sandbox_apply: Operation not permitted`, followed by SwiftUI macro
plugin malformed-response errors. Output: `.build-lane/typecheck.log`.

Only targeted test files were run; Planning’s review runner owns the full suite.
No UI launch, install, main checkout edits or commits. Headless renders and state
tests do not verify physical keyboard focus or the perceived animation feel.
