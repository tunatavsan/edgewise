# Edgewise interface design

Edgewise has one window and no menu bar item. Everything it does happens on the trackpad, so the window is built
around a drawing of the trackpad: you point at a part of the glass and set what that part does. This document is the
design system behind `Sources/Edgewise/UI/`. The HUD (`Sources/Edgewise/HUD/`) has its own look, described in
[The HUD](#the-hud); it shares the window's motion table.

## The idea

**The trackpad is a precision instrument on a studio backdrop.** The window is a graphite canvas with a soft light
falling on the middle of it. On that canvas sits the trackpad, drawn at its real proportions: an aluminium chamfer, a
glass surface with a faint grain, and the gesture zones cut into the glass as fine grooves, each carrying an etched
glyph and label. Nothing is coloured until it means something. A zone lights up in its category colour only when you
hover over it, select it, touch it on the real trackpad, or when calibration asks you to aim at it. Fingers on the real
trackpad show up on the drawing at the screen's rate as soft lenses of light with short trails.

The rest of the window stays native and quiet: a standard unified toolbar, Liquid Glass for the inspector panel, a
grouped form for Settings. The trackpad drawing is the only expressive object; everything around it is there to serve
it.

## Window and lifecycle

- One `NSWindow`: titled, closable, miniaturizable, resizable, full-size content. The traffic lights are drawn by the
  system in their usual place. Default size 1120 × 760, minimum 900 × 620, and the frame is remembered under the
  autosave name `EdgewiseWindow`.
- The unified toolbar holds a centred segmented control (**Gestures · Calibrate · Settings**, also ⌘1–3 in the View
  menu) and the master on/off switch on the trailing side. While calibration runs or analyses, the other modes and
  the switch are disabled.
- Edgewise opens its window at launch, unless macOS started it at login. Opening it again (Dock, Finder, Spotlight)
  brings the window back. While the window is open Edgewise is a regular app with a Dock icon and a menu bar (About,
  Settings… ⌘,, Hide, Quit ⌘Q, Edit, View, Window). When the window closes, Edgewise becomes an accessory again and
  keeps working in the background. Closing the window also cancels a calibration that is in progress.
- About opens Settings scrolled to its About section; there is no separate About panel.

## Modes

### Gestures

The trackpad fills the centre of the window, as large as the window allows and at most 780 pt wide.

- **Zones.** These are: the left and right edges (sliding controls), the top strip (app or tab switcher), the two top
  corners (double-tap), and the bottom strip. The edges run down to the strip's top.
- **One bottom strip, two gestures.** The strip is one place on the glass with two ways to use it, and the drawing
  says so without a word of explanation:
  - its thirds are the three taps (Back 10 s · Play/Pause · Forward 10 s), each with its glyph and word;
  - at its two ends sit the flick's marks, a chevron pointing the way the finger goes beside the action's glyph
    (‹⏮ on the left, ⏭› on the right).

  A tap and a flick differ only by movement: a tap stays within 2 mm, a flick moves 9 mm or more sideways. There is no
  separate flick band and no flick height; the strip has one height grip. When the flick is selected or targeted, the
  whole strip lights in its colour; when a cell is selected, only that third does. The inspector of each links to the
  other ("Also in this strip"), so the two never feel like separate places.
- **Selecting a zone.** Click it, or use it on the real trackpad while the window is in front. Clicking a third of the
  strip selects its tap; clicking either flick mark selects the flick. On the trackpad: a slide claimed on an edge, a
  tap of 2 mm or less in a cell or corner, a touch in the strip that moves 9 mm or more sideways for the flick.
  Selection happens when the gesture completes, not on touch-down, so resting a hand on the trackpad never changes
  the selection. While a finger in the strip moves sideways, its light spreads from the cell to the whole strip after
  4 mm, so the drawing answers before the flick is done.
- **Inspector.** When a zone is selected, a 348 pt Liquid Glass panel slides in from the right. Top to bottom it
  shows:
  - a header with the zone's glyph, name and gesture, and a close button;
  - a small looping illustration of the gesture on a miniature trackpad;
  - what the zone does: large tiles for the edges and the top strip, a row with a **Change** button for taps, flicks
    and corners;
  - how the gesture feels: sensitivity, rest time, step length, double-tap time;
  - the zone's size in millimetres.

  Size sliders and the grips on the large trackpad move the same value, and the drawing follows while you drag. The
  footer has a **Try** button that runs the action, or shows the level for an edge.
- **Action grid.** **Change** swaps the inspector's body for a grid of large tiles grouped by kind: Media, Sound &
  light, Windows & spaces, Apps & shortcuts, Keys. It also offers "Do nothing". Choosing a tile applies it and returns
  to the inspector. Esc goes back one step: from the grid to the inspector, then from the inspector to nothing
  selected.
- **Live strip.** Under the trackpad, laid out to match it: the left edge's level under the left edge (brightness in
  nits), now playing in the middle (small artwork, title, artist), the right edge's level under the right edge. When
  something is wrong, one banner sits above the strip with the button that fixes it.

