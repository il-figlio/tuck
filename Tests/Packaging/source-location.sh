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
