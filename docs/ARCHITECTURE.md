# Architecture

Edgewise is a SwiftPM package (Swift 6.2, strict concurrency, macOS 26+). It has four targets:

| Target | What | Depends on |
|---|---|---|
| `EdgewiseCore` | Everything that can be decided without the operating system: gesture recognition, level mapping, settings, the action library, recordings, calibration analysis. Foundation only. All of the tests are here. | none |
| `Edgewise` | The app: the part that touches macOS. | `EdgewiseCore` |
| `EdgewiseNowPlaying` | A small C dynamic library that reads and controls what is playing. It is loaded by `/usr/bin/perl`, not by the app. | none |
| `edgewise-lab` | Developer tool: replays recorded touch sessions through the gesture pipeline and scores them. | `EdgewiseCore` |

The split is the point of the design: a decision that can be made from numbers goes in `EdgewiseCore`, where it is a value
type with tests and can be replayed from a recording; the app target stays thin and only moves bytes between macOS and
the core.

## Module map

```
Sources/
  EdgewiseCore/
    Input/          Contact, Frame, Surface; TouchRecord (the 96-byte MultitouchSupport record)
    Gestures/       GesturePipeline (the contract), PipelineEngine, EdgeRecognizer, TapTracker,
                    BottomSwipe, ScrubTracker
    Level/          LevelMapper, Feel (detents, boost scale), BoostDrive, VolumeWall, FlickJudge, KeyStep
    Settings/       Settings and its sections, tolerant decoding, migration from 1.x
    Actions/        Trigger, Action (the library), Bindings and their defaults
    Media/          NowPlaying, MediaCommand, SkipPlanner
    Calibration/    The calibration contract: steps, session, analysis
    Recording/      Reading and writing frames.jsonl
  Edgewise/
    Seams/          The contracts between the app's modules (protocols and plain data)
    Platform/       Trackpad input, haptics, pointer, event taps, system actions, permissions
    Levels/         Audio output, display brightness, the XDR boost, the level controller
    Media/          The now-playing helper's host, media keys as a last resort
    HUD/            The glass HUD island above the Dock: timeline, motion tracks, surfaces, views, overlay controller
    UI/             The window (Gestures, Calibrate, Settings), the trackpad drawing, the design tokens
    Calibration/    The calibration controller
    App/            main.swift and the engine that composes the modules
  EdgewiseNowPlaying/  EdgewiseNowPlaying.c, run inside perl
  edgewise-lab/        main.swift
Tests/EdgewiseCoreTests/
scripts/            check.sh (the gate), build.sh (packaging; compiles Resources/Edgewise.icon with actool)
```

### EdgewiseCore

- **`GesturePipeline`** is the one entry point for gestures. The engine, calibration and `edgewise-lab` all feed it
  `Frame`s and act on the `GestureEvent`s it returns. It is a value type: two copies fed the same frames return the same
  events, which is what lets calibration replay a recording under candidate settings. Inside, `PipelineEngine` owns
  `EdgeRecognizer` (left and right slides), `ScrubTracker` (the top edge), two `TapTracker`s (the bottom strip and the
  corners) and `BottomSwipe` (flicks). The ownership rules are in the comment on `GesturePipeline`: one touch makes at
  most one gesture, whichever recogniser claims it first owns it, typing (also a key pressed during a touch) and clicks and second fingers and palms turn
  every candidate down, and while a scrub or a slide runs the other does not start, and every touch that came near a gesture leaves a `GestureVerdict` with the reason.
- **Level code** (`LevelMapper`, `Feel`, `BoostDrive`, `VolumeWall`, `FlickJudge`, `KeyStep`) turns finger travel into a
  level: velocity-dependent gain, a stepped mode for volume with a dead band so a finger resting on a boundary never
  flickers, magnets that settle on detents, the elastic wall at the top of the range and the two-stage boost.
- **Settings** are one `Codable` value stored as JSON under `settings.v2`. Decoding is tolerant: a missing key keeps its
  default and a number out of range is clamped, so shipping a new field never resets the others. Settings from 1.x are
  read once from `settings.v1` and migrated.
- **Actions**: `Trigger` (three bottom taps, two bottom flicks, two corner double taps), `Action` (the library) and
  `Bindings` (trigger to action, with the defaults).
- **Calibration** declares the steps, the session that records them and the analysis that proposes settings; see below.

