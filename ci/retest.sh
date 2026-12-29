#!/bin/bash
# usage: retest.sh  - runs all package tests of feature/carplay again, then repeats one test that failed once,
# on that branch and on the project's own dev, to see whether it also fails without our changes.
set -u
logs="$RUNNER_TEMP/logs"; mkdir -p "$logs"; w="$RUNNER_TEMP/shared"
say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$logs/summary.txt"; }
limited() { local s=$1; shift; "$@" & local p=$!; ( sleep "$s"; pkill -9 -f "MC1ServicesPackageTests|swiftpm-testing-helper|swift-test" ) & local k=$!; wait $p; local r=$?; pkill -P $k 2>/dev/null; kill $k 2>/dev/null; return $r; }
repeat() {
  local name=$1 bad=0 none=0
  for i in $(seq 150); do
    limited 60 swift test --package-path MC1Services --no-parallel --skip-build --filter MessageServiceACKFinalizationTests > "$logs/one.txt" 2>&1
    if ! grep -q "Test run with" "$logs/one.txt"; then none=$((none + 1)); elif ! grep -q "✔ Test run with" "$logs/one.txt"; then bad=$((bad + 1)); grep -E "recorded an issue" "$logs/one.txt" | cut -c1-300 >> "$logs/$name-failures.txt"; fi
  done
  say "$name: 150 repeats, $bad failed, $none did not finish. $(grep -E 'Test run with' "$logs/one.txt")"
}
git fetch -q origin +refs/heads/feature/carplay:refs/remotes/origin/feature/carplay
git fetch -q https://github.com/MeshCore-One/MeshCoreOne.git dev && dev=$(git rev-parse FETCH_HEAD)
git worktree add -q --detach "$w" origin/feature/carplay; cd "$w"
say "carplay at $(git log -1 --format='%h %s')"
swift build --package-path MC1Services --build-tests > "$logs/build-carplay.txt" 2>&1 || { say "carplay build failed"; exit 0; }
done_runs=0
for i in 1 2 3 4; do
  limited 600 swift test --package-path MC1Services --no-parallel --skip-build > "$logs/full-$i.txt" 2>&1
  say "carplay full run $i: $(grep -E 'Test run with' "$logs/full-$i.txt" || echo 'hung and was stopped')"; grep "recorded an issue" "$logs/full-$i.txt" | cut -c1-300 | tee -a "$logs/summary.txt"
  grep -q "Test run with" "$logs/full-$i.txt" && done_runs=$((done_runs + 1)); [ $done_runs = 2 ] && break
done
repeat carplay
base=$(git merge-base HEAD "$dev"); git checkout -q --force --detach "$base"; say "dev at $(git log -1 --format='%h %s')"
swift build --package-path MC1Services --build-tests > "$logs/build-dev.txt" 2>&1 || { say "dev build failed"; exit 0; }
repeat dev
say finished
