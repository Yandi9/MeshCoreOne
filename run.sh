t="$RUNNER_TEMP/tap"
$t 453 323; sleep 1; $t 578 308; sleep 1; screencapture -x "$OUT/clean.png"
A=/Applications/Xcode_27.1.app/Contents
echo "== who mentions it"; for d in "$A/Applications/DeviceHub.app/Contents" "$A/SharedFrameworks/DVTDeviceKit.framework" "$A/SharedFrameworks/SimulatorKit.framework" "$A/SharedFrameworks/DeviceKit.framework" "$A/PlugIns" "$A/Developer/Library/PrivateFrameworks" /Library/Developer/PrivateFrameworks; do grep -rl "CarPlay" "$d" 2>/dev/null | head -8; done
mdfind "kMDItemFSName == '*CarPlay*'" | head; find / -iname "*CarPlay*Simulator*" -not -path "/System/Volumes/*" 2>/dev/null | head
for f in $(grep -rl "CarPlay Simulator" "$A/Applications/DeviceHub.app/Contents" "$A/SharedFrameworks" "$A/PlugIns" "$A/Frameworks" 2>/dev/null | head -5); do echo "-- $f"; strings -a "$f" | grep -iE "carplay" | sort -u | head -40; done