### The app's modules and their seams

`Edgewise/Seams/` holds the contracts. Each module implements a protocol; the engine composes them; nothing in the UI talks
to the engine or to a platform module directly.

| Seam | Implemented by | Contract |
|---|---|---|
| `TouchSource` | `Platform/TrackpadInput` | Frames on one private queue; keeps itself attached; never blocks on the main thread |
| `HapticOutput` | `Platform/TrackpadHaptics` | Callable from any thread; never blocks the caller |
| `LevelControlling` | `Levels/LevelController` | Called on the engine's serial queue; never waits on the main thread, audio or the display |
| `MediaControlling` | `Media/MediaController` | Commands answer on the main actor; reports what plays |
| `SystemActionPerforming` | `Platform/SystemActions` | Runs on the main actor; serves the top-edge switcher |
| `HUDPresenting` | `HUD/HUDController` | Main actor; updates coalesced to at most one per display frame |
| `CalibrationRunning` | `Calibration/CalibrationController` | Fed frames from the touch queue; while it runs no gesture reaches an action |
| `AppState` / `AppActions` | the engine / `UI` | The UI reads observable state and asks for anything beyond changing settings through `AppActions` |

- **Platform** reads the trackpad (`Multitouch`, `TrackpadInput`), plays haptics, owns the pointer (`Pointer`), hosts the
  event taps (`EventTap`, `MediaKeyTap`, `TapClickGuard`, `CalibrationShield`), runs system actions and knows about
  permissions.
- **Levels** reads and writes volume through CoreAudio, brightness through DisplayServices, and runs the XDR boost
  (`BoostOutput`). Callers always get cached values; writes and the boost's gamma work run on queues of their own.
- **Media** hosts the helper and sends commands (see below).
- **HUD** is one clear overlay over the screen in use, with each part at the edge it is controlled from: level
  capsules on the sides, the song card above the Dock, window placement and the switcher under the notch, toasts in
  their corner, all dark frosted Liquid Glass. A pure timeline (`HUDTimeline`) says where every part stands at any
  moment; the screen, snapshots and filmstrips draw from it. The overlay never becomes key or main, so it never takes
  focus or clicks. It draws on a display link at 80 to 120 Hz while anything moves and is ordered out when nothing shows.
- **UI** is one window with three modes; there is no menu bar item (see `docs/DESIGN.md`). The trackpad drawing is fed by a lock-protected
  snapshot (`LiveTouches`) that the touch queue writes about 125 times a second and the drawing reads once per display frame.
- **Engine / App** (`App/`) composes all of the above: it receives frames, runs the pipeline, routes each event to
  levels, media, system actions, haptics and the HUD, publishes state for the UI, and applies setting changes.

### The now-playing helper

Since macOS 15.4 a process that is not signed by Apple gets nothing back when it asks MediaRemote what is playing; sending
commands is still allowed. An Apple platform binary can still read it. So `EdgewiseNowPlaying.c` is built as a dynamic
library and `MediaController` starts `/usr/bin/perl` with a few lines of script that load the library with perl's own
`DynaLoader` and call its entry point `edgewise_now_playing_run`. Inside the perl process the library looks up the
MediaRemote symbols at run time, subscribes to the now-playing notifications, and talks to the app over the process's
pipes in lines of flat JSON: reports go out (title, artist, album, duration, elapsed time and its timestamp, rate,
artwork bytes, an ad flag, the playing app), commands come in (`id`, `command`, optional `position` or `interval`) and
are answered by `id`. The library signs on its own (`scripts/build.sh` does it before sealing the app). If the helper
dies, `MediaController` restarts it with a back-off from 0.5 s to 30 s; while it is down, commands go from the app's own
process through MediaRemote, and as a last resort through the keyboard's media keys, which are sent only when something
would take them. Nothing in this path touches the network: the cover image is the bytes MediaRemote hands over.

`SkipPlanner` (in `EdgewiseCore`, tested) decides what a skip means: seek to `position ± seconds` when the position and
duration are known (the only skip that Chromium and Firefox accept; one second short of the end so the item does not
end by itself; quick taps build on the target of the seek still on its way), otherwise ask the player to skip by an
interval, and refuse during an ad.

## Data flow