### Calibrate

This mode is immersive. While a run is in progress, the window has nothing else in it.

- **Before starting:** a heading, the expected length, the trackpad, the step plan (glyph, name, number of tries or
  seconds), and **Start Calibration**.
- **Running:**
  - A step track: one bar per step that fills as attempts come in, coloured in the step's category.
  - A 28 pt instruction with a single hint line under it.
  - The large trackpad with the target zone lit in its colour, its grooves bright and a bloom breathing over them.
    The target is one light: when it moves on, it glides to the next zone, so the eye follows it there.
  - Attempt chips: green for a hit, amber for a miss, red for a mistake. The latest one is also explained in words.
  - A counter ("Tap 5 of 9"), or a countdown ring for the timed steps.
  - For the typing step, a sentence to type that turns solid as you type it correctly.
  - **Redo Step**, **Skip Step** and **Cancel**. Esc also cancels.
- **Result:** a before → after table of hits and mistakes, with the difference in a small green or red badge, and the
  settings that would change. **Discard** and **Apply Settings** sit in a bar pinned to the bottom of the window. When
  the suggestion does no better, the screen says so and offers only **Done**.

### Settings

This mode is a native grouped `Form`, 580 pt wide and centred in the window. Its sections are General, Feedback,
Display, Keys, Edges, Media, Advanced and About. Every field of `EdgewiseCore.Settings` can be changed either here or
in the inspector, with three exceptions that are deliberate:

- The thirty-odd gesture thresholds are tuned by Calibrate, not by hand. Only the edge width is shown, as the edge
  zone's size in the inspector. Advanced has **Reset…** to put them back to their defaults.
- `media.skipChoices` is a constant list, not a user setting.
- `appearance.position` is not shown: the edge-mapped HUD puts every part at its own edge and does not read it.

## Tokens

All tokens live in `UI/Theme/Theme.swift`.

| Kind | Values |
|---|---|
| Spacing (8 pt grid) | 4, 8, 12, 16, 24, 32, 48, 64 |
| Radii | chip 6, control 8, tile 12, card 16, panel 24; the trackpad uses its physical 5.5 mm corner |
| Type (SF Pro) | instruction 28 semibold · display 24 semibold · title 17 semibold · body 13 · label 12 medium · caption 11 · readouts in tabular digits |
| Canvas | light `#E8E9EC` → spotlight `#F7F7F9`; dark `#131416` → spotlight `#23252A` |
| Structure | raised fills, hairlines and tracks as black or white at 4–12 % alpha, 1.6–3.5× stronger under Increase Contrast |

Colour is reserved for meaning. Each action belongs to a category, and the category colour is used for that action's
zone light, glyph, tile and finger glow:

