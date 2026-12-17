# Contributing to Edgewise

Thanks for looking. Edgewise is a small macOS app that depends on private interfaces, so a few rules keep it honest. Read
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) first; it explains where things live and why.

## Build and test

Requirements: macOS 26 or later, Apple silicon, Xcode 26 command line tools (Swift 6.2).

```bash
swift build                  # debug build
swift test                   # the tests (all of them are in EdgewiseCore)
scripts/check.sh             # the gate: both, with warnings as errors
scripts/build.sh             # dist/Edgewise.app
scripts/build.sh --install   # build, install to ~/Applications and open it
```

**The gate is `scripts/check.sh`, and it must pass with zero warnings.** It runs `swift build -Xswiftc -warnings-as-errors`
and `swift test -Xswiftc -warnings-as-errors`; CI runs the same commands on `macos-26`. A pull request that does not pass
the gate is not reviewed yet.

Running the app from the build directory (`.build/debug/Edgewise`) works, but macOS ties the Accessibility permission to the
code signature. An ad-hoc build loses it on every rebuild. If you rebuild a lot, sign with a stable identity
(`EDGEWISE_SIGN_IDENTITY="Apple Development: ..."`).

Command-line modes that never change anything are the quickest way to look at a problem: `Edgewise --devices`, `--levels`,
`--now-playing=5`, `--diagnose`, `--selftest --seconds=10`. If the pointer is ever left stuck, `Edgewise --release`.

## Where code goes

- **If it can be decided from numbers, it goes in `Sources/EdgewiseCore`**: gesture rules, level mapping, settings, actions,
  calibration analysis. `EdgewiseCore` imports Foundation only, is a set of value types, and has the tests.
- **If it needs macOS, it goes in `Sources/Edgewise`**, behind the protocols in `Sources/Edgewise/Seams`. Keep the app target
  thin: it should move bytes between macOS and the core, not make decisions the core could make.
- A change to a contract in `Seams/`, `Gesture.swift`, `Settings`, `Action.swift` or `NowPlaying.swift` affects several
  modules; say so in the pull request.

## Tests

- Tests live in `Tests/EdgewiseCoreTests`. New behaviour gets a test; a bug fix gets a test that fails without the fix.
  Watch the new test fail before you make it pass.
- For a threshold you test, break it on purpose once (move the number) and check a test catches it. A threshold no test
  notices is a threshold nobody will notice breaking.
- The app target has no unit tests because it talks to hardware. Describe in the pull request how you tried it by hand
  (which Mac, which macOS, which trackpad).

## Changing a gesture recogniser

Recognisers (`EdgeRecognizer`, `TapTracker`, `BottomSwipe`, `ScrubTracker`, `PipelineEngine`) were tuned against recorded
sessions, and they are easy to improve for one hand and break for another. So:

1. Record your own sessions (the calibration in the main window saves its recording to
   `~/Library/Application Support/Edgewise/Calibration`) or use any `frames.jsonl` you have.
2. Replay them **before** your change: `swift run -c release edgewise-lab replay path/to/*.jsonl`. Keep the output.
3. Replay **after** your change.
4. **Put both sets of numbers in the pull request**: slides caught out of deliberate slides, false starts out of touches that
   should not start one, and the counts for bottom taps, flicks, scrubs and corner double taps. A change that lowers
   what is caught or raises a false start needs a reason that outweighs it. Recordings contain only touch geometry, but
   they are still yours: do not commit them, and describe your results in numbers.
5. Add unit tests with synthetic frames for the new rule.

## Code style

- **English** in code, comments, UI text, commit messages and documentation.
- **Names are spelled out**: `millimetres`, `milliseconds`, `maximumContactSize`, not `mm`, `ms`, `maxCS`. Units go in the
  name.
- **Comments say why**, briefly: the measurement, the failure it prevents, the behaviour of macOS it works around. They do
  not repeat what the code says. A threshold's comment should say where the number comes from.
- Swift 6 strict concurrency is on. No `@unchecked Sendable` without a comment saying what protects the state.
- No new package dependencies. Do not copy code from other projects; ideas are fine, and credit them in the pull request.
- Format like the code around you (4-space indent, 120 columns).

## Nothing may block the main thread

This is the rule that matters most. Edgewise sits on every touch, every key and every click, and a stall in the main thread
once made macOS disable an event tap and let a key leak through. In particular:

- The main thread never waits on the touch queue, the engine queue, audio or the display driver.
- The touch and engine queues never wait on the main thread, audio or the display driver.
- Event tap handlers return fast and never wait for the main thread.
- The pointer is never left frozen: if you freeze it, every path out releases it.
- Private interfaces are looked up with `dlsym` and checked; a missing symbol degrades one feature and is reported
  (see [docs/PRIVATE-APIS.md](docs/PRIVATE-APIS.md)). If you add one, add it to that page, with what breaks and how
  Edgewise degrades.

The full list is in the threading rules of [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## No personal data

Fixtures, tests, screenshots, logs and issue reports must not contain real names, home paths, e-mail addresses, song
titles from your own library, or recordings of your typing. Use invented sample data. The screenshots in the README are
rendered off screen with invented data (`Edgewise --snapshot-ui=<folder>`, `--snapshot-hud=<folder>`); use those for the
interface.

## Commits and pull requests

- [Conventional Commits](https://www.conventionalcommits.org/): `feat:`, `fix:`, `refactor:`, `test:`, `docs:`, `ci:`,
  `chore:`. One logical change per commit. Say why in the body.
- Fill in the pull request template. Say what you ran (`scripts/check.sh`, the replay numbers, the Mac and macOS version
  you tried it on) and what you could not check.
- Update [CHANGELOG.md](CHANGELOG.md) for anything a user would notice.
- By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
