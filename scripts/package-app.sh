#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
usage() {
  echo "Usage: $0 [--development|--distribution] [--dry-run|--validate] [destination.app]"
  echo 'Environment: TUCK_SIGN_IDENTITY (development default: -; distribution: Developer ID Application: …), TUCK_VERSION, TUCK_BUILD_NUMBER, TUCK_BUILD_PATH, TUCK_UNIVERSAL (0 or 1; distribution is always universal)'
}
MODE=development
DRY=0
APP=build/Tuck.app
DEST_SET=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --development) MODE=development ;;
    --distribution) MODE=distribution ;;
    --dry-run|--validate) DRY=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) [ "$DEST_SET" = 0 ] || { usage >&2; exit 2; }; APP="$1"; DEST_SET=1 ;;
  esac
  shift
done
fail() { echo "$*" >&2; exit 1; }
[[ "$APP" = /* ]] || APP="$ROOT/$APP"
[[ "$APP" = *.app ]] || fail 'Destination must end in .app'
[ ! -e "$APP" ] || fail "Refusing to overwrite $APP"
IDENTITY="${TUCK_SIGN_IDENTITY:--}"
VERSION="${TUCK_VERSION:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)}"
BUILD="${TUCK_BUILD_NUMBER:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Support/Info.plist)}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'TUCK_VERSION must be major.minor.patch'
[[ "$BUILD" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail 'TUCK_BUILD_NUMBER must contain one to three numeric components'
COMMIT=unknown
DIRTY=true
# An extracted source ZIP can sit inside an unrelated Git checkout.
# Record a revision only when Git tracks the package at this path.
if git ls-files --error-unmatch -- Package.swift scripts/package-app.sh >/dev/null 2>&1 &&
   revision="$(git rev-parse --verify 'HEAD^{commit}' 2>/dev/null)"; then
  COMMIT="$revision"
  changes="$(git status --porcelain --untracked-files=normal)" || fail 'Could not read worktree status.'
  if [ -z "$changes" ]; then DIRTY=false; fi
elif [ "$MODE" = distribution ]; then
  fail 'Distribution requires a Git checkout that tracks the Tuck source.'
fi
if [ "$MODE" = distribution ]; then
  [ "$DIRTY" = false ] || fail 'Distribution requires a clean worktree (including untracked files).'
  [[ "$IDENTITY" = 'Developer ID Application: '* ]] || fail 'Set TUCK_SIGN_IDENTITY to an explicit Developer ID Application: … identity.'
fi
SCRATCH="${TUCK_BUILD_PATH:-.build}"
[[ "$SCRATCH" = /* ]] || SCRATCH="$ROOT/$SCRATCH"
BUILD_ARGS=(--scratch-path "$SCRATCH")
# A distribution build must run on both Apple silicon and Intel.
DEFAULT_UNIVERSAL=0
if [ "$MODE" = distribution ]; then DEFAULT_UNIVERSAL=1; fi
UNIVERSAL="${TUCK_UNIVERSAL:-$DEFAULT_UNIVERSAL}"
case "$UNIVERSAL" in
  1) BUILD_ARGS+=(--arch arm64 --arch x86_64) ;;
  0) [ "$MODE" = development ] || fail 'Distribution builds must be universal; unset TUCK_UNIVERSAL.' ;;
  *) fail 'TUCK_UNIVERSAL must be 0 or 1.' ;;
esac
# Do not create scratch/output directories during validation.
if [ "$MODE" = distribution ] && [[ "$SCRATCH" = "$ROOT/"* ]]; then
  git check-ignore -q "$SCRATCH/" || fail 'Distribution scratch path must be gitignored or outside this repository.'
fi
printf 'mode=%s\napp=%s\nversion=%s\nbuild=%s\ncommit=%s\ndirty=%s\nidentity=%s\nuniversal=%s\nscratch=%s\n' "$MODE" "$APP" "$VERSION" "$BUILD" "$COMMIT" "$DIRTY" "$IDENTITY" "$UNIVERSAL" "$SCRATCH"
if [ "$MODE" = distribution ] && [[ "$APP" = "$ROOT/"* ]]; then
  git check-ignore -q "$APP/" || fail 'Distribution output must be gitignored or outside this repository.'
fi
[ "$DRY" = 0 ] || exit 0
swift build -c release --product Tuck "${BUILD_ARGS[@]}"
swift build -c release --product tuckctl "${BUILD_ARGS[@]}"
BIN_DIR="$(swift build -c release --show-bin-path "${BUILD_ARGS[@]}")"
verify_distribution_source() {
  [ "$(git rev-parse --verify HEAD)" = "$COMMIT" ] || fail 'Source revision changed during packaging.'
  local changes
  changes="$(git status --porcelain --untracked-files=normal)" || fail 'Could not read worktree status.'
  [ -z "$changes" ] || fail 'Worktree changed during packaging.'
}
if [ "$MODE" = distribution ]; then verify_distribution_source; fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Tuck" "$APP/Contents/MacOS/Tuck"
cp "$BIN_DIR/tuckctl" "$APP/Contents/MacOS/tuckctl"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/TuckIcon.icns "$APP/Contents/Resources/TuckIcon.icns"
cp Support/TuckMenu.pdf "$APP/Contents/Resources/TuckMenu.pdf"
printf 'APPL????' > "$APP/Contents/PkgInfo"
PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :TuckGitCommit string $COMMIT" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :TuckGitDirty bool $DIRTY" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :TuckBuildMode string $MODE" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :TuckBuildTimestamp string $(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PLIST"
SIGN_ARGS=(--force --sign "$IDENTITY")
if [ "$MODE" = distribution ]; then
  SIGN_ARGS+=(--options runtime --timestamp)
else
  SIGN_ARGS+=(--timestamp=none)
fi
if [ "$MODE" = distribution ]; then
  verify_distribution_source
fi
codesign "${SIGN_ARGS[@]}" --identifier xyz.roguelitelabs.tuck.cli "$APP/Contents/MacOS/tuckctl"
codesign "${SIGN_ARGS[@]}" --identifier xyz.roguelitelabs.tuck "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built $APP; signing does not establish notarization, Accessibility trust, or GUI startup."