| Category | Light | Dark | Used for |
|---|---|---|---|
| Sound | `#0A6CDB` | `#4DA3FF` | volume, mute |
| Light | `#C27C00` | `#FFC247` | brightness |
| Media | `#D4245A` | `#FF5F8C` | play, skip, previous, next |
| Switching | `#078C80` | `#38D6C4` | app switcher, Mission Control, desktop, Launchpad |
| System | `#5A46DF` | `#A392FF` | apps, shortcuts, keys, screenshot, lock |

Status colours (positive, caution, critical) are used only for health, attempt chips and result badges. The brand's
ember from the app icon is left out of the interface on purpose, so it never competes with the category colours.

## Materials and depth

- **Liquid Glass** (`glassEffect`, regular, optionally tinted or interactive) is used only for the inspector, which
  floats over the canvas. Controls in the toolbar get the system's glass by themselves. Under Reduce Transparency the
  system glass turns opaque on its own.
- The trackpad is drawn in a `Canvas`, from back to front:
  1. a chamfer gradient;
  2. a glass gradient;
  3. deterministic grain;
  4. a top sheen;
  5. an inner shade and an inner light line;
  6. zone light;
  7. engraving (a dark groove with light caught on its lower lip);
  8. the outline of the emphasised zone, as a soft bloom with a fine line inside it;
  9. calibration's target light;
  10. live fingers;
  11. etched marks, last.

  Steps 6 and 8 are drawn per zone (`ZoneGlow`), and the marks per zone (`ZoneMark`), so each zone's emphasis moves
  on its own. Two shadows ground the slab on the canvas. Increase Contrast switches it to a firmer ink set.
- **A finger never hides a label.** The marks sit above the fingers, and each glyph and word carries a halo in the
  glass's own colour, so a word under a finger stays legible against the glow. The finger itself is a lens: a
  translucent core that brightens the glass rather than covering it.
- Live fingers are Core Animation layers driven by a display link at the screen's rate (80–120 Hz), separate from
  SwiftUI and never animated by it. Each finger is a radial lens and halo with a short fading trail. A finger is white
  on dark and graphite on light, and takes the zone's colour once a gesture claims it.

## Motion

Motion explains where things come from and where they go. Every state change has a deliberate motion, and every
motion is a spring from one table (`UI/Theme/Motion.swift`), tuned per kind of change. Springs carry their velocity,
so a change that is interrupted turns smoothly toward the new target; nothing waits for a previous animation to end.
Functional UI does not bounce: every spring is critically damped or nearly so, except `pop`, which is feedback.

| Curve | Response | Damping | Arrives\* | For |
|---|---|---|---|---|
| `hover` | 0.18 s | 1.0 | 195 ms | the pointer over a zone, a tile or a grip; captions |
| `select` | 0.30 s | 0.90 | 245 ms | a zone's light and mark turning to its hue; grips arriving; tiles chosen |
| `panel` | 0.44 s | 0.88 | 340 ms | the inspector sliding in and out while the trackpad makes room; the health banner |
| `swap` | 0.32 s | 1.0 | 340 ms | one content replacing another in place: inspector pages, instructions, song, badges |
| `push` | 0.36 s | 0.92 | 315 ms | the inspector going into the action grid and back, sideways |
| `mode` | 0.42 s | 1.0 | 445 ms | switching Gestures, Calibrate and Settings; calibration's phases |
| `target` | 0.50 s | 0.86 | 365 ms | calibration's target gliding to the next zone |
| `level` | 0.24 s | 1.0 | 255 ms | numbers and bars that follow a value: live levels, counters, step bars |
| `pop` | 0.30 s | 0.72 | 320 ms | something small landing: an attempt chip, a checkmark, a grip (about 4 % overshoot) |
| `reveal` | 0.46 s | 0.95 | 435 ms | the result rows coming in, 40 ms apart |

\* Arrives: from then on the change stays within 1 % of where it is going.

