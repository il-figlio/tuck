# Tuck media capture plan

The layout gallery is rendered from the app's own SwiftUI views and needs no permissions. The shots below need the real app on an unlocked Mac, recorded by a person or by a session with Screen Recording and Accessibility.

## Setup

- A signed, notarized Tuck (build 21 or later), Accessibility on, default settings (save `tuckctl show --json` first and restore it afterwards; `tuckctl reset` restores only the shortcuts, so set margins and switches back by hand).
- A plain desktop picture, Dock hidden, menu bar clean, light appearance. Repeat the stills in dark appearance.
- Two windows opened for the demo only: TextEdit with a short document and Finder on Applications. Never use personal windows.
- Display at a standard 16:10 size (1440×900 points) so the frames read well on a web page.

## Shots

| File | What it shows | How |
|---|---|---|
| `snap-halves.gif`, `snap-thirds.gif`, `snap-fullscreen.gif`, `menu-snap.gif` | Shortcut and menu snaps with native apps, as listed in `product-page.md`. | `screencapture -v` on a clean Mac, then `ffmpeg` to a 960-wide, 15 fps looping GIF with the shortcut captioned. |
| `drag-snap.gif` | Dragging TextEdit to the left edge, then a corner, then away, with the drop preview. | Same as above. |
| `menu.png` | The Tuck menu open from the menu bar. | `screencapture -i -o` on the menu, at 2×. |
| `settings-record-shortcut.gif` | The Settings tabs and recording a shortcut. | Same as the snap clips. |

Keep every file under 5 MB and in `docs/media/`.
