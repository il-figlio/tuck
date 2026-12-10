#!/bin/bash
# Breaks one snap-timing rule at a time in a copy of the package and requires
# `swift test` to fail for each. Prints one line per mutation and a final
# "killed N/M"; exits 0 only when every mutation is killed.
# Usage: scripts/mutation-check.sh [scratch-path]
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRATCH=${1:-/tmp/tuck-mutation-spm}
WORK=$(mktemp -d /tmp/tuck-mutation.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
K=Sources/TuckCore/KeyboardLifecycle.swift
F=Sources/TuckCore/FrameWrite.swift
# name|file|exact text|replacement
MUTATIONS=$(cat <<'EOF'
pairing window 0.5 s -> 0.1 s|K|timestamp - first.timestamp <= 0.5|timestamp - first.timestamp <= 0.1
landed tolerance 1 pt -> 50 pt|F|abs(frame.minX - wanted.minX) < 1, abs(frame.maxY - wanted.maxY) < 1|abs(frame.minX - wanted.minX) < 50, abs(frame.maxY - wanted.maxY) < 50
settle only when growing (build 19 rule)|F|if move, let settle {|if move, current.width < wanted.width, let settle {
move settle limit 1.0 s -> 0.5 s|F|moveSettleLimit: TimeInterval = 1.0|moveSettleLimit: TimeInterval = 0.5
no size-first write|F|sizeFirst = !visible.contains(beforeResize)|sizeFirst = false
no size resend after the move (build 20 rule)|F|if sizeFirst, move, let settle {|if sizeFirst, move, let settle, false {
EOF
)
total=0; killed=0
while IFS='|' read -r name which old new; do
  [ -n "$name" ] || continue
  total=$((total + 1))
  file=$K; [ "$which" = F ] && file=$F
  rm -rf "$WORK/pkg"; mkdir -p "$WORK/pkg"
  (cd "$ROOT" && tar -cf - Package.swift Sources Tests) | (cd "$WORK/pkg" && tar -xf -)
  if ! OLD="$old" NEW="$new" perl -0pi -e '$n = s/\Q$ENV{OLD}\E/$ENV{NEW}/g; END { exit($n == 1 ? 0 : 3) }' "$WORK/pkg/$file"; then
    echo "SURVIVED (text not found once in $file): $name"; continue
  fi
  if (cd "$WORK/pkg" && swift test --scratch-path "$SCRATCH" > "$WORK/test.log" 2>&1); then
    echo "SURVIVED: $name"
  elif grep -qE 'error: .*(cannot|expected|use of|no member)' "$WORK/test.log" && ! grep -q 'Executed [0-9]* tests' "$WORK/test.log"; then
    echo "SURVIVED (mutant did not compile): $name"
  else
    killed=$((killed + 1)); echo "killed: $name ($(grep -oE 'Executed [0-9]+ tests, with [0-9]+ failures?' "$WORK/test.log" | tail -1))"
  fi
done <<< "$MUTATIONS"
echo "killed $killed/$total"
[ "$killed" = "$total" ]
