# Changelog

All notable changes are listed here, newest first. The format follows [Keep a Changelog](https://keepachangelog.com/),
and versions follow [Semantic Versioning](https://semver.org/).


The app was called Kenar (Turkish for *edge*) until 2.0.

## 2.0.0 — unreleased

Edgewise 2 is a rebuild. The gesture recognisers keep the thresholds measured for 1.x (they were taken from real recordings
and replay with the same results), but the architecture, the interface and the media path are new.

### Added

- **Bottom strip with three tap zones**: left skips back, middle plays or pauses, right skips forward, with a configurable
  skip length of 5, 10, 15 or 30 seconds. Quick taps add up, and the song card shows the running total.
- **Media for whatever plays.** Commands and the song card work for Music, Spotify, podcasts, video players and browsers,
  through the system's now-playing service; they are no longer tied to Spotify.
- **Top edge: rest, then slide.** A finger rests on the top edge until a light tick says it is armed, then slides
  sideways to step through open apps (most recent first, shown as a row of icons; lifting switches). Tabs mode steps through
  the tabs of the front app instead. A pointer moving along the top never triggers it.
- **Top corners**: double tap. The left corner opens Mission Control, the right one mutes.
- **Every trigger can be bound to an action** from a library: play or pause, next, previous, skip forward or back, mute,
  Mission Control, app windows, show desktop, apps, lock screen, screenshot, open an app, run a Shortcut, press a
  keyboard shortcut, or nothing.
- **New interface**, written from scratch: one window with three modes (Gestures, Calibrate, Settings) around a live
  drawing of the trackpad; click a zone or touch it on the trackpad to edit it. No menu bar icon; the app keeps working
  in the background when the window is closed.
- **Media on one strip**: the bottom strip's thirds tap for back 10 s, play or pause, forward 10 s, and a sideways
  flick in the same strip goes to the previous or next track, for whatever plays (not only Spotify).
- **New icon**, an Icon Composer document with Liquid Glass layers.
- **New level display** (HUD): one glass island that morphs between the level plate, the song card, the app-switcher strip
  and a toast; drawn on a display link at up to 120 Hz; follows Reduce Motion and Reduce Transparency; three glass looks.
- **New calibration**: guided steps for every gesture plus ordinary pointer use and typing, an answer after every attempt,
  and a result in numbers. The proposal is scored on the whole recording (hits − 3 × false triggers) and is offered only
  if it beats the current settings. Recordings are saved so `edgewise-lab` can replay them.
- **Settings v2**: one JSON value, decoded tolerantly (a missing key keeps its default, a number out of range is clamped).
  Settings from 1.x are migrated on first launch.
- **`edgewise-lab`**, a replay tool: runs recorded sessions through the gesture pipeline and reports slides caught, false
  starts, taps, flicks, scrubs and corner double taps per step.
- **Command-line helpers**: `--release`, `--devices`, `--levels`, `--now-playing`, `--diagnose`, `--selftest`,
  `--snapshot-ui`, `--snapshot-hud`.
- **Self-healing trackpad input**: a trackpad that appears later, is replaced, or comes back after wake, unlock or a session
  switch is picked up without a restart; virtual mirror trackpads are ignored.
- Documentation: README, architecture, the list of private interfaces, contributing guide.

### Changed

- **Gesture recognition moved into `EdgewiseCore`** as one pipeline (value type, Foundation only, fully tested) that the app,
  calibration and `edgewise-lab` all use. One touch makes at most one gesture, and every near miss leaves a verdict with its
  reason.
- **Event taps run on their own threads** and never wait for the main thread; they are built when Accessibility is
  granted and rebuilt if it is lost, and re-enabled at once when macOS disables them.
- **Output work runs off the main thread**: volume and brightness are cached and written on private queues, newest write
  wins, and the XDR boost's gamma work has its own queue.
- **The pointer is released on every exit path**: at launch, at exit, on termination and crash signals, and by a watchdog
  when touch frames stop while it is frozen.
- **Now-playing is read through a helper** that `/usr/bin/perl` loads, because since macOS 15.4 only Apple-signed processes
  may read it. If the helper is down, commands fall back to MediaRemote in the app and then to the keyboard's media keys.
- Requires macOS 26 or later (Swift 6.2, strict concurrency).

### Removed

- **Top-edge song seek** (slide along the top to move through a Spotify song). It depended on Spotify's own notifications
  and did not work reliably; the top edge now does app and tab switching.
- **The network request for cover art.** 1.x asked `open.spotify.com` for a track's cover image; 2.0 uses the artwork the
  system already hands over, and makes no network connections at all.
- **Spotify-specific handling**, including the Apple-event permission it needed.
- The 1.x `--replay` and `--snapshot` flags; use `edgewise-lab replay` and `--snapshot-ui` / `--snapshot-hud`.

## 1.x

The first line, a menu bar app in which the edges of the trackpad are controls.

- Right edge: volume in steps of 5, with haptic ticks. Left edge: brightness, with soft stops, and a flick that jumps to
  the next stop.
- Extra brightness on XDR displays up to 1600 nits, behind an elastic wall, with exits on low battery, heat, sleep and
  lock.
- Bottom edge: tap for play or pause and flick for next or previous, for Spotify. Top edge: seek within the song.
- A headphone limit for volume, speed-aware sliding, a small glass level display with a song card, the keyboard's volume
  and brightness keys shown on it, a calibration that tuned the slide detector to your hands, and a diagnostics log.
