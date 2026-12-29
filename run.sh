dh=/Applications/Xcode_27.1.app/Contents/Applications/DeviceHub.app
strings -a "$dh/Contents/MacOS/DeviceHub" | grep -iE "carplay|externalDisplay|external display|displayMenu" | sort -u | head -60
echo "== frameworks"; find /Applications/Xcode_27.1.app/Contents -name "*.framework" -maxdepth 4 | grep -iE "device|simul" | head -20
grep -rlI "CarPlay" "$dh/Contents/Resources" 2>/dev/null | head; find "$dh/Contents" -name "*.loctable" -o -name "*.strings" | head
for f in $(find "$dh/Contents" -name "*.loctable" | head -5); do plutil -convert xml1 -o - "$f" 2>/dev/null | grep -iE "carplay|external" | sort -u | head -20; done
echo "== defaults"; defaults domains | tr ',' '\n' | grep -iE "device|simul"; defaults read com.apple.iphonesimulator 2>/dev/null | head -40; defaults read com.apple.dt.DeviceHub 2>/dev/null | head -60
echo "== accessibility"
osascript -e 'tell application "Device Hub" to activate' ; sleep 2
osascript -e 'tell application "System Events" to get {name, frontmost, UI elements enabled} of (first process whose frontmost is true)' -e 'tell application "System Events" to UI elements enabled'
osascript -e 'tell application "System Events" to tell process "DeviceHub" to get {count of windows, count of menu bars, count of UI elements}'
osascript -e 'tell application "System Events" to tell process "Finder" to get name of menu bar items of menu bar 1'
osascript -e 'tell application "System Events" to get {name, count of menu bars} of every process whose background only is false'
osascript menus.applescript DeviceHub | head -120
screencapture -x "$OUT/mac.png"
