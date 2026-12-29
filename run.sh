. ./lib.sh
simctl io "$SIM_ID" enumerate | grep -B1 -A14 "IOSurface port" | head -60
car car1; for d in 3 external Wireless; do limited 40 xcrun simctl io "$SIM_ID" screenshot --display=$d "$OUT/car-$d.png" 2>&1 | tail -1; done
ls -la "$OUT"
nm -g "$D/../SharedFrameworks/SimulatorKit.framework/SimulatorKit" 2>/dev/null | grep -E " T .*(IndigoHID|init.*SimDeviceLegacy|SimDeviceLegacyHIDClient.*(fC|fc))" | head -40
