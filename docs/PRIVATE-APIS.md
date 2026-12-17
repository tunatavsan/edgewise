# Private interfaces

Edgewise cannot do its job with public API alone: macOS has no public way to read raw trackpad touches, to drive the trackpad's
haptic engine, to change the built-in display's brightness, or to read what another app is playing. This page lists every
private interface Edgewise uses, what it is for, what breaks if Apple changes it, and how Edgewise degrades. It is meant to be
checked against the code: every symbol below is looked up in the source, and `Edgewise --devices` prints which of them resolve
on your Mac.

Principles that apply to all of them:

- **Nothing is linked against a private framework.** Each is opened with `dlopen` and its symbols resolved with `dlsym` at run
  time, so a missing symbol is a line in a report, not a crash at launch. (`grep -rn "dlsym\|dlopen" Sources` lists them.)
- **Signatures are checked by use, not trusted.** Where a layout or a type matters (the touch record), the code checks it
  before acting and stops rather than acts on garbage.
- **A missing piece costs only the feature that needs it.** The table at the end says which.
- Anything that can be done with a public API is. Private interfaces are used for the four jobs above and for the few system actions in the table at the end (Dock
  gestures, locking the screen, the glass look, telling windows apart for window placement's restore), and nothing else.

## MultitouchSupport (raw touches and haptics)

`/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport`, resolved in
`Sources/Edgewise/Platform/Multitouch.swift`.

| Symbol | Required | Used for |
|---|---|---|
| `MTDeviceCreateList` | yes | The multitouch devices the framework knows |
| `MTRegisterContactFrameCallback`, `MTUnregisterContactFrameCallback` | yes | Receive a callback with the touch records of every frame (about 125 a second while fingers are down) |
| `MTDeviceStart`, `MTDeviceStop` | yes | Start and stop the device's frame stream |
| `MTDeviceGetFamilyID` | yes | Which kind of device (109 is the built-in trackpad on recent models) |
| `MTDeviceGetSensorSurfaceDimensions` | yes | The size of the sensor surface in hundredths of a millimetre, which turns normalised positions into millimetres |
| `MTDeviceGetDeviceID` | no | Match a framework device to its IOKit record exactly; without it, family and size are compared and a device that shares them with a virtual mirror is skipped |
| `MTActuatorCreateFromDeviceID`, `MTActuatorOpen`, `MTActuatorActuate`, `MTActuatorClose` | no (haptics only) | Play a waveform on the trackpad's haptic actuator |

The frame callback has the shape `(device, records, count, timestamp, frameNumber) -> Int32`. It has no context argument, so
the one active device is looked up in a lock-protected route.

### The 96-byte touch record

Each contact in a frame is a 96-byte record. Edgewise reads these offsets (`Sources/EdgewiseCore/Input/TouchRecord.swift`); the
layout was verified on macOS 27 (921 field checks against the author's recordings), and the live reader and the recording replay
share the same decoder:

| Offset | Type | Field |
|---|---|---|
| 0 | frame counter | written by the recorder, not used live |
| 8 | Double | timestamp, seconds |
| 16 | Int32 | contact identifier |
| 20 | Int32 | state: 1 to 2 hover, 3 touching down, 4 touching, 5 to 6 lifting, 7 gone |
| 24 | Int32 | the driver's guess at which finger it is (typing palms and thumbs come out as 7) |
| 32, 36 | Float, Float | x and y, normalised 0 to 1, y growing upwards |
| 48 | Float | contact size (fingertips about 0.3 to 0.95, palms above 1.2) |
| 60, 64 | Float, Float | major and minor axis of the contact ellipse (their ratio is the elongation that marks a palm) |

States 3 to 6 count as touching; hovering and gone contacts are dropped. A lifting contact never moves a position and
never starts a gesture.

### The haptic actuator

The AppKit haptic performer stays silent for an app that is never frontmost, which Edgewise mostly is (it works with its window closed), so Edgewise
drives the actuator directly. The framework spends an opened handle after one actuation, so each cue creates, opens,
actuates (`MTActuatorActuate(actuator, waveform, 0, 0, 0)`) and closes an actuator, on a private queue. Waveforms used:
1, 3 and 5 are soft bumps, 4 adds a short tone, 6 is the strongest tap. Steps are spaced at least 45 ms apart and at most
three cues wait in the queue.

### If it changes

- **A required symbol is missing:** Edgewise cannot read the trackpad. The input path reports "The multitouch framework is not
  available on this macOS", the main window shows it in plain words, and nothing acts on touches. The keyboard's keys, the
  window still works.
- **The record layout changes:** each record is checked (`TouchRecord.isPlausible`: a known state, finite numbers, positions
  within -0.1 to 1.1, a sane size, a contact count of 32 or fewer). An implausible frame is dropped and never passed on.
  After 8 implausible frames in a row the reader stops, logs the reason and the UI says "The trackpad's touch records no
  longer look as expected: macOS may have changed their layout." No gesture is recognised from bad data. One limit: the
  callback does not say how long its buffer is, so a record that shrank below 96 bytes would be read past its end before
  the check could reject it; a change of that kind needs a new release.
- **An actuator symbol is missing, or an actuation fails:** no haptics; everything else works. A failed actuation makes
  Edgewise look the trackpad up again on the next cue. `--devices` reports whether an actuator can be created without
  actuating.

## IOKit registry: trackpads and display luminance

These are public IOKit calls reading properties that are not documented.

- `AppleMultitouchDevice` services with the keys `Family ID`, `Sensor Surface Width`, `Sensor Surface Height`, `Transport`,
  `Multitouch ID` and `Product`. Used to choose the built-in trackpad (never a virtual mirror, which tools like Mos add),
  to size it, and to find the actuator. If a key is missing the framework's own answers are used.
- The display framebuffer `disp0`: `IOMFBBrightnessLevel` and `BLNitsCap`, 16.16 fixed point, give the panel's luminance and
  the most the system allows now. Edgewise divides the EDR headroom back out to get the luminance of ordinary white, which is
  what the HUD shows in nits. If they are missing (not an Apple silicon laptop, lid closed) the HUD shows percent.

## DisplayServices (brightness)

`/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices`, resolved in
`Sources/Edgewise/Levels/DisplayBrightness.swift`.

| Symbol | Used for |
|---|---|
| `DisplayServicesGetBrightness(display, &level)` | The built-in panel's brightness level, 0 to 1 |
| `DisplayServicesSetBrightness(display, level)` | Set it |
| `DisplayServicesCanChangeBrightness(display)` | Whether this display takes a change at all |

**If it changes:** brightness counts as not settable; the left edge's HUD shows "unavailable" and nothing is written. Volume
and the other gestures are unaffected. An external display is never touched.

## The XDR boost (public APIs, undocumented behaviour)

The boost uses only public calls, but it relies on behaviour Apple does not promise: a 1 x 1 pixel window that draws
extended dynamic range content makes macOS open the panel's HDR headroom, and `CGSetDisplayTransferByTable` then scales the
gamma table up so ordinary content uses it (white measured before the window opens, because opening it raises the backlight).
Safeguards: the table returns to normal when the boost is dropped and, because the display server restores gamma tables
of a process that exits, when Edgewise quits or crashes. The boost ends by itself when the screens sleep or lock, when the
thermal state reaches "serious", on battery below the configured percentage (20 by default), or when the table no longer
looks like Edgewise's own. It does not start when another app (for example, BetterDisplay's XDR mode) already holds the table
above 1; the HUD says "In use". **If it changes:** the boost is refused (with a pause, then tried again later) and the
brightness range stops at the top of the normal range.

## CoreDock and the login framework (system actions)

Resolved in `Sources/Edgewise/Platform/SystemActions.swift`.

| Symbol | Library | Used for |
|---|---|---|
| `CoreDockSendNotification(name, 0)` | `ApplicationServices` | Mission Control (`com.apple.expose.awake`), App windows (`com.apple.expose.front.awake`), Show desktop (`com.apple.showdesktop.awake`), Apps (`com.apple.launchpad.toggle`) |
| `SACLockScreenImmediate()` | `login.framework` | Lock screen |

No permission is needed for either. **If one changes:** without `CoreDockSendNotification`, Mission Control and Apps open
their apps from `/System/Applications` instead, and App windows and Show desktop report "Not available on this macOS" on
the HUD. Without `SACLockScreenImmediate`, the lock action runs `pmset displaysleepnow`, which locks if your Mac asks for a
password after the display sleeps. The route for each action is chosen without performing it, so `--devices` can say what
would happen.

## The window number of an Accessibility element (window placement)

Resolved in `Sources/Edgewise/Platform/WindowPlacer.swift`, from `ApplicationServices` (the symbol lives in HIServices).

| Symbol | Used for |
|---|---|
| `_AXUIElementGetWindow(element, &windowNumber)` | The window number (`CGWindowID`) of the window in front, which names that window for as long as it exists |

Window placement remembers, for each of the last 32 windows it placed, the frame the window had before, so holding
still on a window Edgewise filled puts it back. The window number tells those windows apart. Only Accessibility elements are passed in; the
answer is a number and is compared, never used to act on a window. `Edgewise --window` says whether it resolves.

**If it changes:** windows are told apart by their Accessibility element instead (process ID plus `CFEqual`, which
holds for as long as the app keeps the same element for the window). Restore works as before for nearly every app; an
app that hands out a new element for the same window loses its restore (the middle centres it instead), nothing else.

## MediaRemote (now playing and media commands)

`/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote`. Since macOS 15.4 a process that is not signed by
Apple gets nothing back from the "get now playing" calls; an Apple platform binary still does, and sending commands is
unrestricted. Edgewise therefore reads through `/usr/bin/perl` (see [ARCHITECTURE.md](ARCHITECTURE.md)) and sends commands
through the same helper, with fallbacks. The declarations follow WebKit's BSD-licensed `MediaRemoteSPI.h`; no third-party
code is copied.

Functions, looked up in `Sources/EdgewiseNowPlaying/EdgewiseNowPlaying.c` (and
`MRMediaRemoteSendCommand` also in `Sources/Edgewise/Media/SystemMediaKey.swift`):

| Symbol | Used for |
|---|---|
| `MRMediaRemoteRegisterForNowPlayingNotifications` | Receive change notifications |
| `MRMediaRemoteGetNowPlayingInfo` | Title, artist, album, duration, elapsed time and its timestamp, rate, artwork bytes, ad flag |
| `MRMediaRemoteGetNowPlayingApplicationIsPlaying` | Playing or paused |
| `MRMediaRemoteGetNowPlayingClient`, `MRNowPlayingClientGetBundleIdentifier` | Which app plays |
| `MRMediaRemoteSendCommand(command, options)` | Send a command to the system's now-playing app |
| `MRMediaRemoteSendCommandToApp`, `MRMediaRemoteGetLocalOrigin` | Send a command addressed to the playing app and get an answer (some players, Spotify among them, turn a seek away now and then; a seek is tried once more) |

Notification and option names (`kMRMediaRemoteNowPlayingInfoDidChangeNotification`, `...ApplicationDidChangeNotification`,
`...ApplicationIsPlayingDidChangeNotification`, `...PlaybackStateDidChangeNotification`, the info keys such as
`kMRMediaRemoteNowPlayingInfoTitle`, and the options `kMRMediaRemoteOptionSkipInterval` and
`kMRMediaRemoteOptionPlaybackPosition`) are read from the framework's exported constants, with their own spelling as the
fallback.

Command numbers (WebKit's `MediaRemoteSPI.h` order):

| Number | Command |
|---|---|
| 0 | Play |
| 1 | Pause |
| 2 | Toggle play or pause |
| 4 | Next track |
| 5 | Previous track |
| 17 | Skip forward by `kMRMediaRemoteOptionSkipInterval` seconds |
| 18 | Skip backward by the same |
| 24 | Seek to `kMRMediaRemoteOptionPlaybackPosition` seconds |

A skip of N seconds is a seek (24) to the estimated position plus N whenever the position and duration are known, because
Chromium and Firefox accept only that; 17 and 18 are used for live streams and when no position is known.

**If it changes:**

- **Reading breaks** (a symbol is missing, or Apple's check starts rejecting even the perl route): no song card, no running
  total for skips and no position-based skipping (the skip falls back to 17 or 18). The helper's health shows in the UI
  as "media reader" not running; it is restarted with a back-off of 0.5 s up to 30 s.
- **Sending breaks in the helper:** the command is answered "MediaRemote is missing" or times out after 2 s, and Edgewise
  sends it from its own process through `MRMediaRemoteSendCommand`. If that fails too, track commands go out as the
  keyboard's own media keys (`NX_KEYTYPE_PLAY` 16, `NEXT` 17, `PREVIOUS` 18 as system-defined events), and only when a
  known player is open or a browser is making sound, so macOS does not launch Music by mistake. A skip by interval
  has the app's own MediaRemote call as its last resort, and a position seek has no fallback at all (the HUD says
  "Couldn't reach the player").

## The HUD's glass (AppKit and Core Animation)

The HUD is the system's public Liquid Glass (SwiftUI `glassEffect`, `Glass.regular` tinted black), drawn in a borderless
panel that never becomes key. One private piece makes it look as designed; it does not change what the glass is.

**The active look in a window that is never key.** `Sources/Edgewise/HUD/HUDController.swift`, `HUDPanel`. AppKit draws
Liquid Glass in its inactive look (paler and greyer) in any window it does not think is active, and the HUD's panel must
never become key, or it would take focus from the app in front. Measured off screen on macOS 26 (the glass's
`glassBackground` filter values, regular style, a panel that was never shown): in a plain panel the glass draws
`inputBlurOpacity0` 0.55, `inputFaceColorMatrixBlack` 0.08 and its vibrancy layer at opacity 0; when the window answers
`_hasActiveAppearance` with true it draws 0.3, 0.125 and opacity 1, the same as in a key window. `HUDPanel` therefore
declares two Objective-C methods of AppKit's own names, `_hasActiveAppearance` and `_hasActiveAppearanceIgnoringKeyFocus`,
both returning true. Nothing is called or set through private API: these are only answers AppKit asks for. The public
alternatives were tried and change nothing: `NSGlassEffectView` has no such property in the 26.5 SDK, and SwiftUI's
`controlActiveState` environment does not reach the glass. `_hasKeyAppearance` alone does not change it either.

**If it changes:** nothing but looks. If AppKit stops asking the window, the glass draws its inactive look (paler, greyer)
and everything else stays. With Reduce Transparency on, the HUD draws an opaque graphite plate and does not use it.

Earlier versions also put a blur of the desktop under the glass (a `CABackdropLayer` with `CAFilter`s); the island uses the
system's glass alone, so that is gone.

## Other undocumented but public surfaces

- `com.apple.screenIsUnlocked`, a distributed notification, together with the wake and session notifications: the cue to
  register the trackpad again.
- The `Clicking` preference of `com.apple.AppleMultitouchTrackpad` and
  `com.apple.driver.AppleBluetoothMultitouch.trackpad`: whether tap to click is on, so a bottom-strip tap's click is taken
  back only when macOS makes one. If neither can be read, Edgewise assumes it is on, which only means a harmless extra check.
- The `EnableTiledWindowMargins` and `TiledWindowSpacing` preferences of `com.apple.WindowManager` ("Tiled windows have
  margins" in Desktop & Dock): read before each placement so Edgewise keeps the same gap as macOS's own tiling (8 points
  when the spacing is not set, measured by others against the system's Fill on macOS 26). Never written. If they cannot
  be read, windows are placed without margins.
- The `AppleSymbolicHotKeys` preference of `com.apple.symbolichotkeys` (Keyboard Shortcuts): read before Spotlight,
  previous or next Space and the area screenshots, so Edgewise presses each shortcut where the user has it (entries
  64, 79, 81, 30 and 31; each value is the character, the key code and the modifier bits) and reports one that is
  turned off instead of pressing it. Never written. If it cannot be read, or an entry is missing (the list holds only
  shortcuts that were ever changed), the standard keys are pressed: ⌘Space, ⌃←, ⌃→, ⇧⌘4, ⌃⇧⌘4.
- The menu bar clock as an Accessibility element: a menu extra with the identifier `com.apple.menuextra.clock`, found
  in the extras menu bar of `com.apple.MenuBarAgent` (seen on macOS 27) or of `com.apple.controlcenter` (where earlier
  systems keep it; also looked in `com.apple.systemuiserver`), and pressed
  through the public Accessibility API to open Notification Center, which has no public way in. It is found by its
  identifier only, never by position or title. If it is not there, the action says "No clock in the menu bar".
- The `AXFullScreen` window attribute, which has no constant in the headers: read by window placement, and turned
  over by the full screen action.
- Hardware-level media key events (`NSEvent` subtype 8, key codes 0 to 3 and 7) in the tap that serves the keyboard's volume
  and brightness keys. The tap needs Accessibility; a key Edgewise does not serve passes to the system untouched.

## Summary of what degrades

| If this goes away | You lose | Everything else |
|---|---|---|
| MultitouchSupport (required symbols or record layout) | All gestures | The window, keyboard keys with Edgewise's display |
| MultitouchSupport actuator | Haptics | Gestures |
| DisplayServices | Brightness by slide or key | Volume, media, top edge, corners |
| IOKit luminance keys | Nits in the HUD (percent is shown) and the brightness stops in nits | Brightness itself |
| The XDR boost's assumptions | Brightness above the normal range | Normal brightness |
| CoreDock | App windows, Show desktop (Mission Control and Apps open their apps) | Everything else |
| `SACLockScreenImmediate` | Instant lock (falls back to display sleep) | Everything else |
| `_AXUIElementGetWindow` | Nothing visible (windows are told apart by their element) | Window placement and restore |
| The clock's identifier `com.apple.menuextra.clock` | The Notification Center action | Everything else |
| The `com.apple.symbolichotkeys` list's layout | Shortcuts the user moved (the standard keys are pressed) | Everything else |
| MediaRemote reading | Song card, position-based skips | Play, pause, next, previous, skip by interval, through the fallbacks |
| MediaRemote sending | Direct commands (falls back to media keys for track commands) | Reading, everything else |
| AppKit asking the window for its active look | The HUD glass's active look (it turns paler) | The HUD |

If something here stops working after a macOS update, run `Edgewise --devices` and open an issue with its output (it contains
no personal data) and your macOS version.
