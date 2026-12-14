# Kenar

Slide along the edges of your Mac's trackpad to change the volume and the screen brightness, tap or flick the
bottom edge to control music, and slide along the top edge to move through the song. *Kenar* is Turkish for *edge*.

- **Right edge: volume.** Steps of 5, each with a light haptic tick on the trackpad; a firmer one at 25, 50
  and 75 and at either end.
- **Left edge: brightness.** Smooth, with soft magnetic stops at 100, 200, 300 and 400 nits; the reading counts
  in fifties. A quick, short flick jumps straight to the next stop, 200, 400, 600 nits and, on an XDR display,
  on to 800, 1000, 1200, 1400 and 1600, without showing anything in between.
- **Extra brightness on XDR displays.** At the top of the normal range the slide meets a wall: it stretches and
  springs back, so you never pass it by accident. Lift the finger, put it back and push on deliberately, and it
  snaps through to the panel's extra headroom, up to 1600 nits on a MacBook Pro's Liquid Retina XDR display.
  It turns itself off on battery below 20 %, when the Mac runs hot, on sleep and on lock, and stays out of the
  way when another app (BetterDisplay's XDR mode, for one) already boosts the panel.
- **Bottom edge: music.** Tap to play or pause; flick right for the next song, left for the previous one. While
  Spotify is open the command goes straight to Spotify, so a paused video in a browser tab does not catch it.
- **Top edge: seek.** Slide sideways along the very top of the trackpad to move through the song Spotify is
  playing; the card shows where you are, with a tick every 10 seconds. Lift to go there, or move down off the
  edge to call it off. Kenar learns the song's position from Spotify's own notifications, so after Kenar starts
  it knows the song once Spotify changes song, pauses or resumes.
- **Speed-aware.** Slow is precise, a fast slide covers more ground.
- **Headphone limit.** With headphones on, volume stops at 70; push again to go past it.
- **Its own level display.** A small dark glass capsule above the Dock (or in the middle of the screen) with
  the level, and the brightness in nits. When Spotify changes song it turns into a card with the cover, title
  and artist. It never takes focus or clicks. The keyboard's volume and brightness keys show it too.
- **Calibration.** A couple of minutes of ordinary touches (slides, taps, clicks, drags, typing, scrolling) tune
  the detector to your hands; you see how well it separates slides from everything else before you apply it.
- **Menu bar app** with a main window: live trackpad view, status, settings and calibration.

## How a slide is told apart from everything else

Recorded sessions decide the standard values: replayed through the detector, they caught 39 of 42 deliberate
slides, and of 77 taps, clicks, drags, typing palms, resting thumbs and two-finger scrolls one started a slide.
`Kenar --replay=<frames.jsonl>` repeats that check on a recording (the recordings themselves are not part of
the repository).

| Rule | Standard |
|---|---|
| Starts in the outer band of the trackpad | 10 % of the width (about 12 mm) |
| Moves vertically soon after touching down | 1.5 mm within 600 ms near the outer edge; 2.5 mm from 5 mm in; 4 mm from 10 mm in |
| Goes along the edge, not across it | sideways at most 80 % of the travel near the edge, 50 % from 5 mm in, 20 % from 10 mm in |
| Is a fingertip, not a palm or thumb | contact size up to 1.2, not growing like a palm; a contact the driver calls a palm and drawn out past 1.65 to 1 needs 8 mm of travel |
| Is alone, without a click | one moving finger (a thumb resting still is ignored), button up |
| Is not part of typing | at least 800 ms after the last key press (1.25 s in the outermost strip) |

A click or a second finger within 150 ms of the slide starting undoes it, and so does leaving the edge sideways
within the first half second. While a slide runs the pointer stays still; it is released when the finger lifts,
if touch frames stop arriving, on quit, and at every launch.

A bottom-edge tap is one finger, under 250 ms, moving less than 2 mm, in the lowest 15 % of the pad. With
tap-to-click on, the click macOS makes from that tap is taken back, so it does not click whatever is under the
pointer. A flick is a straight sideways stroke of 5-40 mm starting in the lowest 28 % (about 22 mm; set on the Edges page) that is still
moving when the finger lifts; a pointer move that comes to rest before lifting is not a flick, nor is a longer stroke.

A seek starts from one finger landing in the top 14 mm (set on the Edges page; corners included: an edge slide goes up and down, a seek sideways) and resting there for 0.2 s until a light tick, so a pointer move along the top, which moves at once, never seeks; more than 0.75 s after the
last key press, that goes at least 3 mm sideways and fairly straight within 0.8 s. The finger may sag as it
goes; only a clear drop (12 mm below where it landed) lets go without seeking. Calibration widens the strip to
where your seeks land and narrows it only for typing, taps or clicks that would seek; no touch in the author's
recordings would have seeked with a strip up to 26 mm.

## Requirements

- macOS 26 or later; developed and tested on macOS 27 on a 14-inch MacBook Pro.
- A Force Touch trackpad for the haptic ticks. Other Macs and the Magic Trackpad are untested.
- A Liquid Retina XDR display for the extra brightness, and Apple silicon for the reading in nits; elsewhere the
  brightness is shown in percent and the slide stops at the top of the normal range.

## Permissions

- **Accessibility**, for the keyboard's volume and brightness keys and for taking back the click of a
  bottom-edge tap. Kenar asks for it on first launch. Without it the edges still work and the keys behave as
  macOS's own. An ad-hoc signed build loses the permission on every rebuild; sign with a stable identity to keep
  it.
- Nothing else is required. Kenar sends music commands to Spotify through the system's media remote, which
  needs no permission; the Apple-event fallback may ask once to control Spotify.

## Privacy

Kenar works on your Mac and has no account, analytics or updater. The one network request: when Spotify changes
song, Kenar asks `open.spotify.com/oembed` for that track's public cover image, once per track, to show it on the
song card. Turning the song card off stops it. Kenar never reads what you type, only how long ago a key was
pressed. It keeps a log of its recent edge-touch decisions (positions and timings, no content) in
`~/Library/Logs/Kenar/touches.jsonl`, at most about 800 KB, for `--diagnose`.

## Build

Requires macOS 26 or later and Swift 6.2.

```bash
./scripts/check.sh            # zero-warning build and the tests
./scripts/build.sh            # dist/Kenar.app, signed with your development identity if you have one, else ad hoc
./scripts/build.sh --install  # also installs to ~/Applications and opens it
```

Command-line helpers, run from `Kenar.app/Contents/MacOS/Kenar`:

| Flag | What it does |
|---|---|
| `--release` | Hands the pointer back if anything ever left it frozen. |
| `--devices` | Lists the multitouch devices and the outputs without changing anything. |
| `--diagnose` | Asks the running app why its recent edge touches did or did not become slides. |
| `--replay=<frames.jsonl>` | Runs a recorded session through the detector and counts slides and false starts. |
| `--snapshot=<folder>` | Renders the windows and the level display to PNG files without putting them on screen. |

## Troubleshooting

- **The pointer does not move:** run `~/Applications/Kenar.app/Contents/MacOS/Kenar --release`.
- **A slide did not register, or something started a slide by itself:** `Kenar --diagnose` lists the recent edge
  touches and why each was taken or turned away; a calibration (main window) tunes the detector to your hands.
- **Bottom-edge taps get in the way of clicking with tap-to-click:** turn off "Tap for music" under Edges → Bottom edge.

## Uninstall

Turn off "Open Kenar at login" (General), quit Kenar from its menu, then:

```bash
rm -rf ~/Applications/Kenar.app ~/Library/Logs/Kenar
defaults delete com.tavsan.kenar
tccutil reset Accessibility com.tavsan.kenar
```

## Layout

| Path | What |
|---|---|
| `Sources/KenarCore` | Slide, tap and flick recognition, level mapping, the boost drive, settings, calibration analysis. Foundation only, tested. |
| `Sources/Kenar` | The app: multitouch input, volume, brightness and boost, media keys and music commands, haptics, pointer, level display, windows. |
| `Tests/KenarCoreTests` | Tests for the core. |

## Caveats

Kenar relies on private macOS interfaces, as other trackpad tools do, and a macOS update can change them:
`MultitouchSupport` to read the trackpad (a fixed 96-byte touch record) and drive its haptic engine,
`DisplayServices` to set the brightness, the display driver's `IOMFBBrightnessLevel` and `BLNitsCap` registry
values for the reading in nits, `MediaRemote` to address Spotify (its declaration follows WebKit's BSD-licensed
`MediaRemoteSPI.h`; seeking uses its `SeekToPlaybackPosition` command), Spotify's `PlaybackStateChanged`
notification for the song card and the seek's starting point, and private glass and
backdrop keys for the level display, which falls back to the public glass when they are missing. If a symbol
disappears, the feature that needs it stops; if the touch record changes shape, readings would be wrong until
Kenar is updated. Brightness and the boost apply to the built-in display; with BetterDisplay
installed, the brightness keys on an external display are left to it.

## License

MIT
