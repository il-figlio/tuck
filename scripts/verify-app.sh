#!/bin/bash
set -euo pipefail
usage() {
  echo "Usage: $0 [--dry-run|--validate] [--smoke] [--universal] [--gatekeeper] [--stapled] path/Tuck.app"
  echo 'Distribution bundles must contain arm64 and x86_64; --universal requires the same of a development bundle.'
  echo '--smoke requires the nonwindow --smoke-check implementation; never falls back to launching the GUI.'
}
DRY=0; SMOKE=0; UNIVERSAL=0; GATEKEEPER=0; STAPLED=0; APP=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run|--validate) DRY=1 ;;
    --smoke) SMOKE=1 ;;
    --universal) UNIVERSAL=1 ;;
    --gatekeeper) GATEKEEPER=1 ;;
    --stapled) STAPLED=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) [ -z "$APP" ] || { usage >&2; exit 2; }; APP="$1" ;;
  esac
  shift
done
[ -n "$APP" ] || { usage >&2; exit 2; }
[[ "$APP" = /* ]] || APP="$PWD/$APP"
PLIST="$APP/Contents/Info.plist"
EXE="$APP/Contents/MacOS/Tuck"
CLI="$APP/Contents/MacOS/tuckctl"
[ -x "$EXE" ] && [ -x "$CLI" ] && [ -f "$PLIST" ] || { echo 'Missing packaged executables or Info.plist' >&2; exit 1; }
plutil -lint "$PLIST"
for KEY in CFBundleShortVersionString CFBundleVersion TuckGitCommit TuckGitDirty TuckBuildMode TuckBuildTimestamp; do
  printf '%s=' "$KEY"
  /usr/libexec/PlistBuddy -c "Print :$KEY" "$PLIST"
done
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")" = Tuck ]
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")" = xyz.roguelitelabs.tuck ]
if [ "$(/usr/libexec/PlistBuddy -c 'Print :TuckBuildMode' "$PLIST")" = distribution ]; then UNIVERSAL=1; fi
if [ "$UNIVERSAL" = 1 ]; then
  for binary in "$EXE" "$CLI"; do
    lipo "$binary" -verify_arch arm64 && lipo "$binary" -verify_arch x86_64 || {
      echo "Expected arm64 and x86_64 slices in $binary." >&2
      exit 1
    }
  done
fi
# Validate the opt-in contract before execution: old binaries ignore unknown
# arguments and would otherwise start the ordinary GUI. This marker is only a
# compatibility guard, not proof of runtime behavior.
if [ "$SMOKE" = 1 ]; then
  strings "$EXE" | /usr/bin/grep -F -- 'nonwindow startup smoke ' >/dev/null || {
    echo 'Binary does not advertise --smoke-check; refusing possible GUI launch.' >&2; exit 1;
  }
fi
if [ "$DRY" = 1 ]; then
  printf 'Would verify signature and run exact packaged executable: %s --test-hotkeys; --check' "$EXE"
  [ "$SMOKE" = 0 ] || printf '; --smoke-check'
  printf '\nGatekeeper=%s staple-validation=%s\n' "$GATEKEEPER" "$STAPLED"
  exit 0
fi
codesign --verify --deep --strict --verbose=2 "$APP"
"$EXE" --test-hotkeys
"$EXE" --check
if [ "$SMOKE" = 1 ]; then
  "$EXE" --smoke-check
  schema=$("$CLI" capabilities --json | plutil -extract schemaVersion raw -o - -- -)
  [ "$schema" = 1 ]
fi
if [ "$GATEKEEPER" = 1 ]; then spctl --assess --type execute --verbose=2 "$APP"; fi
if [ "$STAPLED" = 1 ]; then xcrun stapler validate "$APP"; fi
echo 'Bundle/diagnostic checks passed; this does not prove GUI startup, Accessibility authorization, or permission persistence.'
