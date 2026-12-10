# Tuck product page copy

Draft copy for a Tuck website or GitHub social preview. Every claim matches Tuck 1.0.0.

## Hero

**Put every window in its place.**

Tuck snaps the focused window to a half, a third, a quarter, or another display with one shortcut. It lives in the menu bar and stays out of the way.

Button: Download for macOS · Requires macOS 14 or later · Free and open source (MIT)

## Three ways to snap

**Shortcuts.** ⌃⌥ plus an arrow snaps to a half. Press it again for the second preset: left and right thirds, a full-height center column, or the full screen.

**Drag.** Drop a window on a screen edge for a half, on a corner for a quarter, or on the top middle to fill the screen.

**Menu.** Snap Left, Snap Right, Fill Screen, and Restore Window are one click away in the menu bar, with every other layout under More Layouts.

## Feature list

- Halves, thirds, two thirds, quarters, center, maximize, and restore.
- Move a window to the next or previous display with ⌃⌥⌘ and an arrow.
- Record any shortcut again in Settings.
- Margins between windows, edge and corner sizes for dragging, and tight-to-edge spacing.
- Spaceman Mode (experimental) tiles the windows on each display and makes room as windows open and close.
- `tuckctl`, a command-line tool in the app, changes settings from the terminal or through an AI agent, with a preview and one-step undo.
- Signed with a Developer ID and notarized by Apple.

## Privacy

Tuck moves windows through macOS Accessibility. It never records ordinary typed keys, window titles, or document contents, and it has no account or analytics. Its only network request reads GitHub's public release list to check for updates.

## Short descriptions

- One line: A menu-bar window manager for macOS: snap windows with a shortcut, a drag, or a click.
- GitHub About: Menu-bar window manager for macOS. Snap windows to halves, thirds, quarters, or another display.
- App Store style subtitle (30 characters): Snap windows into place

## Icon

A cream Mac window snapped to the left half, on a dark green tile (#2E4A35 and #F4EADA), from the shared duotone app icon set. `Support/TuckIcon.png` is the 512 px render; `scripts/generate-icon.swift` draws any size.

## Media

All files are in `docs/media/` and show only demo windows and made-up text.

- Hero: `snap.mp4` (59 KB, 1600 wide) or `snap.gif` (290 KB, 960 wide), 9 s: Trip Notes snaps to the left half with ⌃⌥←, then the left third with a second ⌃⌥←, then Reading List takes the right two thirds with ⌃⌥T.
- `arranged.png`: the two windows after the snaps.
- `menu.png`: the Tuck menu. `settings.png`: Settings on the Left layout.
- `layouts-light.png`, `layouts-dark.png`: every layout with its default shortcut.

The video and `arranged.png` are cropped 400 px on the right of a 3440-wide display to remove a system notification, so the right window's edge is cut off. A re-take on a 16:10 display (see `capture-plan.md`) would show the full screen.