```mermaid
flowchart LR
    subgraph macOS
        MT[MultitouchSupport<br/>callback thread]
        TAPS[Event taps<br/>own threads]
        MR[MediaRemote]
    end

    MT -->|decode 96-byte records<br/>check plausibility| TQ[Touch queue<br/>frames ~125 Hz]
    TQ --> EQ[Engine serial queue]
    EQ --> P[GesturePipeline<br/>EdgewiseCore]
    P -->|GestureEvent| EQ
    P -->|GestureVerdict| LOG[(Log)]

    EQ -->|edge events| LV[LevelController]
    EQ -->|taps, flicks, corners| ACT[Bindings → Action]
    EQ -->|scrub events| SW[Top-edge switcher]
    EQ -->|every frame| CAL[CalibrationController<br/>while running]

    LV --> OUT[Audio / Display / Boost<br/>own queues]
    LV --> HAP[Haptics<br/>own queue]
    ACT --> MED[MediaController]
    ACT --> SYS[SystemActions<br/>main actor]
    MED <-->|pipe| HELPER[perl + EdgewiseNowPlaying]
    HELPER <--> MR

    LV -->|HUDUpdate| HUD[HUD<br/>main actor, display link]
    MED -->|NowPlaying| HUD
    SW --> HUD
    EQ -->|LiveTouches snapshot| UI[UI<br/>main actor]
    EQ -->|AppState| UI
    UI -->|settings, AppActions| EQ

    TAPS -->|media keys| LV
    TAPS -->|tap-to-click claim| EQ
```

A frame's life: MultitouchSupport calls back on its own thread with a buffer that is valid only during the call. The
reader decodes the 96-byte records, checks each one for plausibility, and hands the frame to a private high-priority
queue; there it gets the physical button state and the time since the last key press and is delivered to the engine.
The engine feeds `GesturePipeline` and routes what comes out.

## Threading rules

These are the rules the code is written to; a change that breaks one is a bug, whatever it does for speed.

1. **The main thread never waits** on the touch queue, the engine queue, audio or the display driver. Anything the UI
   needs from them it reads from a cache or an observable snapshot. Platform and level code hand out cached values
   (`AudioOutput` keeps its snapshot fresh with property listeners; `DisplayBrightness` refreshes in the background, every
   few seconds when idle and about 15 times a second while a slide needs live nits).
2. **The touch and engine queues never wait on the main thread**, audio, or the display driver. `NSScreen` may only be asked
   on the main thread, so the screen is sampled there and the answer cached. (The boost's own queue may wait for the main
   thread once, to open its one-pixel window; no gesture waits on that queue.)
3. **Writes are off-thread and newest-wins.** `OutputWriter` keeps only the newest command per output, so a slow audio
   write never queues stale levels. Haptics create, open, actuate and close an actuator per cue on a private queue and
   drop cues once a few are waiting.
4. **Event taps run on their own threads**, each with its own run loop, and their handlers return quickly: the media-key
   tap answers from what is known already; the tap-to-click guard may wait a few milliseconds for a finger that is lifting
   right now, never for the main thread. A tap is built only once Accessibility is granted, rebuilt when the permission
   goes and comes back, and re-enabled at once on `tapDisabledByTimeout` and `tapDisabledByUserInput`. The preference
   read behind the tap-to-click setting is IPC, so it runs on a timer, not on the tap thread.
5. **The pointer is never left frozen.** While a slide runs, Edgewise holds the pointer still; the freeze is released when the
   slide ends or is undone, at launch, at exit, on SIGTERM, SIGINT and SIGHUP, on crash signals (on an alternate stack, then
   the signal is re-raised so the crash report still happens), and by a watchdog when touch frames stop arriving for 0.3 s
   while frozen. The signal sources run on the pointer's private queue, never the main one, so a stuck main thread cannot
   keep the pointer frozen. `Edgewise --release` is the manual valve. The CoreGraphics calls apply "the state wanted now" on
   one serial queue, so a quick freeze then release can never end up dissociated.
6. **Fail open.** The calibration shield holds back clicks outside the window only while the main thread has beaten in the
   last second; a stalled main thread or a forgotten `lower()` cannot keep a click from the Mac for more than a second.
7. **Garbage is never passed on.** A touch record that fails its plausibility check is dropped; several in a row stop the
   reader and put a plain-words problem in the UI (see [PRIVATE-APIS.md](PRIVATE-APIS.md)).
