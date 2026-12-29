. ./lib.sh; tool() { "$RUNNER_TEMP/carplaytool" "$SIM_ID" "$D" "$@" | tail -1; }
python3 - <<'P'
import glob, json, os
fs = sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/CarPlay*.ips")), key=os.path.getmtime)
if fs:
    d = json.loads(open(fs[-1]).read().split("\n", 1)[1]); print(json.dumps(d.get("asi"))[:900])
    imgs = d["usedImages"]
    for f in (d.get("lastExceptionBacktrace") or [])[:14]: print("  ", imgs[f["imageIndex"]].get("name"), f.get("symbol"))
P
xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=18.0 -fobjc-arc -framework Foundation -dynamiclib shim.m -o "$RUNNER_TEMP/shim.dylib" && codesign -s - -f "$RUNNER_TEMP/shim.dylib"
rm -f ~/Library/Logs/DiagnosticReports/CarPlay*
simctl shutdown "$SIM_ID"; simctl boot "$SIM_ID"; simctl bootstatus "$SIM_ID" -b | tail -1
simctl install "$SIM_ID" "$RUNNER_TEMP/carplay.app"
p=$(xcrun simctl getenv "$SIM_ID" SIMULATOR_EXTENDED_DISPLAY_PROPERTIES); mkdir -p "$(dirname "$p")"; plutil -create xml1 "$p"; plutil -insert stark -bool true "$p"; plutil -insert hasTouchScreen -bool true "$p"
simctl spawn "$SIM_ID" launchctl setenv DYLD_INSERT_LIBRARIES "$RUNNER_TEMP/shim.dylib"
limited 25 xcrun simctl io "$SIM_ID" screenConfig --display=external-0 power on | tail -1; tool
for i in 1 2 3 4; do sleep 12; limited 30 xcrun simctl io "$SIM_ID" screenshot --display=external-0 "$OUT/tv$i.png" 2>&1 | grep -vE "Detected|Wrote"; simctl spawn "$SIM_ID" launchctl list | grep -iE "CarPlay|carkit" | tr '\n' ' '; echo; done
simctl spawn "$SIM_ID" log show --last 90s --style compact --predicate 'process == "CarPlay" OR process == "carkitd" OR (process == "backboardd" AND eventMessage CONTAINS "car display")' 2>&1 | grep -v "compose failure" > "$OUT/carlog.txt"; wc -l "$OUT/carlog.txt"; grep -iE "mc1shim|car display|unrecognized" "$OUT/carlog.txt" | cut -c1-230 | head -30
ls ~/Library/Logs/DiagnosticReports | grep -i carplay | wc -l
