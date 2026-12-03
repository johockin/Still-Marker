# Sprint 2b: theatrical extraction

Watch extraction at its natural rate, pick frames from a quiet recent strip, or pause
and scrub back before the finished grid arrives with your picks intact.

- The strip shows the latest 12 frames while live. While paused it follows the
  inspected frame so older frames remain visible and pickable. Hover exposes timecode.
- P and thumbnail clicks add real picks. Space picks the displayed frame and toggles
  visual pause, satisfying both the pick shortcut and Phase 4 pause requirement.
  Resume returns to the latest frame; arrows pause and clamp to extracted bounds.
  Extraction itself never pauses. Escape keeps extraction running in the grid.
- A gold dot blooms for 450ms, then settles to a persistent pick marker. Duplicate
  picks are harmless. Existing saved picks and export format survive theater saves.
- ETA begins after 30 seconds and estimates remaining work from elapsed time and
  extraction progress. It includes analysis time and is deliberately labelled “about”.
- Completion transitions to the grid immediately, including while paused. No
  artificial 1.5-second-per-frame backlog. Existing Cancel / Command-period retained.
- TheaterScene lives in StillMarkerCore so the headless render uses the same view
  as the app. TheaterState is the pure transport/ETA model. AppViewModel owns lifecycle.

## Verification

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build-lane/modules" \
TEST_RUNNER_STILLMARKER_SHOTS="$PWD/.build-lane/shots" \
swift test --disable-sandbox --package-path StillMarkerCore \
  --scratch-path "$PWD/.build-lane/swift" --filter 'TheaterTests|AppViewModelTests'
```

16 tests pass: strip bounds, live following, pause/resume, scrub limits, completion,
ETA guards/rate, pick persistence/restoration, reset, cancellation and generation
races in the touched AppViewModel test file. The render test captures live and paused
1000×640 fixtures with three picks, ETA and bloom. Both PNGs were visually inspected.
Outputs are in `.build-lane/shots/theater-{live,paused}-picks.png`.

Debug xcodebuild was attempted with worktree derived data; package resolution is
blocked by sandbox-denied user cache writes. Separate app-source typechecking uses
the built package. No full test suite was run, per the Codex lane rule; the review
runner owns it. No UI app launch or install. Static renders cannot verify animation
feel or physical keyboard focus; those remain review QA.
