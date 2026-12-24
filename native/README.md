# Nekomaci for Mac

Nekomaci, drawn in Swift with AppKit and Core Graphics. The characters hold the
local time on a borderless, click-through desktop window. It uses the same
sprites, tilted cards, bitmap lettering and foreground overlays as the studio.
There is no web view, background shell process, server, or separate Übersicht
installation.

From the project directory on macOS 14 or later:

```sh
make app
open .native-build/Nekomaci.app
```

Build prerequisites: Apple Command Line Tools (not full Xcode) and the Node.js
20+ already used for the studio. No npm dependencies or Swift packages. The app
builds for the local Mac's architecture and is ad-hoc signed for local testing.
Building uses a temporary Swift module cache, which is removed afterward.
Node prepares the bundled art at build time only. Quit any running copy before
opening a rebuild so you get the new menu and renderer.

Look for the **cat (or “Neko”)** in the menu bar. Click it to hide or show the
clock, shuffle the characters, switch layouts, arrange the clock, or open
**Settings…**. The clock stays click-through in normal use even with an opaque
background. If a normal window covers it, reveal your desktop.

## Timer Girl

Choose **Timer Girl → 5 Minutes**, **15 Minutes**, or **25 Minutes**. A new
companion stands alongside your layout and holds the time remaining. You can
still use **Hide Clock**: the countdown continues beside the menu-bar cat.

- **Restart Timer Girl** replaces the current countdown. **Cancel Timer**
  removes it and restores the original footprint without changing your layout,
  cast, or saved position.
- At zero the sign changes to a heart and **Done**. The companion hops once
  if visible and motion is allowed. **Done** stays in the menu bar until you
  choose **Dismiss Timer** or start another session.
- Sleep counts toward the timer. A timer that expires during sleep finishes on
  wake. It doesn't wake the Mac, play audio, or request notifications. Quitting
  the app ends the timer; it is not an alarm service.

## Browse the calendar

Choose **Calendar…** in the cat menu. Use the arrow buttons or the **←** and
**→** keys to change months. Choose **Today** or press **T** to return, and
press **Esc** to close. The desktop keeps showing today's date and the current
month while you browse. No event access is required.

## Arrange the clock

1. Choose **Arrange…** in the cat menu. The clock temporarily comes forward
   with an outline you can grab. Drag the clock itself, not the controls panel.
2. Drag to any position or across displays. The clock snaps near the edges of
   the space available outside the menu bar and Dock. Pick a **Display** or
   **Size** in the panel for finer control. Oversized layouts fit the display.
3. Choose **Done** to save and make the clock click-through again. **Cancel**
   or closing the panel restores the previous home. **Bottom Left** and
   **Bottom Right** in the cat menu are still available as shortcuts.

Nekomaci remembers the display, size, and relative placement. If a selected
display disconnects, the clock temporarily falls back to the primary display;
reconnecting takes it home without editing its saved location. **Primary
Display** follows whichever display macOS currently treats as primary.

**Launch at Login** is an explicit opt-in in the cat menu. Keep the app in a
stable location if you enable it, and turn it off before moving the app. macOS
may require approval in **System Settings → General → Login Items**. Nothing
registers itself at startup or during the smoke test.

## Layouts and settings

- **The Whole Gang** — a date companion, read-only Sunday-first calendar for
  the current month, and four-digit clock.
- **Just the Time** — four characters holding the hour and minute digits.
- **A Little Companion** — one date holder beside a compact clock.
- **Classic Desk** — date, calendar, and analog clock above real local macOS,
  disk, CPU and RAM readings. CPU shows a dash until the second sample. The app
  samples about every 15 seconds only while Classic Desk is shown and the Mac
  is awake. RAM is the active, wired and physically compressed pages as a
  share of physical memory; disk is the data volume's used capacity. No values
  leave the Mac.

**Settings…** offers Sumi, Sakura, or Moss ink and a **Use 12-hour clock**
option. The default is Sumi and 24-hour time. In 12-hour mode the signs keep
their two-digit hours and add AM or PM beside the time. The analog hands and
the countdown still measure the same time. You can also choose a background
color and opacity or turn the backdrop off entirely.

**Shuffle Characters** remembers the new cast for this layout only, even after
quitting. On shuffle the cast hops in sequence; on a time change, only the
characters whose signs change hop. Turn **Hop** off to stop movement. System
**Reduce Motion** takes priority. Preferences and poses stay on this Mac.

## Verification

The offscreen check exercises the clock, timer menu, calendar controls, settings,
cast persistence, rendering, and placement. It does not activate Launch at Login
or change your saved layout. Run from the repository root:

```sh
make test-native
# Optional: render the four layouts and settings without taking a screenshot.
.native-build/Nekomaci.app/Contents/MacOS/Nekomaci --smoke-test .native-build/scene-preview.png .native-build/settings-preview.png
```

### Hands-on checks before release

The automated checks simulate display removal and elapsed sleep. They cannot
establish what the window manager does on a particular desk. On your Mac:

1. **Displays:** arrange the clock on an external monitor, choose Done, then
   unplug it. Confirm the whole clock fits on the primary display. Reconnect
   the monitor and check that the clock returns to its saved spot.
2. **Spaces:** move between two ordinary desktops, enter a full-screen app and
   return. The clock should stay behind app windows, accept no clicks, and not
   follow you over the full-screen app.
3. **Stage Manager:** switch window groups, reveal the desktop, then test
   Arrange → Cancel and Arrange → Done. Check that icons remain clickable,
   including over an opaque backdrop, and no floating outline remains.
4. **Timer:** start five minutes, hide the clock, and let the Mac sleep past
   the deadline. On wake check for **Done** in the menu bar. Show the clock,
   dismiss the timer and confirm your previous placement returns.

The website and any existing Übersicht install are unaffected; if both clocks
are visible, hide either one separately.

The original art and derived lettering remain subject to the restrictions in
[NOTICE](../NOTICE). This is not a notarized public download.
