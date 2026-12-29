set -u; step() { echo "[$(date +%H:%M:%S)] $*"; }
cd "$GITHUB_WORKSPACE"
git fetch -q origin +refs/heads/feature/carplay:refs/remotes/origin/feature/carplay
[ -d "$RUNNER_TEMP/carplay" ] || git worktree add --detach "$RUNNER_TEMP/carplay" origin/feature/carplay
cd "$RUNNER_TEMP/carplay"; git log -1 --format='%h %s'; make generate > "$OUT/generate.txt" 2>&1
step "build"
xcodebuild build -project MC1.xcodeproj -scheme MC1 -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$RUNNER_TEMP/derived" -clonedSourcePackagesDirPath "$RUNNER_TEMP/packages" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY="-" COMPILER_INDEX_STORE_ENABLE=NO > "$RUNNER_TEMP/build.txt" 2>&1
step "built"
grep -E "BUILD (SUCCEEDED|FAILED)|error:" "$RUNNER_TEMP/build.txt" | head -20
app="$RUNNER_TEMP/derived/Build/Products/Debug-iphonesimulator/MC1.app"
rm -rf "$RUNNER_TEMP/carplay.app"; cp -R "$app" "$RUNNER_TEMP/carplay.app"
strings - "$app/MC1" | grep -A1 "carplay-communication" | head
step "boot"
xcrun simctl boot "$SIM_ID" 2>/dev/null; xcrun simctl bootstatus "$SIM_ID" -b | tail -1
step "install"
xcrun simctl install "$SIM_ID" "$RUNNER_TEMP/carplay.app"
for s in location siri; do xcrun simctl privacy "$SIM_ID" grant $s io.pocketmeshtest.app; done
xcrun simctl location "$SIM_ID" set 37.7749,-122.4194
defaults find CarPlay 2>/dev/null | head -20; defaults read com.apple.dt.DeviceHub 2>/dev/null | head -60
step "open Device Hub"
open -a DeviceHub; sleep 25
step "menus"
osascript "$RUNNER_TEMP/try-in/menus.applescript" DeviceHub
step "files"
dh=$(xcode-select -p)/../Applications/DeviceHub.app; [ -d "$dh" ] || dh=$(mdfind "kMDItemFSName == DeviceHub.app" | head -1); echo "$dh"
grep -rliE "carplay" "$dh/Contents" 2>/dev/null | head -20
screencapture -x "$OUT/mac.png"
