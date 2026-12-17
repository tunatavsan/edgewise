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
trackpad show up on the drawing at 120 Hz as soft points of light with short trails.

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
  corners (double-tap), the flick band (flick left or right), and the three bottom tap cells. A flick may start
  anywhere below the top of the flick band, the tap strip included, so when the flick is selected or targeted, the
  whole region lights up.
- **Selecting a zone.** Click it, or use it on the real trackpad while the window is in front: a slide claimed on an
  edge, a tap of 2 mm or less in a cell or corner, a sideways flick of 9 mm or more. Selection happens when the gesture
  completes, not on touch-down, so resting a hand on the trackpad never changes the selection.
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
  - The large trackpad with the target zone breathing in its colour.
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
  9. etched marks.

  Two shadows ground the slab on the canvas. Increase Contrast switches it to a firmer ink set.
- Live fingers are Core Animation layers driven by a display link at 80–120 Hz, separate from SwiftUI. Each finger is
  a radial core and halo with a short fading trail. A finger is white on dark and graphite on light, and takes the
  zone's colour once a gesture claims it.

## Motion

- Selection and panels use a spring (0.34 s, bounce 0.16), interruptible. Quick changes use `snappy` 0.2 s. Levels
  use `smooth` 0.18 s.
- A zone's light rises in 0.06 s and fades over 0.35 s. Fingers appear in 0.1 s and fade over 0.28 s, with a 0.14 s
  trail.
- Reduce Motion: the gesture illustrations and the target's breathing stop (each shows one still frame), panels fade
  instead of sliding, and the springs become short fades.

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
