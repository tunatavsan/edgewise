---
name: Bug report
about: Something does not work, or works when it should not
labels: bug
---

**What happened**

<!-- A gesture did not fire, fired by itself, the pointer got stuck, the HUD looked wrong... -->

**What you expected**

**How to reproduce it**

1.
2.

**Your Mac**

- Kenar version or commit:
- macOS version:
- Mac model and trackpad (built-in, Magic Trackpad):
- Display (built-in XDR, external, none):
- Accessibility granted (yes/no):
- Built from source, and signed with (ad hoc / a stable identity):

**Output of the helpers**

These do not change anything and contain no personal data. Paste what is relevant, or all of it.

```
Kenar --devices
Kenar --diagnose
```

If it is about media, also `Kenar --now-playing=5` while something plays (it prints title and artist: remove them if
you prefer).

**Log**

```
/usr/bin/log show --last 5m --info --predicate 'subsystem == "com.tavsan.kenar" OR subsystem == "Kenar"'
```

**Anything else**

<!-- Please do not attach recordings of your typing, and remove personal data from anything you paste. -->
