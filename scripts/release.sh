#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
usage() {
  echo "Usage: $0 [--development|--distribution] [--dry-run|--validate] [--smoke] [--notarize --keychain-profile NAME] [output-directory]"
  echo 'Default: development/ad-hoc; no upload. --notarize explicitly submits, waits, staples, validates, and rearchives.'
}
MODE=development; DRY=0; SMOKE=0; NOTARIZE=0; PROFILE=; OUT=; SET_OUT=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --development) MODE=development ;;
    --distribution) MODE=distribution ;;
    --dry-run|--validate) DRY=1 ;;
    --smoke) SMOKE=1 ;;
    --notarize) NOTARIZE=1 ;;
    --keychain-profile) shift; [ "$#" -gt 0 ] || { usage >&2; exit 2; }; PROFILE="$1" ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) [ "$SET_OUT" = 0 ] || { usage >&2; exit 2; }; OUT="$1"; SET_OUT=1 ;;
  esac
  shift
done
if [ "$NOTARIZE" = 1 ]; then
  [ "$MODE" = distribution ] && [ -n "$PROFILE" ] || { echo '--notarize requires --distribution and --keychain-profile NAME' >&2; exit 2; }
elif [ -n "$PROFILE" ]; then
  echo '--keychain-profile requires --notarize' >&2; exit 2
fi
OUT="${OUT:-$ROOT/build/$MODE-$(date -u +%Y%m%dT%H%M%SZ)}"
[[ "$OUT" = /* ]] || OUT="$PWD/$OUT"
[ ! -e "$OUT" ] || { echo "Refusing existing output directory: $OUT" >&2; exit 1; }
ARGS=("--$MODE")
[ "$DRY" = 0 ] || ARGS+=(--dry-run)
bash "$ROOT/scripts/package-app.sh" "${ARGS[@]}" "$OUT/Tuck.app"
if [ "$DRY" = 1 ]; then
  echo "Would verify packaged diagnostics, archive $OUT/Tuck.zip and write SHA256SUMS."
  if [ "$NOTARIZE" = 1 ]; then
    echo 'Would run xcrun notarytool submit --keychain-profile <profile> --wait; staple, validate, Gatekeeper assess, then rearchive.'
  fi
  exit 0
fi
VERIFY_ARGS=("$OUT/Tuck.app")
[ "$SMOKE" = 0 ] || VERIFY_ARGS+=(--smoke)
[ "${TUCK_UNIVERSAL:-0}" = 0 ] || VERIFY_ARGS+=(--universal)
bash "$ROOT/scripts/verify-app.sh" "${VERIFY_ARGS[@]}"
ditto -c -k --sequesterRsrc --keepParent "$OUT/Tuck.app" "$OUT/Tuck.zip"
if [ "$NOTARIZE" = 1 ]; then
  xcrun notarytool submit "$OUT/Tuck.zip" --keychain-profile "$PROFILE" --wait --output-format json > "$OUT/notarization.json"
  # notarytool can complete successfully while returning a non-Accepted status.
  plutil -extract status raw -o - "$OUT/notarization.json" | /usr/bin/grep -x Accepted >/dev/null
  xcrun stapler staple "$OUT/Tuck.app"
  xcrun stapler validate "$OUT/Tuck.app"
  spctl --assess --type execute --verbose=2 "$OUT/Tuck.app"
  # Replace only the archive created by this invocation, after stapling.
  rm "$OUT/Tuck.zip"
  ditto -c -k --sequesterRsrc --keepParent "$OUT/Tuck.app" "$OUT/Tuck.zip"
fi
cp "$OUT/Tuck.app/Contents/Info.plist" "$OUT/BuildInfo.plist"
(cd "$OUT" && shasum -a 256 Tuck.zip BuildInfo.plist > SHA256SUMS)
if [ "$MODE" = development ]; then
  echo "Development package for local testing: $OUT"
elif [ "$NOTARIZE" = 0 ]; then
  echo "Developer ID signed package awaiting notarization: $OUT"
else
  echo "Notarized distribution package: $OUT"
fi
