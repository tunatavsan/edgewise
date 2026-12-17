# Edgewise interface design

Edgewise has one window and no menu bar item. Everything it does happens on the trackpad, so the window is built
around a drawing of the trackpad: you point at a part of the glass and set what that part does. This document is the
design system behind `Sources/Edgewise/UI/`. The HUD (`Sources/Edgewise/HUD/`) has its own look and is not covered here.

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
in the inspector, with two exceptions that are deliberate:

- The thirty-odd gesture thresholds are tuned by Calibrate, not by hand. Only the edge width is shown, as the edge
  zone's size in the inspector. Advanced has **Reset…** to put them back to their defaults.
- `media.skipChoices` is a constant list, not a user setting.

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
