<p align="center"><img src="docs/icon/edgewise.png" width="128" alt="Edgewise icon"></p>

# Edgewise

Edgewise is a macOS app that turns the edges of your MacBook's trackpad into
controls: slide along the right edge for volume and the left edge for brightness (all the way into the XDR panel's extra
headroom), tap or flick along the bottom edge to control whatever is playing, rest a finger on the top edge and point
it to place the window in front (or slide to switch apps), double-tap a top corner for Mission Control or mute. Everything you do is answered with a trackpad
haptic and a small dark glass display above the Dock, and every gesture can be bound to something else.

![The window: a live drawing of the trackpad with every zone; the bottom flick is selected and its inspector is open](docs/images/window-dark.jpg)

## What it does

| Where | Gesture | Default |
|---|---|---|
| Right edge | Slide up or down | Volume, in steps of 5 %, with a light tick per step and a firmer one at 25, 50 and 75 % |
| Left edge | Slide up or down | Brightness, settling softly on 100, 200, 300 and 400 nits |
| Left edge, at the top of the range | Pull past the wall | Extra brightness on an XDR panel, up to 1600 nits |
| Left edge | Short, quick flick | Jumps straight to the next brightness stop (200, 400, then 800 to 1400 nits in the boost) |
| Bottom strip, left third | Tap | Skip back (10 s) |
| Bottom strip, middle third | Tap | Play or pause |
| Bottom strip, right third | Tap | Skip forward (10 s) |
| Bottom strip, anywhere | Flick sideways | Previous or next track |
| Top edge | Rest a finger for a moment, then move it like a joystick, or lift without moving | Window placement: left, right, up or down for that half, a diagonal for a quarter; lifting without moving fills the window, or shrinks a filled one to the middle with its proportions kept (or the app switcher, sound outputs, tabs, or off, which slide sideways) |
| Top-left corner | Double tap | Mission Control |
| Top-right corner | Double tap | Mute or unmute |

- **Media for whatever plays.** The bottom strip works for Music, Spotify, podcasts, video players and browser tabs
  alike: Edgewise talks to the system's now-playing service, not to one app. The skip length is 5, 10, 15 or 30 seconds.
  Quick taps add up; the song card shows the running total. When nothing plays, or an ad is on, the card says so
  instead of guessing.
- **Brightness boost.** On a MacBook Pro's Liquid Retina XDR display the top of the normal brightness range is an elastic
  wall: it stretches and springs back, so you never pass it by accident. Start a slide at the top and pull on, and the
  boost snaps in; inside it the finger moves without acceleration and a slow finger settles on 800, 1000 and 1200
  nits. The boost switches itself off on battery below 20 %, when the Mac runs hot, when the screen sleeps or locks, and
  it stays out of the way when another app already boosts the panel.