What moves, and how:

- **Zones.** Hover, selection and calibration's target each have their own curve, and each zone moves on its own, so
  a zone left halfway fades from where it was. Changing the selection fades the old zone's light and mark out on
  `select` while the new one comes up; its grips grow from their own places on the boundary on `pop`.
- **Inspector.** Selecting a zone from nothing slides the panel in from the right on `panel` while the trackpad
  makes room and the backdrop's spotlight follows it. Closing reverses it. Switching zones keeps the panel where it is
  and swaps its page on `swap`: the old page rises slightly and fades, the new one rises into place. **Change**
  pushes the action grid in from the right on `push`; choosing or going back pushes the list in from the left. A
  chosen tile's checkmark pops.
- **Modes.** The old mode fades out quickly; the new one settles in from 12 pt below at 98.8 % scale on `mode`.
- **Live strip.** Levels roll their digits (`numericText`) on `level`; the level's badge glyph replaces itself. A new
  song swaps its words on `swap` and crossfades its artwork. The health banner arrives from above on `panel`.
- **Calibration.** A step's bar fills on `level`. The instruction swaps on `swap` as the target changes. The target
  light glides to the next zone on `target`, changing hue on the way. A new attempt chip pops in from a third of its
  size on `pop`; the counter rolls its number; the countdown counts down with rolling digits, and its ring runs
  linearly because it is a clock. The result rows reveal one after another on `reveal`.
- **Live fingers** are not SwiftUI animations. They run on a display link at the screen's rate: a finger appears in
  0.1 s and fades over 0.28 s with a 0.14 s trail; a zone's light rises in 0.06 s and fades over 0.35 s. These are
  linear in time, as light is.
- **Loops.** The gesture illustrations and the target's bloom are loops, not changes, and use an even ease in and
  out.
- **Reduce Motion.** Every movement becomes a 0.16 s crossfade (`Motion.Curve.animation(reduceMotion:)`, and the
  `swap`, `settle`, `pop` and `push` transitions keep only their fade). The trackpad takes its new size at once
  while the inspector fades in, the illustrations and the breathing show one still frame, and digits fade instead of
  rolling.
  Live fingers still follow the hand, because they are the hand.

## The HUD

The HUD is what Edgewise shows on screen while it works. Each part belongs to the edge it is controlled from and appears
there, so the eye finds it where the finger is: the volume on the right edge, brightness on the left, the song card above
the Dock, window placement and the switcher under the notch, toasts in the corner of a double tap. Parts are independent:
several can be up at once, each comes and goes on its own. Sizes and places are in `HUD/HUDLayout.swift` and follow the
approved mockup (drawn on a 1512 × 982 pt screen).

| Part | Where | What it shows |
|---|---|---|
| Volume | a 58 × 250 pt capsule 12 pt in from the right edge, centred | the fill rising from the bottom; the speaker glyph at the top following the level and mute. A glass tag beside it rides with the fill's tip: the number and the output (its kind's glyph and name, "AirPods Pro"). A new output swaps in. A headphone limit is a line across the track. Muted dims the fill and the tag says Muted |
| Brightness | the same capsule on the left edge | the tag shows nits (percent when unknown). With the XDR boost the track rescales: the system's cap becomes a line at 72 %, the fill above it turns gold, the tag gets a gold dot, an XDR badge, and "max …" when the panel is held below its peak. A reason the boost will not come on ("Battery low") shows in the tag |
| Pull past a wall | either capsule | the capsule stretches toward the wall like rubber (up to 26 pt, 5 pt thinner) and springs back with one ring when let go |
| Song card | 470 × 112 pt, centred, 15 pt above the Dock (or a replacement dock seen at the bottom) | cover with the playing app's icon, title, artist, a thin progress line with elapsed and remaining time, the play state. Live streams leave out the line |
| Skip chip | beside the card, on the tap's side | "+10 s", counting on with each tap (+20, +30) and bouncing; a ghost mark on the line shows where playback is going while the line glides there |
| Next and previous | the card | cover and words slide the way the finger went; a song that changes by itself rises in place |
| Window placement | a 316 × 84 pt strip 7 pt under the menu bar or the notch | three slots (left half, fill, right half) as mini layouts, the highlight gliding under the finger, the layout's name below. On the screen itself a rounded preview glides to where the window will land, leaning toward the next layout as the finger heads there. Committed: the preview fades as the window moves and the strip goes up. Cancelled: everything retracts. A failure ("No window to place") replaces the name, in amber, with no preview, for 1.6 s |
| Switcher | the same strip | apps by icon, tabs by initial, sound outputs by glyph; more than nine scroll so the highlight stays in view; the pick pops as the finger lifts |
| Toast | in the top corner of a double tap; otherwise above the Dock (above the card when one is up) | a glyph and a word ("Muted"); a failure dims the word and adds the reason in amber. It pops out of its corner and leaves by shrinking back into it |

