. ./lib.sh
for c in "power on" "geometry 800x480@2" "geometry 720x480"; do echo "-- $c"; limited 25 xcrun simctl io "$SIM_ID" screenConfig --display=wireless0 $c 2>&1 | tail -3; done
sleep 4; simctl io "$SIM_ID" enumerate | grep -A24 "(3) Wireless"
simctl io "$SIM_ID" enumerate | grep -c "IOSurface port"
car car1
"$RUNNER_TEMP/carplaytool" "$SIM_ID" "$D" off | tail -1; sleep 4; "$RUNNER_TEMP/carplaytool" "$SIM_ID" "$D" | tail -1; sleep 12
simctl io "$SIM_ID" enumerate | grep -c "IOSurface port"; car car2
simctl spawn "$SIM_ID" log show --last 40s --style compact --predicate 'process == "carkitd" OR (process == "SpringBoard" AND (eventMessage CONTAINS[c] "carplay" OR eventMessage CONTAINS[c] "CADisplay" OR eventMessage CONTAINS[c] "Wireless")) OR (process == "backboardd" AND eventMessage CONTAINS[c] "display")' 2>/dev/null | cut -c1-260 | tail -60
