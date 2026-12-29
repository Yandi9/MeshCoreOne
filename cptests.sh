. ./lib.sh; step() { echo "[$(date +%H:%M:%S)] $*"; }
simctl shutdown "$SIM_ID"; simctl erase "$SIM_ID"; simctl boot "$SIM_ID"; simctl bootstatus "$SIM_ID" -b | tail -1
cd "$RUNNER_TEMP/carplay"; git fetch -q origin +refs/heads/feature/carplay:refs/remotes/origin/feature/carplay; git checkout -q --force --detach origin/feature/carplay; git log -1 --format='%h %s'; make generate > /dev/null 2>&1
tests=$(python3 - <<'P'
import pathlib, re
print(" ".join(f"-only-testing:MC1Tests/{n}" for p in pathlib.Path("MC1Tests").rglob("*.swift") for n in re.findall(r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:final )?(?:struct|class|actor) (\w+Tests)\b", p.read_text(), re.M) if n.startswith(("NearbyNode", "CarPlay", "SiriKit", "CommunicationNotification", "NotificationQuickReply"))))
P
); echo "$tests"
step "build and test"
xcodebuild test -project MC1.xcodeproj -scheme MC1 -destination "platform=iOS Simulator,id=$SIM_ID" -derivedDataPath "$RUNNER_TEMP/derived" \
  -clonedSourcePackagesDirPath "$RUNNER_TEMP/packages" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY="-" COMPILER_INDEX_STORE_ENABLE=NO \
  -parallel-testing-enabled NO -collect-test-diagnostics never $tests > "$RUNNER_TEMP/ui.txt" 2>&1
step "done"; grep -E "error:|TEST (SUCCEEDED|FAILED)|Test run with|recorded an issue|✘" "$RUNNER_TEMP/ui.txt" | sort -u | cut -c1-400 | head -40; tail -c 400000 "$RUNNER_TEMP/ui.txt" | gzip > "$OUT/tests.log.gz"