Nothing playing, and a command the player refused, are toasts above the Dock, not cards. `AppearanceSettings.position`
is no longer read (every part has its edge); it stays in the settings so saved files decode.

### Material

Dark, frosted Liquid Glass: the desktop behind reads only as colour, never as shapes, with the glass's fine bright rim and
its specular line along the top.

- **Live.** Each surface is the system's Liquid Glass, SwiftUI `glassEffect(.regular.tint(.black.opacity(0.6)))` cut to
  the surface's shape (a capsule, or a continuous rounded rectangle: card 30 pt, strip 28 pt). Measured off screen, it
  is the same glass as `NSGlassEffectView` in the regular style: its `glassBackground` filter carries the same 77 values
  at the card's size. The darkness comes from the glass's own tint, never from an opaque slab behind it (which makes
  glass dead and flat). The default look adds an even blur of the desktop under the glass (`FrostLayer`, 24 pt, a little
  more saturation), so what the glass bends is already only colour.
- **Rim.** Drawn over every surface, as in the mockup: a 0.6 pt hairline of white at 17 %, a 1 pt specular crescent
  along the top inner edge (white 26 %), a fainter one along the bottom (8 %), and a soft sheen from the top (white 13 %
  fading by 58 %). Increase Contrast makes the hairline 1 pt at 42 %.
