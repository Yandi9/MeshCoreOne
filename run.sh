clang -fobjc-arc -framework Foundation carplay.m -o "$RUNNER_TEMP/carplaytool" 2>&1 | grep -E "error" ; D=$(xcode-select -p)
simctl() { xcrun simctl "$@"; }
simctl launch "$SIM_ID" io.pocketmeshtest.app -screenshotMode; sleep 12
"$RUNNER_TEMP/carplaytool" "$SIM_ID" "$D"; sleep 15
simctl io "$SIM_ID" enumerate | grep -A14 "(3) Wireless"
for d in wireless0 3 Wireless external; do timeout 40 xcrun simctl io "$SIM_ID" screenshot --display=$d "$OUT/car-$d.png" 2>&1 | tail -2 & p=$!; ( sleep 40; kill $p 2>/dev/null ) & wait $p; done
simctl io "$SIM_ID" screenshot "$OUT/phone.png" 2>&1 | tail -1
simctl spawn "$SIM_ID" launchctl list | grep -iE "carplay|car" | head
simctl spawn "$SIM_ID" log show --last 1m --style compact --predicate 'process CONTAINS[c] "CarPlay" OR (process == "MC1" AND eventMessage CONTAINS[c] "carplay")' 2>/dev/null | tail -25 | cut -c1-220
echo "== touch input"; nm -gU "$D/../SharedFrameworks/SimulatorKit.framework/SimulatorKit" 2>/dev/null | grep -iE "indigo.*(target|mouse|touch|digitizer)|LegacyHID.*(init|send)" | head -40
screencapture -x "$OUT/mac.png"
