. ./lib.sh; tool() { "$RUNNER_TEMP/carplaytool" "$SIM_ID" "$D" "$@" | tail -1; }
geo() { limited 25 xcrun simctl io "$SIM_ID" screenConfig --display=wireless0 "$@" 2>&1 | tail -1; }
simctl shutdown "$SIM_ID"; simctl boot "$SIM_ID"; simctl bootstatus "$SIM_ID" -b | tail -1; date
geo power on; geo geometry 800x480@2; tool; sleep 25; car car1
simctl spawn "$SIM_ID" launchctl list | grep -iE "carplay|carkit"
simctl launch "$SIM_ID" $app_id -screenshotMode; sleep 15; car car2
geo geometry 1920x720@2; sleep 10; car car3
simctl io "$SIM_ID" enumerate | grep -B12 -A9 "IOSurface port" | grep -E "Class|width|height|Port"
simctl spawn "$SIM_ID" log show --last 90s --style compact --predicate 'process == "carkitd" OR process == "CarPlay" OR (process == "SpringBoard" AND eventMessage CONTAINS[c] "carplay")' > "$OUT/syslog.txt" 2>&1; wc -l "$OUT/syslog.txt"; grep -iE "scene|display|connect|session|screen" "$OUT/syslog.txt" | grep -v "compose failure" | cut -c1-240 | tail -50
