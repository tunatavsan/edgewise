## What and why

<!-- What changes for a user, and why. Link the issue if there is one. -->

## Checklist

- [ ] `scripts/check.sh` passes with zero warnings
- [ ] New behaviour has a test (watched failing first); a changed threshold has a test that catches it being moved
- [ ] **Gesture change:** `edgewise-lab replay` numbers before and after are below
- [ ] Nothing waits on the main thread, and nothing the touch or engine queue runs waits on it (see the threading rules in `docs/ARCHITECTURE.md`)
- [ ] A new private interface is listed in `docs/PRIVATE-APIS.md` with its degradation
- [ ] No personal data in code, fixtures, screenshots or the description
- [ ] `CHANGELOG.md` updated for anything a user would notice
- [ ] Conventional Commit messages

## How I tried it

<!-- Mac model, macOS version, trackpad. What you ran and what you saw. -->

## Replay numbers (gesture changes)

| | Before | After |
|---|---|---|
| Slides caught / deliberate slides | | |
| False starts / touches that should not start one | | |
| Bottom taps, flicks, scrubs, corner double taps | | |

## Not checked

<!-- What you could not verify, and why. -->
