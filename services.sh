# usage: services.sh BRANCH...  - runs all package tests of each branch, the way the project's own CI does
step() { echo "[$(date +%H:%M:%S)] $*"; }
for b in "$@"; do
  cd "$GITHUB_WORKSPACE"; git fetch -q origin "+refs/heads/feature/$b:refs/remotes/origin/feature/$b"
  w="$RUNNER_TEMP/services"; [ -d "$w" ] || git worktree add -q --detach "$w" "origin/feature/$b"
  cd "$w"; git checkout -q --force --detach "origin/feature/$b"; step "$b at $(git log -1 --format='%h %s')"
  swift build --package-path MC1Services --build-tests > "$RUNNER_TEMP/ui.txt" 2>&1; grep -E "error:|Build complete" "$RUNNER_TEMP/ui.txt" | sort -u | head
  for try in 1 2; do
    swift test --package-path MC1Services --no-parallel --skip-build > "$RUNNER_TEMP/ui.txt" 2>&1 & p=$!
    ( sleep 600; pkill -9 -f "MC1ServicesPackageTests|swiftpm-testing-helper|swift-test" ) & k=$!; wait $p; kill $k 2>/dev/null
    grep -E "Test run with|recorded an issue" "$RUNNER_TEMP/ui.txt" | tail -12 | cut -c1-300
    grep -q "Test run with" "$RUNNER_TEMP/ui.txt" && break; step "hung, trying again"
  done
done; step "finished"
