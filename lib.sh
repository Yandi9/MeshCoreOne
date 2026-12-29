D=$(xcode-select -p); app_id=io.pocketmeshtest.app
simctl() { xcrun simctl "$@"; }
limited() { local s=$1; shift; "$@" & local p=$!; ( sleep $s; kill $p 2>/dev/null ) & wait $p; }
car() { limited 40 xcrun simctl io "$SIM_ID" screenshot --display=wireless0 "$OUT/$1.png" 2>&1 | grep -vE "Detected|Wrote" | tail -2; }