- **Shadow.** 0 18 44 black 42 % and 0 3 10 black 28 %, drawn only outside the outline so the glass still sees the
  desktop under it. The overlay window itself has no shadow (a borderless window's shadow follows its rectangle).
- **A window that is never key.** The HUD's panel never becomes key or main, so it never takes focus; but AppKit draws
  glass in a window that is not active in its inactive look, paler and greyer (in the regular glass, blur opacity 0.55
  instead of 0.3 and no vibrancy layer). The panel answers AppKit's `_hasActiveAppearance` and
  `_hasActiveAppearanceIgnoringKeyFocus` with true, which gives the glass its active look; nothing else was found that
  does (see `PRIVATE-APIS.md`).
- **Looks** (Settings, Glass): *Frosted* (stored as `dock`, the default): tint 60 % and the extra frost. *Smoke*
  (`lens`): tint 60 %, the system's frost only. *Light* (`clear`): tint 32 %. The stored names are the earlier looks',
  kept so saved settings still decode.
- **Reduce Transparency.** An opaque graphite plate (#272727 to #181818 from the top) with the same rim and shadow: the
  shapes and type stay; only the see-through goes.

### Motion

The HUD moves on its own springs from the same table (`UI/Theme/Motion.swift`), run by its display link rather than by
SwiftUI animations: every part enters from its own edge and leaves toward it, and nothing travels under Reduce Motion
(every change is the 0.16 s crossfade).

| Curve | Response | Damping | Arrives\* | Overshoot | For |
|---|---|---|---|---|---|
| `edgeIn` | 0.42 s | 0.80 | 425 ms | 1.5 % | a level capsule sliding in from its edge (90 pt out; its tag from 126 pt, fading in) |
| `out` | 0.34 s | 1.0 | 360 ms | none | anything leaving toward its edge; nothing bounces on its way out |
| `cardRise` | 0.50 s | 0.80 | 510 ms | 1.5 % | the card rising 150 pt from just above the Dock, growing from 90 % |
| `chipPop` | 0.30 s | 0.62 | 305 ms | 8 % | small feedback popping out: the skip chip, the XDR badge, a toast, the play state, the switcher's pick |
| `glide` | 0.45 s | 0.90 | 370 ms | 0.2 % | a mark gliding where it goes: the progress line after a skip, the strip's highlight, the boost rescaling the track |
| `stripDrop` | 0.44 s | 0.82 | 425 ms | 1.1 % | the top strip dropping 70 pt from under the notch, grown from 55 % × 30 % |
| `windowMove` | 0.50 s | 0.86 | 365 ms | 0.5 % | the window placement preview gliding between layouts |
| `release` | 0.34 s | 0.55 | 470 ms | 13 % | a rubber pull let go, back with one ring |

The shared transitions stay the window's: content replaced in place uses `swap` (an output's name, the strip's label, a
song that changed by itself), next and previous use `push` sideways (staggered so two titles never read over each
other), small things land with `PopEffect`, a late cover replaces the placeholder on `hover` (180 ms, never a slow fade),
and numbers roll with `ContentTransition.digits` on `level`.

**Live values follow the finger at the display's rate with no spring:** the fill, the tag riding with it and the pull
are drawn where the engine says, which already smooths them. A pull that drops by more than 12 % at once (the finger let
go) springs back on `release`.

**120 Hz.** While anything moves, `NSScreen.displayLink` (on the main thread, at the screen's rate, asking for 80 to 120
Hz) draws each frame for the moment it reaches the screen (`targetTimestamp`); it pauses as soon as nothing moves, and a
one-shot timer wakes the HUD for the next deadline. Every motion is a `MotionTrack`, a spring as a function of time, so
an interrupted change turns from where it is with the speed it has. To check the rate on a ProMotion screen:

    defaults write com.tavsan.edgewise hud.frameLog -bool true
    log stream --predicate 'subsystem == "com.tavsan.edgewise" && category == "hud"'

One line per motion when it settles: `card rise: 61 frames, median 8.3 ms, worst 16.7 ms`. Read at launch.

**Idle.** With nothing on screen the overlay is ordered out, and there is no display link, no timer and nothing for
SwiftUI to update. A level tick changes only that level's view (`HUDStage` has one observed property per part).

**Covers come with the card.** A card's cover is decoded off the main thread as its update arrives (a 240 px thumbnail,
kept by artwork for twelve songs), and the card comes up with it in the same frame; it waits at most 0.25 s, after which
it rises with the placeholder and the cover replaces it as soon as it is ready. The placeholder is only for a song with no
artwork at all.

### Preview

Settings, Display, **Preview** plays every part live on screen with invented data in one 13 s sequence
(`UI/Settings/HUDPreview.swift`): the volume slides in and follows a finger and changes to AirPods; brightness climbs to
the wall, is pulled past it and the XDR boost snaps in; a song card rises and two skip taps count to +20 s; the strip drops
and its preview glides to the left half; two corner toasts. Only the HUD is shown; no level, song or window changes.
`--snapshot-hud` renders the same sequence at five moments (`preview-*.png`).

## Copy

Sentence case. Verbs on buttons ("Start Calibration", "Apply Settings", "Grant Access…"). Each control gets at most
one line of explanation, and the line says what the user will notice, not how it works. Units are always written
out: mm, ms, s, %, nits.

## Snapshots

