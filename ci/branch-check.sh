#!/bin/bash
# usage: branch-check.sh BRANCH TESTPREFIX[,TESTPREFIX...]
# Checks out origin/feature/BRANCH in the shared checkout, then lints, builds and tests it.
set -u
branch=$1 prefixes=$2
work="$RUNNER_TEMP/shared"; logs="$RUNNER_TEMP/logs"; mkdir -p "$logs"
git ls-remote --exit-code origin "refs/heads/feature/$branch" > /dev/null || { echo "::warning::feature/$branch is not uploaded yet"; exit 0; }
git fetch -q origin "+refs/heads/feature/$branch:refs/remotes/origin/feature/$branch"
[ -d "$work" ] || git worktree add --detach "$work" "origin/feature/$branch"
git -C "$work" checkout -q --force --detach "origin/feature/$branch"
echo "$branch at $(git -C "$work" log -1 --format='%h %s')"
here=$PWD
( cd "$work"
  swiftgen config run --config swiftgen.yml > /dev/null
  if git diff --exit-code > "$logs/$branch-swiftgen.txt"; then echo "::notice::$branch: SwiftGen matches"; else
    echo "::error::$branch: SwiftGen differs"; git checkout -q .; fi
  if swiftlint lint --strict --quiet > "$logs/$branch-lint.txt" 2>&1; then echo "::notice::$branch: SwiftLint passes"; else
    echo "::error::$branch: SwiftLint%0A$(grep -E 'error:' "$logs/$branch-lint.txt" | head -20 | awk '{printf "%s%%0A", $0}')"; fi )
cd "$here"
ln -sfn "$work" "$RUNNER_TEMP/$branch"
ln -sfn "$RUNNER_TEMP/derived-shared" "$RUNNER_TEMP/derived-$branch"; mkdir -p "$RUNNER_TEMP/derived-shared"
ci/feature-check.sh build "$branch" || exit 1
tests=$(cd "$work" && python3 - "$prefixes" <<'P'
import pathlib, re, sys
names = set()
for path in pathlib.Path("MC1Tests").rglob("*.swift"):
    for name in re.findall(r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:final )?(?:struct|class|actor) (\w+)", path.read_text(), re.M):
        if any(name.startswith(p) for p in sys.argv[1].split(",")) and name.endswith("Tests"):
            names.add(name)
print(" ".join(f"-only-testing:MC1Tests/{n}" for n in sorted(names)))
P
)
echo "tests: $tests"
xcrun simctl shutdown all 2>/dev/null; xcrun simctl erase "$SIM_ID"; xcrun simctl boot "$SIM_ID"; xcrun simctl bootstatus "$SIM_ID" -b > /dev/null
TEST_MINUTES=25 ci/feature-check.sh test "$branch" $tests
status=$?
if ! git -C "$work" diff --quiet "$(git -C "$work" merge-base HEAD 8e8f316710b5056fae0296deccb62351e109976e 2>/dev/null || echo HEAD~1)" HEAD -- MC1Services MeshCore; then
  ci/feature-check.sh services "$branch" || status=1
fi
exit $status
