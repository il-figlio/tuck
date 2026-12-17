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

An ink Mac window with a sidebar docked on its left, on a paper tile (#1D1B19 on #F6F3EE to #E6E0D6), from the shared monochrome app icon set. `Support/TuckIcon.png` is the 512 px render; `scripts/generate-icon.swift` draws any size.

## Media

All files are in `docs/media/`. They were recorded with Tuck 1.0.0 on a clean Mac with no accounts signed in, using Finder, TextEdit, Notes, Safari and Calendar with made-up content. The GIFs are 960 wide at 15 fps, loop, and caption each shortcut.

- Hero: `snap-halves.gif` (0.4 MB): Notes takes the left half with ⌃⌥←, TextEdit the right half with ⌃⌥→, then ⌃⌥⌫ restores both.
- `snap-thirds.gif` (1.1 MB): TextEdit left third (⌃⌥D), Finder right third (⌃⌥G), Safari top half (⌃⌥↑), then the center third with a second ⌃⌥↑.
- `snap-fullscreen.gif` (0.4 MB): Calendar maximizes with ⌃⌥↩ and restores with ⌃⌥⌫.
- `menu-snap.gif` (0.7 MB): Finder snapped from the Tuck menu: Snap Right, More Layouts → Top Left, Restore Window.
- `drag-snap.gif` (1.5 MB): TextEdit dragged to the left edge, then a corner, then away, with the drop preview.
- `arranged.png` (1600×1000): Calendar on the left half, Safari top right, Notes bottom right.
- `menu.png`: the Tuck menu. `settings.png`: Settings on the Left layout.
- `layouts-light.png`, `layouts-dark.png`: every layout with its default shortcut.

Next and previous display is not recorded, because the recording Mac had one screen.
