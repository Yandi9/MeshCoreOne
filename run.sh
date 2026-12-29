. ./lib.sh; tool() { "$RUNNER_TEMP/carplaytool" "$SIM_ID" "$D" "$@" | tail -1; }
simctl list runtimes | grep iOS
simctl shutdown "$SIM_ID"; simctl boot "$SIM_ID"; simctl bootstatus "$SIM_ID" -b | tail -1
p=$(xcrun simctl getenv "$SIM_ID" SIMULATOR_EXTENDED_DISPLAY_PROPERTIES); echo "file: $p"; ls -la "$p" 2>&1 | tail -1
if [ -n "$p" ]; then mkdir -p "$(dirname "$p")"; plutil -create xml1 "$p"; plutil -insert stark -bool true "$p"; plutil -insert hasTouchScreen -bool true "$p"; cat "$p"; fi
limited 25 xcrun simctl io "$SIM_ID" screenConfig --display=external-0 geometry 800x480@2 | tail -1; tool; limited 25 xcrun simctl io "$SIM_ID" screenConfig --display=external-0 power on | tail -1
for i in 1 2 3; do sleep 12; limited 30 xcrun simctl io "$SIM_ID" screenshot --display=external-0 "$OUT/tv$i.png" 2>&1 | grep -vE "Detected|Wrote"; simctl spawn "$SIM_ID" launchctl list | grep -iE "CarPlay|carkit" | tr '\n' ' '; echo; done
simctl spawn "$SIM_ID" log show --last 60s --style compact --predicate 'process == "CarPlay" OR process == "carkitd" OR (process == "backboardd" AND eventMessage CONTAINS "car display")' 2>&1 | grep -v "compose failure" > "$OUT/carlog.txt"; grep -iE "car display|unrecognized|exception|session|crash" "$OUT/carlog.txt" | cut -c1-230 | sort | uniq | tail -25
ls ~/Library/Logs/DiagnosticReports | grep -i carplay | tail -3
f=$(ls -t ~/Library/Logs/DiagnosticReports/CarPlay* 2>/dev/null | head -1); [ -n "$f" ] && grep -oE '"(reason|composed_message|description)" *: *"[^"]*"' "$f" | head -5
tool off > /dev/null; [ -n "$p" ] && rm -f "$p"
echo "##### Maps"; bash maps.sh
