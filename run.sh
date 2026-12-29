swiftc -O tap.swift -o "$RUNNER_TEMP/tap" 2>&1 | grep error; t="$RUNNER_TEMP/tap"
pkill -x SecurityAgent; osascript -e 'tell application "Device Hub" to activate'; sleep 2
n=0; for p in "300 15" "366 15" "245 15" "436 15" "874 57" "793 57"; do n=$((n+1)); $t $p; sleep 1.5; screencapture -x "$OUT/menu$n.png"; $t key 53; sleep 0.5; $t key 53; sleep 0.5; done
$t 924 57; sleep 2; screencapture -x "$OUT/panel.png"