`Edgewise --snapshot-ui=<folder>` renders every mode and state in light and dark, offscreen and with invented data
(`UI/Preview/`), and never opens a window on screen. Liquid Glass and the toolbar cannot be captured offscreen, so
`isSnapshot` swaps in flat stand-ins: a pane for the glass, and a plain title bar with the traffic lights, mode
control and switch where macOS puts them. The app icon comes from `docs/icon/edgewise.png` when no app bundle is
present.

It also renders **filmstrips** (`filmstrip-*.png`) so a motion's timing can be judged without a screen: eight frames
from the start of a change until its slowest curve has arrived, with the time and the first curve's progress under
each frame. A frame is drawn by putting a `MotionFrame` (the scene and the time) into the environment; the views
that take part draw themselves where the same springs put them at that moment, with the same modifiers the app
animates. Rolling digits are drawn by hand in a frame, because SwiftUI's own roll cannot be stopped at a time.

| Filmstrip | What to notice |
|---|---|
| `inspector-open` | the panel slides in from the right as the trackpad makes room; the strip's cell and grip come up with it |
| `zone-select` | the right edge's light fades as the whole strip lights; the panel stays and its page swaps |
| `mode-switch` | Gestures fades out quickly; Calibrate settles in from just below |
| `calibration-step` | a tap lands: the chip pops, the counter rolls, the instruction swaps, the target glides one cell right |
| `attempt-chip` | close-up of the chip growing from a third of its size, past its size by about 4 %, and settling |

`Edgewise --snapshot-hud=<folder>` does the same for the HUD: every state of every part as a whole 1512 × 982 pt screen at
2×, over a desktop drawn like the mockup's (a bright wallpaper, a light window, the menu bar with the notch, the Dock), from
the same timeline that drives the screen. Glass is composited by the window server and cannot be drawn off screen, so
these pictures use a stand-in made from the mockup's recipe: the desktop blurred 34 pt, its light kept at 62 % and its
colour raised by half, under a smoky black at 56 % with a faint light from the top, and the same rim and shadow. It is
for snapshots only; on screen the HUD is the system's glass. Its filmstrips:

| Filmstrip | What to notice |
|---|---|
| `volume-enter` | the capsule slides in from the right edge with a 1.5 % overshoot, the tag a little behind it, then fill and tag follow the finger frame by frame |
| `card-rise` | the card rises above the Dock as the +10 s chip pops out of its side; a second tap counts it to +20 and the line glides |
| `placement-drop` | the strip drops under the notch; the preview glides from the whole screen to the left half as the finger leans |
| `boost-snap` | the capsule pulled past the wall springs back as the boost snaps in: the track rescales, the fill turns gold, the badge pops |
| `output-swap` | the tag's output changes from the speakers to AirPods, its width following |
| `toast` | a corner toast pops out of its corner, stays, and shrinks back into it |

## Research: what came from where

- **Mobbin**, ideas only:
  - Meta AI's touchpad settings screen showed the device as a calm render with one dotted zone
    and a glowing touch point. This became the trackpad as the main subject, and light as the only colour.
  - Eight Sleep's dark object renders: a hatched zone with a leader-line callout, and a floating readout card
    beside the object. This became the inspector beside the trackpad rather than over it, and the live strip of
    readouts.
  - Grouped settings in Sonos and other smart-home apps, plain rows with one line of explanation each. This
    confirmed using a native grouped form for Settings rather than custom cards.
- **The impeccable skill**, also ideas only:
  - Treat this as Operate mode: the task comes first, and the brand shows in details.
  - Keep colour scarce and meaningful.
  - No eyebrow labels over headings, no gradient text, no glass used as decoration, no cards nested inside cards.
  - Motion between 150 and 350 ms that can be interrupted.
  - Inspect in bounded passes: render, look at everything, fix it all in one batch, then confirm.

  Its concept-page flow was not run, because the direction was already fixed by the brief.
