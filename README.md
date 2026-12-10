# Tuck

Menu-bar window manager for macOS. Snap the focused window to halves, thirds, quarters, or another display from a shortcut or the menu. Drag a window onto a screen edge to snap it there.

The app requires macOS 14 or later. Unzip the download, then use Finder to move Tuck to Applications before opening it. Enable Accessibility for that copy of Tuck in System Settings under Privacy & Security. Newer macOS versions show the switch under Device Control and Data Access.

The icon shows a small pane tucked into the corner of a larger workspace. Generate the Dock icon and the monochrome menu bar mark with `swift scripts/generate-icon.swift`.

## Run

```sh
swift test
scripts/package-app.sh
```

You can run these commands from a Git checkout or an extracted source ZIP. ZIP builds record the source revision as `unknown` and set the dirty flag because Git cannot verify the extracted files.

Quit Magnet before opening Tuck. The default shortcuts are the same chord family Magnet uses (⌃⌥ plus an arrow or a letter), and macOS gives the shortcut to whichever app registered it.

Tuck opens its setup instructions when it starts without Accessibility. If the switch is already on, use the location shown in setup to identify the running copy.

Launch at login is in Settings and works from the bundled app.

## Menu bar

The menu puts Snap Left, Snap Right, Fill Screen, and Restore Window within one click. More Layouts holds the remaining placements. Restore Window returns the focused window to its saved frame.

The Tuck icon in the menu bar opens Settings and **Check for Updates**. The macOS Tuck menu also has these commands while Settings is open. Enable **Show Tuck in Dock** in Settings → Options to keep Tuck in the Dock. Checking for updates compares your version with published downloads.

**Spaceman Mode** is an experimental menu option. Turn it on to tile eligible windows in the visible Spaces on each display. The layout makes room when windows appear and expands when they close or minimize. A minimized or hidden window keeps its place in the layout and returns to it when there is room. Spaceman adjusts splits when an app needs a larger window and reconsiders windows that couldn't fit when space opens up. Drag or snap a tiled window yourself to float it for the rest of the session. Turning the mode off leaves windows in their current positions.

## Production validation

`tuckctl doctor` (or `doctor --json`) reads the GUI's privacy-safe heartbeat, not the CLI's Accessibility trust. Exit 0 means a fresh live GUI snapshot reports trust and active tap; 1 is degraded, 2 missing/corrupt/offline/stale. It is not proof that a physical shortcut moved a window. Runtime Health in Settings shows counters and last AX outcome; ordinary typed keys, titles and documents are never recorded.

```sh
# Development artifacts only; no installation, upload or notarization.
TUCK_BUILD_PATH=/tmp/tuck-build bash scripts/release.sh --development --smoke build/candidate
(cd build/candidate && shasum -a 256 -c SHA256SUMS)
# Bounded read-only sampling of an existing process, not an automatic launch.
bash scripts/soak-sample.sh --pid PID --samples 120 --interval 5 --format json --output build/soak.json
```

Production distribution requires a clean checkout, explicit `TUCK_SIGN_IDENTITY='Developer ID Application: …'`, version/build overrides via `TUCK_VERSION`/`TUCK_BUILD_NUMBER`, and `scripts/release.sh --distribution`. Notarization is separate, opt-in `--notarize --keychain-profile PROFILE`; it submits to Apple. Do not run it without release approval. Development defaults to ad-hoc signing and must not replace an approved installed build just to run checks. Preserve the prior signed artifact for rollback; quit Tuck before switching bundles and verify trust in the GUI after relaunch.

Automated checks do not cover physical shortcuts, real app and window states, multiple displays, permission recovery, Finder launch and upgrade, the login item, or long-running use. Check those by hand on a signed build before distributing it. CI packages artifacts without publishing them. Local checks do not imply CI or Apple notarization has passed.

## Adjust from the terminal

`tuckctl` comes with the app. Use `/Applications/Tuck.app/Contents/MacOS/tuckctl` or add that directory to your PATH. A running Tuck reloads changes made through the CLI.

```sh
tuckctl
tuckctl set margin 4
tuckctl set edge 8
tuckctl set drag on
tuckctl bind "left third" ctrl+opt+d
tuckctl ignore com.apple.finder
tuckctl reset
```

`margin` is 0–48, `edge` is 2–32, and `corner` is 48–280. Switches are `drag`, `restore`, `highlight`, `tight`, and `folds`, each `on` or `off`. A shortcut needs Control, Option, or Command, written as `ctrl+opt+left` or `⌃⌥←`. The `folds` switch enables Shift–Option–Arrow layout cycling.

The Codex preference **Reduce snap animation in Codex** is off by default. Enable it in Settings or with `tuckctl set codexsnap on`; `tuckctl set codexsnap off` restores the default. For a snap that both moves and resizes a Codex window, Tuck briefly switches off that app’s enhanced accessibility behavior and verifies restoration before returning. VoiceOver, Switch Control, and explicit Electron accessibility requests bypass this option. Other applications keep their normal placement behavior.

### Configure Tuck with an agent

Ask your agent to use the bundled `tuckctl` to inspect and change settings. For example, “Set gaps to six points, turn off edge snapping, and leave Photoshop alone. Show me what will change first.”

1. Run `tuckctl capabilities --json` for setting types, bounds, and layout IDs. Run `tuckctl show --json` for the current configuration and revision.
2. Create a JSON plan. Replace `<revision>` with the exact revision returned by `show`.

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

3. Run `tuckctl apply --dry-run --json < plan.json` to validate and preview. Review the returned `before` and `after` snapshots. Run `tuckctl apply --json < plan.json` to save the batch. If the revision changed, read the new configuration and preview again.
4. Run `tuckctl doctor --json` to verify a fresh running app reports the same `snapshot.settingsRevision` as the applied `after.revision`. Allow a few seconds for the heartbeat. Run `tuckctl undo --json` to undo the last agent batch while its settings are still current.

Operations run in order. Use `{"op":"bind","layout":"left","shortcut":"ctrl+opt+left"}`, `{"op":"unbind","layout":"left"}`, or `{"op":"unignore","bundleID":"com.example.app"}` for other changes. Unbind both old shortcuts before swapping them. JSON failures use a nonzero exit status and an `error` object on stderr. The interface manages persistent preferences such as shortcuts, spacing, and drag behavior.

## Defaults

| Command | Shortcut |
|---|---|
| Left / Right / Top / Bottom | ⌃⌥ ← → ↑ ↓ |
| Quarters | ⌃⌥ U I J K |
| Thirds | ⌃⌥ D F G |
| Two thirds | ⌃⌥ E R T |
| Maximize / Center / Restore | ⌃⌥ ↩ / C / ⌫ |
| Next / previous display | ⌃⌥⌘ → ← |

Vertical thirds use the same keys with Shift. Any shortcut can be recorded again in Settings.

Tap a half-screen shortcut twice on the same window to use its second preset. You can tap quickly or wait until the window settles into the first preset before pressing again. Holding the arrow down counts as one press.

| Default shortcut | First press | Second press |
|---|---|---|
| ⌃⌥ ← | Left half | Left third |
| ⌃⌥ ↑ | Top half | Center third, full height |
| ⌃⌥ → | Right half | Right third |
| ⌃⌥ ↓ | Bottom half | Fill available screen area |

Drag zones: screen edges are halves, corners are quarters, and the middle third of the top edge fills the screen. Edge thickness, corner length, margins, and tight-to-edge spacing are in Settings.

## License

Tuck is available under the [MIT License](LICENSE).