- **Headphone limit.** With headphones on, a volume slide that starts below 70 % stops at 70 %; push again to go past it.
- **Every trigger is rebindable.** The three taps, the two flicks and the two corners each run an action from a library,
  grouped as in the window:
  - *Media:* play or pause, next, previous, skip forward or back, mute.
  - *Windows:* fill or center the window in front (the top edge's middle, with the same glide), minimize it, full
    screen on or off, close it, hide its app, move it to the next display (same place and size, in proportion),
    Mission Control, app windows, show desktop, apps, previous or next Space.
  - *System:* Spotlight, Notification Center, Emoji & Symbols, lock screen, sleep display.
  - *Screenshots:* an area to a file or to the clipboard (the system's own ⇧⌘4 and ⌃⇧⌘4, so no screen recording
    permission), or the screenshot tools.
  - *Custom:* open an app, run a Shortcut, or press a keyboard shortcut.

  Spotlight, the Spaces and the screenshots press the system's own shortcuts as Keyboard Shortcuts has them now: one
  you moved is pressed where it is, one you turned off is reported instead. The edges can be set to volume,
  brightness or off; the top edge to window placement, app switcher, sound outputs, tabs or off.
- **One display, above the Dock.** A single island of dark Liquid Glass at the bottom centre, through which the desktop
  still shows, that changes shape for whatever comes next: the volume with the output it plays through, brightness in
  nits (a second fill in flame past the system's cap), the song with its cover over a slow lava lamp in the cover's
  colours, progress and skip count, window placement as a little screen with the chosen window lit (and an outline on
  the screen where the window will land), the switcher, and short notices. It appears in place out of a blur. It never takes focus or clicks. The keyboard's volume and brightness keys use it too. It is drawn at
  up to 120 Hz.
- **Haptics.** Ticks on the trackpad for steps, stops, ends, a finger arming the top edge and every action carried out.
  Three strengths.
- **Calibration.** About two minutes of guided gestures and ordinary use (slides, taps, flicks, double taps, pointer,
  typing) tune the thresholds to your hand. Edgewise replays the recording under your current settings and under the
  proposal, shows you the numbers, and offers the proposal only if it scores better.
- **One window.** A live drawing of your trackpad with your fingers on it: click a zone, or simply touch it on the
  trackpad, and its inspector slides in with the action, the zone's size in millimetres and a Try button. Calibrate and
  Settings are the window's two other modes. No menu bar icon: close the window and Edgewise keeps working in the
  background; open the app again to bring the window back.

| | |
|---|---|
| ![Gestures, light appearance](docs/images/window-light.jpg) | ![Calibration, the bottom taps step](docs/images/calibrate-dark.jpg) |
| ![Settings](docs/images/settings-light.jpg) | ![Song card](docs/images/hud-song-card.png) |
| ![Volume](docs/images/hud-volume.png) | ![Brightness boost](docs/images/hud-brightness-boost.png) |

![Window placement: the little screen in the island above the Dock with the top right quarter lit, the outline on the screen](docs/images/hud-window-placement.png)

The pictures are rendered off screen with invented data (`Edgewise --snapshot-ui=<folder>` and `--snapshot-hud=<folder>`).

## Requirements

- macOS 26 or later, Apple silicon, Xcode 26 command line tools (Swift 6.2) to build.
- A Force Touch trackpad. The built-in trackpads of recent MacBooks are what Edgewise is developed and tested on; the Magic
  Trackpad is untested.
- The brightness boost needs a built-in XDR panel (MacBook Pro 14-inch or 16-inch). Elsewhere brightness is shown in
  percent and the slide stops at the top of the normal range.

## Install from source

```bash
git clone https://github.com/tunatavsan/edgewise.git
cd edgewise
scripts/build.sh --install      # builds dist/Edgewise.app, installs it to ~/Applications and opens it
```

`scripts/build.sh` alone leaves `dist/Edgewise.app` without installing it. It signs with your Apple Development or
Developer ID identity if you have one, else ad hoc. A stable identity keeps the Accessibility permission across
rebuilds; an ad-hoc build loses it on every rebuild. `EDGEWISE_SIGN_IDENTITY=-` forces an ad-hoc signature (use it for a
build you hand to someone else: a development certificate carries your name and team ID).

Edgewise opens its window at launch and shows a Dock icon while the window is open. Closing the window leaves it
running in the background with no icon; open Edgewise again (Finder, Spotlight, Launchpad) to bring the window back.
When it starts at login it stays in the background.

### First run and permissions

Edgewise reads touches and drives haptics with no permission at all. It asks for **Accessibility** once, and works without it:

| Needs Accessibility | Works without it |
|---|---|
| The keyboard's volume and brightness keys handled by Edgewise (with its own display) | Slides on the left and right edges |
| Taking back the click macOS makes of a bottom-strip tap (tap to click) | The bottom strip's taps and flicks, but with tap to click on, macOS also clicks under the pointer |
| Actions that press a shortcut or reach into another app: keyboard shortcuts, Spotlight, Spaces, Emoji & Symbols, screenshots of an area, Notification Center, and the window actions except Hide app | Every other action in the library |
| The media-key fallback, for a player that does not take the system's media command | Media commands through the system's media controls |
| Window placement and tab switching on the top edge | App switching on the top edge |
| | Haptics, the display, calibration |

If you grant it later, Edgewise notices and installs what it was waiting for; no restart. Edgewise needs no other
permission.

## Uninstall

Quit Edgewise from its menu (turn off "Open at login" in General first if you turned it on), then:

```bash
rm -rf ~/Applications/Edgewise.app ~/Library/Logs/Edgewise "$HOME/Library/Application Support/Edgewise"
defaults delete com.tavsan.edgewise
tccutil reset Accessibility com.tavsan.edgewise
```

## How gestures are told apart

A trackpad edge is where the pointer, resting palms and typing hands live too, so each gesture has to be deliberately
shaped. One touch becomes at most one gesture; typing, a physical click, a second finger or a palm turn every candidate
down. The numbers below are the defaults (millimetres are for the 124.8 × 76.8 mm trackpad of a 14-inch MacBook Pro; the
shares scale with the pad). They come from the author's recordings and are what calibration adjusts.

| Gesture | Rule | Default |
|---|---|---|
| Any | No gesture starts this soon after a key press; a key pressed while a touch is down turns that touch down (a scrub or slide that already runs carries on) | 800 ms (1250 ms for edge slides, taps, flicks and corner taps in the outermost 1.5 % of the width, where typing palms land) |
| Any | Contact size above this is a palm or thumb | 1.2 (fingertips measure 0.3 to 0.95) |
| Edge slide | Must start in the outer band of the width | 10 % (about 12.5 mm) |
| Edge slide | Vertical travel that makes it a slide | 1.5 mm, within 600 ms of landing |
| Edge slide | Sideways drift allowed before it starts | 2 mm, and at most 0.8 of the vertical travel |
| Edge slide | A contact the driver calls a palm and shaped as an elongated oval needs this much travel | 8 mm (elongation 1.65 or more) |
| Edge slide | A click or a second finger this soon after it started undoes it | 150 ms |
| Edge slide | Starting further in than 5 mm or 10 mm from the edge needs more travel, and straighter | 2.5 mm / 4 mm |
| Bottom tap and flick | Land in, or start in, the bottom strip; a tap moves at most 2 mm, a flick at least 9 mm sideways, so movement tells them apart | 15 % of the height (about 11.5 mm), adjustable from 6 to 25 mm |
| Bottom tap | Shortest and stillest touch that counts | at most 250 ms and 2 mm of movement, one finger, no physical click |
| Bottom tap | Zones | thirds of the width; the middle one is adjustable (20 to 60 %) |
| Bottom tap | Second tap after one that acted | ignored for 300 ms |
| Bottom flick | Sideways travel | 9 to 40 mm (5 mm if done within 150 ms at 90 mm/s or more) |
| Bottom flick | Straightness | vertical movement at most 0.4 of the sideways travel and 8 mm |
| Bottom flick | Still moving when it lifts, which tells it from a pointer move that slows onto a target | 35 mm/s or more over the last 40 ms |
| Bottom flick | Takes at most | 550 ms; a second flick within 300 ms is ignored |
| Top edge | Lands in the top strip | 18 % of the height (about 14 mm) |
| Top edge | Rest before it arms (a light tick says so) | 200 ms moving less than 1 mm |
| Top edge, switching | Slide that begins it | 3 mm sideways, vertical at most 0.6 of it; an armed finger that has not begun after 800 ms was only resting |
| Top edge, switching | One step (one app or one tab) | 12 mm of sideways travel |
| Top edge, switching | Dropping this far below where it landed calls it off | 12 mm |
| Top edge, window placement | Begins | as soon as it arms (at the top of a side edge: on its first move that is not an edge slide); from then on the finger is followed anywhere on the pad |
| Top edge, window placement | The middle (fill, or back again) | within 4 mm of where it rested; back to the middle within 3 mm |
| Top edge, window placement | Directions | 8 sectors of 45°, kept 8° past a boundary; upward travel counts twice (the strip leaves little room above: 7 mm from its middle), so 2 mm up picks the top half |
| Top edge, window placement | Resting in the middle calls it off | 1.5 s after it armed, unless it pointed somewhere first |
| Top edge, window placement | The window's move | glides 0.5 s at 60 steps a second off the main thread (not under Reduce Motion) on a spring that passes the target by about 1.7 % of the way at 0.3 s and settles back, never past the screen's visible frame; a step slower than 40 ms jumps to the end |
| Top edge | A second finger stops the scrub (and an edge slide stops a scrub from starting, and the other way round): any other contact in the top half, or one in the lower half that moves; a thumb resting there does not | 3 mm of movement |
| Corner | Square zone | 14 mm; tap shaped like a bottom tap |
| Corner | Second tap within | 350 ms of the first one lifting |

In the author's recordings these defaults caught 39 of 42 deliberate edge slides while one of 77 taps, clicks, drags,
typing palms, resting thumbs and two-finger scrolls started a slide, and the bottom, top and corner gestures fired on
none of the recorded non-gestures except two clicking taps that landed in the bottom strip. The recordings are personal
and are not in the repository; `edgewise-lab replay` repeats the check on yours.

## Troubleshooting

All of these run the app's own binary:

```bash
EDGEWISE=~/Applications/Edgewise.app/Contents/MacOS/Edgewise
$EDGEWISE --release                    # frees a pointer a previous run left stuck
$EDGEWISE --devices                    # which trackpads, displays, outputs and private symbols Edgewise can see; changes nothing
$EDGEWISE --diagnose                   # why your recent touches did or did not become gestures
$EDGEWISE --selftest --seconds=10      # starts headless for 10 seconds and reports what it found
/usr/bin/log show --last 5m --info --predicate 'subsystem == "com.tavsan.edgewise" OR subsystem == "Edgewise"'
```

- **A gesture did not fire, or one fired by itself:** `--diagnose` names the reason for each recent touch ("typing",
  "palm", "short", "slow"); run a calibration from the main window.
- **A tap clicks what is under the pointer:** that needs Accessibility (see above).
- **No haptics:** `--devices` says whether the actuator can be created for the built-in trackpad.
- **Nothing happens after a macOS update:** `--devices` lists each private symbol Edgewise looks up and whether it resolved,
  and the main window's Overview page shows a plain-words problem if the touch records no longer look as expected. See
  [docs/PRIVATE-APIS.md](docs/PRIVATE-APIS.md).

## Privacy

Edgewise makes no network connections of its own and has no account, analytics or updater. The now-playing information
(title, artist, position, cover image) comes from the operating system on your Mac and is only drawn on screen. Edgewise
never reads what you type, only how long ago a key was pressed.

On disk, and only on your Mac:

- Settings: one JSON value in the preferences of `com.tavsan.edgewise`.
- `~/Library/Logs/Edgewise`: a log of recent touch decisions: positions, sizes and timings, never content.
- `~/Library/Application Support/Edgewise/Calibration`: the recording of each calibration you run, in the format
  `edgewise-lab` replays. Delete them at will.

## Private APIs

Edgewise reads the trackpad, drives its haptic engine, sets the brightness and reads what plays through private macOS
interfaces, as most trackpad tools do. A macOS update can change them. What is used, why, and how Edgewise degrades when one
goes missing is in [docs/PRIVATE-APIS.md](docs/PRIVATE-APIS.md). How the app is built is in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). The short version: `scripts/check.sh` must pass with zero warnings, gesture
changes come with replay numbers, and nothing may block the main thread.

## License

MIT, see [LICENSE](LICENSE).
