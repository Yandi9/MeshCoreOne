#!/bin/bash
# usage: full-runs.sh NAME  - NAME is "dev" (the project's own, unchanged) or a feature branch.
# Runs all package tests five times and records how often they pass, fail, or hang, and where they hang.
set -u
name=$1; logs="$RUNNER_TEMP/logs"; mkdir -p "$logs"; w="$RUNNER_TEMP/shared"
say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$logs/summary.txt"; }
git fetch -q https://github.com/MeshCore-One/MeshCoreOne.git dev; dev=$(git rev-parse FETCH_HEAD)
if [ "$name" = dev ]; then git fetch -q origin feature/device-sync; ref=$(git merge-base FETCH_HEAD "$dev"); else git fetch -q origin "feature/$name"; ref=$(git rev-parse FETCH_HEAD); fi
git worktree add -q --detach "$w" "$ref"; cd "$w"; say "$name at $(git log -1 --format='%h %s')"
swift build --package-path MC1Services --build-tests > "$logs/build.txt" 2>&1 || { say "build failed"; grep "error:" "$logs/build.txt" | head | tee -a "$logs/summary.txt"; exit 0; }
say "built"
for i in 1 2 3 4 5; do
  # Through a terminal, so that every line is written at once and the last one shows where it hangs.
  script -q "$logs/run-$i.txt" swift test --package-path MC1Services --no-parallel --skip-build > /dev/null 2>&1 < /dev/null & p=$!
  for s in $(seq 96); do sleep 5; kill -0 $p 2>/dev/null || break; done
  if kill -0 $p 2>/dev/null; then
    say "run $i: hung. Last line: $(tail -1 "$logs/run-$i.txt" | cut -c1-250)"
    for q in $(pgrep -f "MC1ServicesPackageTests|swiftpm-testing-helper"); do sample "$q" 3 -file "$logs/hang-$i-$q.txt" > /dev/null 2>&1; done
    pkill -9 -f "MC1ServicesPackageTests|swiftpm-testing-helper|swift-test"; sleep 3
  else
    say "run $i: $(grep -aE 'Test run with' "$logs/run-$i.txt" | tail -1)"; grep -a "recorded an issue" "$logs/run-$i.txt" | cut -c1-300 | tee -a "$logs/summary.txt"
  fi
done
say finished