8. **The trackpad keeps itself attached**: it watches IOKit for pads arriving and leaving, registers again after wake,
   unlock and a session switch, ignores virtual mirror devices, and looks again every 3 s while there is none.

## Recordings and `edgewise-lab`

A recording is a `frames.jsonl` file, one JSON object per line:

- `{"event":"device", ...}`: a trackpad (its MultitouchSupport family, whether it is built-in, its size in millimetres).
- Other `event` lines: a step starting, a haptic fired, a question answered. Only the kind, step and time are kept.
- A frame: `hex` (the 96-byte records of its contacts as hex; the layout is in [PRIVATE-APIS.md](PRIVATE-APIS.md)), `ts`
  (driver time in seconds), `btn` (a physical click is down), `key` (milliseconds since the last key press, left out when
  none was seen), `step` (the label, `ramp-volume#2`), `t` (the recorder's clock), `f` and `dev`. The oldest recordings
  carry only `c`, the same contacts as number rows. Lines that cannot be read are counted, not fatal.

`Recording` in `EdgewiseCore` reads and writes this format; `TouchRecord` decodes the records for both the live reader and
the replay, so they cannot disagree. Calibration writes its recording, each frame labelled with its step, to
`~/Library/Application Support/Edgewise/Calibration`.

```bash
swift run -c release edgewise-lab replay [--json] path/to/frames.jsonl [more.jsonl ...]
```

`edgewise-lab replay` runs every step of every file through a fresh `GesturePipeline` with the default configuration and
prints, per step: slides caught out of deliberate slides, false starts out of touches that should not start one (taps,
clicks, drags, typing, two-finger scrolls, thumbs, pointer moves along the edge), bottom taps, bottom flicks, top
scrubs (and how many only armed), corner double taps. Edge slides are scored touch by touch, each alone through a fresh
pipeline: a slide counts when it began and was not undone. `--json` prints the same as JSON for comparing runs.

## Calibration

Calibration measures your hand in about two minutes and never makes things worse.

- **Positive steps** ask for a gesture, attempt by attempt: right edge, left edge (6 slides each), bottom taps (3 per
  zone), bottom flicks (3 each way), the top edge (4 scrubs), the corners (2 double taps each). Every lift in such a step
  is a sample, recognised or not. **Negative steps** ask for ordinary use (the pointer for 20 s, typing for 25 s) and count
  what Edgewise would have done by mistake. A step whose gestures are all off is left out.
- While it runs, no gesture reaches an action, the HUD or the levels: the music does not stop and the volume does not
  change. Only the drawing and the haptics answer.
- **Scoring.** `CalibrationAnalysis.analyze` derives candidate settings from the samples, then replays the whole recording
  through `GesturePipeline` under the current, the candidate and the default settings. The score of a setting is
  **hits − 3 × false triggers**, where a hit is a gesture recognised with the right label and a false trigger is anything
  that fired in a negative step or fired as another kind of gesture. A false trigger costs three hits because a gesture
  that happens by itself (a song skipped while typing) is worse than one that has to be repeated.
- **Never worse than now.** The proposal that is offered is the best-scoring candidate, and it is offered only if it scores
  above the current settings; otherwise the result shows the numbers and no Apply button. The result lists each kind of
  attempt before and after, and each changed setting in millimetres, old to new.
- The analysis is pure and deterministic, so the same recording gives the same proposal, and a recording can be replayed
  with `edgewise-lab` afterwards.

## Build and gate

- `scripts/check.sh`: `swift build -Xswiftc -warnings-as-errors`, then `swift test -Xswiftc -warnings-as-errors`. This is the
  gate; CI runs the same two commands on `macos-26`.
- `scripts/build.sh [--install]`: release build of `Edgewise` and `EdgewiseNowPlaying`; assembles `dist/Edgewise.app` with the
  helper in `Contents/Frameworks`; signs the helper first and then the app (hardened runtime, entitlements); with
  `--install` quits a running Edgewise, frees the pointer with `--release`, replaces `~/Applications/Edgewise.app`, registers
  it with Launch Services and opens it.
- The app also has read-only command-line modes, useful when something looks wrong: `--release`, `--devices`,
  `--levels` (reads volume and brightness without changing them), `--now-playing[=seconds]` (reads what plays),
  `--diagnose`, `--selftest`, and the off-screen renderers `--snapshot-ui=<folder>` and `--snapshot-hud=<folder>`.
