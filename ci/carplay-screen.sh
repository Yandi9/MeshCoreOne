#!/bin/bash
# Builds the app signed for the simulator (that applies the CarPlay entitlement), opens the simulator's
# car screen and takes pictures of it. Everything it learns goes to $RUNNER_TEMP/shots.
set -u
out="$RUNNER_TEMP/shots"; mkdir -p "$out"; exec > >(tee "$out/log.txt") 2>&1
app_id=io.pocketmeshtest.app
cd "$RUNNER_TEMP/carplay" || exit 1
xcodebuild build -project MC1.xcodeproj -scheme MC1 -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$RUNNER_TEMP/derived-signed" -clonedSourcePackagesDirPath "$RUNNER_TEMP/packages" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY="-" COMPILER_INDEX_STORE_ENABLE=NO > "$out/build.txt" 2>&1
grep -E "BUILD (SUCCEEDED|FAILED)|error:" "$out/build.txt" | head -20
app=$(find "$RUNNER_TEMP/derived-signed/Build/Products" -maxdepth 2 -name "*.app" -not -name "*Tests*" | head -1)
echo "app: $app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | head -c 2000; echo
otool -X -s __TEXT __entitlements "$app/$(defaults read "$app/Info.plist" CFBundleExecutable)" | head -3
echo "== tools"; xcrun simctl help 2>&1 | head -80; xcrun simctl help io 2>&1 | head -80; xcrun simctl help ui 2>&1 | head -40
ls "$(xcode-select -p)/Applications" "$(xcode-select -p)/../Applications" /Applications 2>/dev/null
xcrun simctl boot "$SIM_ID" 2>/dev/null; xcrun simctl bootstatus "$SIM_ID" -b | tail -1
xcrun simctl install "$SIM_ID" "$app"
xcrun simctl privacy "$SIM_ID" grant location "$app_id"; xcrun simctl privacy "$SIM_ID" grant siri "$app_id"
xcrun simctl location "$SIM_ID" set 37.7749,-122.4194
defaults write com.apple.iphonesimulator CarPlay -bool YES
defaults write com.apple.iphonesimulator CarPlayExtraOptions -bool YES
for host in Simulator "Device Hub" DeviceHub; do
  if open -a "$host" --args -CurrentDeviceUDID "$SIM_ID" 2>/dev/null; then echo "opened $host"; break; fi
done
sleep 20
osascript -e 'tell application "System Events" to get name of every process whose background only is false'
echo "== menus of $host"
osascript <<A
tell application "System Events" to tell process "$host"
  set out to ""
  repeat with b in menu bar items of menu bar 1
    set out to out & linefeed & (name of b)
    try
      repeat with m in menu items of menu 1 of b
        set out to out & linefeed & "  " & (name of m)
        try
          repeat with s in menu items of menu 1 of m
            set out to out & linefeed & "    " & (name of s)
          end repeat
        end try
      end repeat
    end try
  end repeat
  return out
end tell
A
echo "== CarPlay display"
osascript <<A
tell application "System Events" to tell process "$host"
  click menu item "CarPlay" of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1
end tell
A
sleep 15
xcrun simctl io "$SIM_ID" enumerate | head -120
xcrun simctl launch "$SIM_ID" "$app_id" -screenshotMode
sleep 20
xcrun simctl io "$SIM_ID" screenshot "$out/phone.png"
for d in external carplay; do xcrun simctl io "$SIM_ID" screenshot --display=$d "$out/$d.png"; done
screencapture -x "$out/mac.png"
osascript -e "tell application \"System Events\" to tell process \"$host\" to get {name, position, size} of every window"
ls -la "$out"
