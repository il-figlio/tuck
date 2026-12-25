# Tuck

Tuck is a menu-bar window manager for macOS. Press a shortcut, pick a layout from the menu, or drag a window to a screen edge, and the window snaps to a half, third, quarter, or another display.

![Safari, Maps, Terminal and Freeform snap into quarters, then thirds, then Freeform fills the screen and ⌃⌥⌫ restores all four](docs/media/speed-layout.gif)

## Install

Tuck requires macOS 14 or later. **Tuck 1.0.1** is signed with Developer ID and notarized by Apple.

1. Download `Tuck.zip` and `SHA256SUMS` from the [latest release](https://github.com/il-figlio/tuck/releases/latest). Compare `shasum -a 256 Tuck.zip` with the `Tuck.zip` line in `SHA256SUMS`, then unzip it.
2. Move Tuck to Applications in Finder, then open it.
3. Turn on Accessibility for Tuck in System Settings under Privacy & Security. Newer macOS versions show the switch under Device Control and Data Access. Tuck opens these setup steps itself when it starts without Accessibility, and shows where the running copy lives so you can turn on the right one.

While setup waits, it checks for access every second. If you enabled the switch and setup is still open, click **Check Again**. If macOS still denies access, choose **Restart Tuck**. Tuck never resets your permissions.

Quit Magnet before opening Tuck. Tuck uses the same shortcut family (⌃⌥ plus an arrow or a letter) and normally receives those keys before other apps do, so Magnet’s shortcuts may stop working. Both apps would also act on a window dragged to an edge.

Launch at login is in Settings. **Check for Updates** looks for newer stable versions on GitHub and skips drafts and prereleases. If a check fails, Tuck explains why and offers **Try Again** or **View Downloads**.

## Snap with the keyboard

| Command | Shortcut |
|---|---|
| Left / Right / Top / Bottom half | ⌃⌥ ← → ↑ ↓ |
| Quarters | ⌃⌥ U I J K |
| Thirds | ⌃⌥ D F G |
| Two thirds | ⌃⌥ E R T |
| Top / Middle / Bottom third | ⌃⌥⇧ ↑ F ↓ |
| Top / Middle / Bottom two thirds | ⌃⌥⇧ E R T |
| Maximize / Center / Restore | ⌃⌥ ↩ / C / ⌫ |
| Next / previous display | ⌃⌥⌘ → ← |

![Notes snaps to the left half with ⌃⌥←, TextEdit to the right half with ⌃⌥→, then ⌃⌥⌫ restores both](docs/media/snap-halves.gif)

![TextEdit moves through the four quarters with ⌃⌥U I K J, then the two-thirds layouts with ⌃⌥E R T](docs/media/quarters-two-thirds.gif)

![Finder centers with ⌃⌥C, takes the top, middle and bottom thirds with ⌃⌥⇧↑ F ↓, then the bottom half and, with a second ⌃⌥↓, the available area](docs/media/vertical-thirds-center-fill.gif)

![Calendar fills the screen with ⌃⌥↩ and returns with ⌃⌥⌫](docs/media/snap-fullscreen.gif)

You can record any shortcut again in Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/layouts-dark.png">
  <img src="docs/media/layouts-light.png" alt="Every Tuck layout with its default shortcut" width="427">
</picture>

Press a half-screen shortcut twice on the same window to use its second preset. Press quickly, or wait for the window to settle first. Holding an arrow down counts as one press.

| Shortcut | First press | Second press |
|---|---|---|
| ⌃⌥ ← | Left half | Left third |
| ⌃⌥ ↑ | Top half | Center third, full height |
| ⌃⌥ → | Right half | Right third |
| ⌃⌥ ↓ | Bottom half | Fill available screen area |

![TextEdit and Finder take the left and right thirds, then Safari takes the top half and, with a second ⌃⌥↑, the center third](docs/media/snap-thirds.gif)

Optional Shift–Option–Arrow shortcuts also pair presses only on the same window. Restore keeps the original frame when it fits. If you disconnect a display, Tuck fits the window into the nearest available work area. Closing a window clears its saved position on the next cleanup pass. Minimizing it or switching Spaces keeps that position.

## Snap by dragging

Drag a window to a screen edge for a half, to a corner for a quarter, or to the middle third of the top edge to fill the screen. Dragging a snapped window away from an edge gives it back its earlier size, unless you resized it after the snap. Edge thickness, corner length, margins between windows, and tight-to-edge spacing are in Settings.

![TextEdit dragged to the left edge fills the left half, dragged to a corner fills a quarter, and dragged away returns to its size](docs/media/drag-snap.gif)

## Menu bar

<img src="docs/media/menu.png" alt="The Tuck menu" width="300" align="right">

The Tuck menu puts Snap Left, Snap Right, Fill Screen, and Restore Window one click away. More Layouts holds every other placement, and Restore Window returns the focused window to its saved frame. The menu also opens Settings and Check for Updates. Turn on **Show Tuck in Dock** in Settings → General to keep Tuck in the Dock.

**Spaceman Mode** is an experimental menu option that tiles eligible windows in the visible Spaces on each display. The layout makes room when windows appear and grows back when they close or minimize. A minimized or hidden window keeps its place and returns to it when there is room. Spaceman adjusts splits when an app needs a larger window, and retries windows that didn't fit once space opens up. Drag or snap a tiled window yourself to float it for the rest of the session. Turning the mode off leaves windows where they are.

<br clear="right">

![Finder snaps right from the Tuck menu, then to the top left from More Layouts, then Restore Window brings it back](docs/media/menu-snap.gif)

![Spaceman Mode tiles Finder, Safari and Freeform, makes room for a new window and grows back when it closes](docs/media/spaceman-mode.gif)

![Tuck Settings: the Shortcuts, Snapping, General and Health tabs, then recording a shortcut for Center Third](docs/media/settings-record-shortcut.gif)

## Adjust from the terminal

`tuckctl` comes with the app at `/Applications/Tuck.app/Contents/MacOS/tuckctl`; add that directory to your PATH to call it by name. A running Tuck reloads changes made through the CLI.

```sh
tuckctl
tuckctl set margin 4
tuckctl set edge 8
tuckctl set drag on
tuckctl bind "left third" ctrl+opt+d
tuckctl ignore com.apple.finder
tuckctl reset
```

![tuckctl sets a 16 pt margin, two snaps leave the gaps, tuckctl doctor reports a healthy app, then the margin goes back to 0](docs/media/tuckctl-terminal.gif)

`margin` is 0–48, `edge` is 2–32, and `corner` is 48–280. The switches are `drag`, `restore`, `highlight`, `tight`, `folds`, and `codexsnap`, each `on` or `off`; `folds` turns on Shift–Option–Arrow layout cycling. A shortcut needs Control, Option, or Command, written as `ctrl+opt+left` or `⌃⌥←`.

**Reduce snap animation in Codex** is off by default. Turn it on in Settings or with `tuckctl set codexsnap on`. For a snap that both moves and resizes a Codex window, Tuck briefly switches off that app's enhanced accessibility behavior and checks that it is restored before returning. VoiceOver, Switch Control, and explicit Electron accessibility requests bypass this option. Other apps keep their normal behavior.

### Configure Tuck with an agent

Ask your agent to use the bundled `tuckctl` to inspect and change settings. For example: "Set gaps to six points, turn off edge snapping, and leave Photoshop alone. Show me what will change first."

1. Run `tuckctl capabilities --json` for setting types, bounds, and layout IDs, and `tuckctl show --json` for the current configuration and its revision.
2. Write a JSON plan. Replace `<revision>` with the exact revision `show` returned.

   ```json
   {
     "schemaVersion": 1,
     "baseRevision": "<revision>",
     "operations": [
       {"op": "set", "key": "margin", "value": 6},
       {"op": "set", "key": "drag", "value": false},
       {"op": "ignore", "bundleID": "com.adobe.Photoshop"}
     ]
   }
   ```

3. Run `tuckctl apply --dry-run --json < plan.json` to validate and preview, and review the returned `before` and `after` snapshots. Run `tuckctl apply --json < plan.json` to save the batch. If the revision changed in between, read the configuration and preview again.
4. Run `tuckctl doctor --json` and check that the running app reports the same `snapshot.settingsRevision` as the applied `after.revision`; the heartbeat can take a few seconds. Run `tuckctl undo --json` to undo the last agent batch while its settings are still current.

Operations run in order. Use `{"op":"bind","layout":"left","shortcut":"ctrl+opt+left"}`, `{"op":"unbind","layout":"left"}`, or `{"op":"unignore","bundleID":"com.example.app"}` for other changes, and unbind both old shortcuts before swapping them. JSON failures exit nonzero with an `error` object on stderr.

## Privacy

Tuck moves and resizes windows through Accessibility. Runtime Health in Settings and `tuckctl doctor` show counters and the last window operation's outcome. The doctor also reports the most recent failed operation since launch, even after a successful snap. Tuck never records ordinary typed keys, window titles, or document contents.

## Build from source

```sh
swift test
scripts/package-app.sh
```

These commands work from a Git checkout or an extracted source ZIP. ZIP builds record the source revision as `unknown` and set the dirty flag, because Git cannot verify the extracted files.

The icon is an ink Mac window with a sidebar docked on its left, on a paper tile, from the shared monochrome app icon set. `swift scripts/generate-icon.swift` draws it as vector shapes and generates the Dock icon and the monochrome menu bar mark.

## Production validation

`tuckctl doctor` (or `doctor --json`) reads the GUI's privacy-safe heartbeat, not the CLI's Accessibility trust. Exit 0 means a fresh live GUI snapshot reports trust and an active keyboard tap; 1 is degraded; 2 is missing, corrupt, offline, or stale. It does not prove that a physical shortcut moved a window.

```sh
# Development artifacts only; no installation, upload or notarization.
TUCK_BUILD_PATH=/tmp/tuck-build bash scripts/release.sh --development --smoke build/candidate
(cd build/candidate && shasum -a 256 -c SHA256SUMS)
# Bounded read-only sampling of an existing process, not an automatic launch.
bash scripts/soak-sample.sh --pid PID --samples 120 --interval 5 --format json --output build/soak.json
```

Production distribution requires a clean checkout, an explicit `TUCK_SIGN_IDENTITY='Developer ID Application: …'`, version and build overrides through `TUCK_VERSION` and `TUCK_BUILD_NUMBER`, and `scripts/release.sh --distribution`. Distribution builds always contain arm64 and x86_64, and verification fails without both; development builds use this Mac’s architecture unless `TUCK_UNIVERSAL=1` is set. Notarization is a separate, opt-in `--notarize --keychain-profile PROFILE` that submits to Apple; don't run it without release approval. Development builds are ad-hoc signed and must not replace an approved installed build just to run checks. Keep the previous signed build for rollback, quit Tuck before switching bundles, and check trust in the GUI after relaunch.

Automated checks do not cover physical shortcuts, real app and window states, multiple displays, permission recovery, Finder launch and upgrade, the login item, or long-running use. Check those by hand on a signed build before distributing it. This repository has no hosted CI, so run `swift test` and `bash Tests/Packaging/source-location.sh` before a release. Passing local checks does not mean Apple has notarized the build.

## License

Tuck is available under the [MIT License](LICENSE).
