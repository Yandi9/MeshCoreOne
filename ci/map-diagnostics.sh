#!/bin/bash
# Runs ci/diagnostics/MapDiagnosticsTests.swift against feature/apple-maps-style and keeps its report and pictures.
set -u
branch=apple-maps-style work="$RUNNER_TEMP/shared"
rm -rf /tmp/mc1-map-diagnostics
git fetch -q origin "+refs/heads/feature/$branch:refs/remotes/origin/feature/$branch"
[ -d "$work" ] || git worktree add --detach "$work" "origin/feature/$branch"
git -C "$work" checkout -q --force --detach "origin/feature/$branch"
cp ci/diagnostics/MapDiagnosticsTests.swift "$work/MC1Tests/Views/Map/"
ln -sfn "$work" "$RUNNER_TEMP/$branch"; mkdir -p "$RUNNER_TEMP/derived-shared"
ln -sfn "$RUNNER_TEMP/derived-shared" "$RUNNER_TEMP/derived-$branch"
ci/feature-check.sh build "$branch" && TEST_MINUTES=10 ci/feature-check.sh test "$branch" -only-testing:MC1Tests/MapDiagnosticsTests
rm -f "$work/MC1Tests/Views/Map/MapDiagnosticsTests.swift"
mkdir -p "$RUNNER_TEMP/logs/map-diagnostics"; cp /tmp/mc1-map-diagnostics/* "$RUNNER_TEMP/logs/map-diagnostics/" && head -60 /tmp/mc1-map-diagnostics/views.txt
