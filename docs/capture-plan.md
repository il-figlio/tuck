# Tuck media capture plan

The layout gallery is rendered from the app's own SwiftUI views and needs no permissions. The shots below need the real app on an unlocked Mac, recorded by a person or by a session with Screen Recording and Accessibility.

## Setup

- A signed, notarized Tuck (build 21 or later), Accessibility on, default settings (`tuckctl reset` after saving `tuckctl show --json`, restore afterwards).
- A plain desktop picture, Dock hidden, menu bar clean, light appearance. Repeat the stills in dark appearance.
- Two windows opened for the demo only: TextEdit with a short document and Finder on Applications. Never use personal windows.
- Display at a standard 16:10 size (1440×900 points) so the frames read well on a web page.

## Shots

| File | What it shows | How |
|---|---|---|
| `snap.mp4`, `snap.gif` | TextEdit snaps to the left half with ⌃⌥←, then the left third with a second ⌃⌥←, then Finder to the right two thirds with ⌃⌥T. About 6 s. | `screencapture -v -V 8 -R <frame> snap.mov`, then `ffmpeg` to H.264 MP4 and a 720-wide GIF. |
| `drag.mp4` | Dragging TextEdit to the left edge, the highlight appearing, the window snapping on release. About 4 s. | Same as above. |
| `menu.png` | The Tuck menu open from the menu bar. | `screencapture -i -o` on the menu, at 2×. |
| `settings.png` | Settings on the layouts page. | `screencapture -l <window id> -o`. |

Keep every file under 5 MB and in `docs/media/`.
