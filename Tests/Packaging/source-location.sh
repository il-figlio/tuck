#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
src="$work/source"
mkdir -p "$src/scripts" "$src/Support"
cp "$root/Package.swift" "$src/"
cp "$root/scripts/package-app.sh" "$src/scripts/"
cp "$root/Support/Info.plist" "$src/Support/"

commit() {
  git -C "$1" -c user.name=Fixture -c user.email=fixture@example.invalid \
    -c core.hooksPath=/dev/null commit -q --no-gpg-sign --allow-empty -m fixture
}
check_development() {
  local report
  report="$(bash "$src/scripts/package-app.sh" --development --dry-run)"
  grep -Fxq "commit=$1" <<< "$report"
  grep -Fxq "dirty=$2" <<< "$report"
}
check_distribution_refused() {
  if TUCK_SIGN_IDENTITY='Developer ID Application: test fixture' \
     TUCK_BUILD_PATH="$work/build" bash "$src/scripts/package-app.sh" \
     --distribution --dry-run "$work/Tuck.app" >"$work/rejected" 2>&1; then
    echo 'Distribution unexpectedly accepted the source.' >&2
    exit 1
  fi
  grep -Fq "$1" "$work/rejected"
}

# Check both a plain archive and an archive inside an unrelated checkout.
check_development unknown true
check_distribution_refused 'requires a Git checkout'
git -C "$work" init -q
commit "$work"
check_development unknown true
check_distribution_refused 'requires a Git checkout'

git -C "$src" init -q
git -C "$src" add Package.swift scripts/package-app.sh Support/Info.plist
commit "$src"
head="$(git -C "$src" rev-parse HEAD)"
check_development "$head" false
TUCK_SIGN_IDENTITY='Developer ID Application: test fixture' TUCK_BUILD_PATH="$work/build" \
  bash "$src/scripts/package-app.sh" --distribution --dry-run "$work/Tuck.app" >"$work/accepted"
grep -Fxq "commit=$head" "$work/accepted"
touch "$src/untracked"
check_development "$head" true
check_distribution_refused 'requires a clean worktree'

# Distribution is universal unless someone asks otherwise, and then it is refused.
rm "$src/untracked"
grep -Fxq 'universal=1' "$work/accepted"
report="$(bash "$src/scripts/package-app.sh" --development --dry-run)"
grep -Fxq 'universal=0' <<< "$report"
TUCK_UNIVERSAL=0 check_distribution_refused 'must be universal'

# Verification rejects a single-architecture distribution bundle on its own.
app="$work/Fixture.app"
mkdir -p "$app/Contents/MacOS"
lipo /usr/bin/true -thin x86_64 -output "$app/Contents/MacOS/Tuck"
cp "$app/Contents/MacOS/Tuck" "$app/Contents/MacOS/tuckctl"
cp "$root/Support/Info.plist" "$app/Contents/Info.plist"
for entry in 'TuckGitCommit string fixture' 'TuckGitDirty bool false' 'TuckBuildTimestamp string fixture' \
             'TuckBuildMode string development'; do
  /usr/libexec/PlistBuddy -c "Add :$entry" "$app/Contents/Info.plist"
done
bash "$root/scripts/verify-app.sh" --dry-run "$app" >/dev/null
/usr/libexec/PlistBuddy -c 'Set :TuckBuildMode distribution' "$app/Contents/Info.plist"
if bash "$root/scripts/verify-app.sh" --dry-run "$app" >"$work/rejected" 2>&1; then
  echo 'Verification unexpectedly accepted a single-architecture distribution bundle.' >&2
  exit 1
fi
grep -Fq 'Expected arm64 and x86_64' "$work/rejected"
