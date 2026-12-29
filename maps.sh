set -u; step() { echo "[$(date +%H:%M:%S)] $*"; }
rm -rf /tmp/mc1-legal-tap
cd "$GITHUB_WORKSPACE"; git fetch -q origin +refs/heads/feature/apple-maps-style:refs/remotes/origin/feature/apple-maps-style
[ -d "$RUNNER_TEMP/maps" ] || git worktree add --detach "$RUNNER_TEMP/maps" origin/feature/apple-maps-style
cd "$RUNNER_TEMP/maps"; git checkout -q --force --detach origin/feature/apple-maps-style; git log -1 --format='%h %s'
mkdir -p MC1UITests; cp "$RUNNER_TEMP/try-in/LegalTapUITests.swift" MC1UITests/
python3 - <<'P'
s=open("project.yml").read()
s=s.replace("\ntargets:\n","""
targets:
  MC1UITests:
    type: bundle.ui-testing
    platform: iOS
    sources: [MC1UITests]
    dependencies: [{target: MC1}]
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        PRODUCT_BUNDLE_IDENTIFIER: io.pocketmeshtest.uitests
        TEST_TARGET_NAME: MC1
""",1).replace("\nschemes:\n","""
schemes:
  LegalTap:
    build:
      targets: {MC1: all, MC1UITests: [test]}
    test:
      config: Debug
      targets: [MC1UITests]
""",1)
open("project.yml","w").write(s)
P
make generate > "$OUT/generate.txt" 2>&1
xcrun simctl bootstatus "$SIM_ID" -b | tail -1
xcrun simctl uninstall "$SIM_ID" io.pocketmeshtest.app
step "build and test"
xcodebuild test -project MC1.xcodeproj -scheme LegalTap -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$RUNNER_TEMP/derived" -clonedSourcePackagesDirPath "$RUNNER_TEMP/packages" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY="-" COMPILER_INDEX_STORE_ENABLE=NO \
  -parallel-testing-enabled NO -collect-test-diagnostics never > "$RUNNER_TEMP/ui.txt" 2>&1
grep -E "error:|TEST (SUCCEEDED|FAILED)|Executed" "$RUNNER_TEMP/ui.txt" | head -20; tail -40 "$RUNNER_TEMP/ui.txt" > "$OUT/tail.txt"
cp -R /tmp/mc1-legal-tap "$OUT/legal-tap"; cat /tmp/mc1-legal-tap/report.txt
