#!/bin/bash
# usage: feature-check.sh build|test|services NAME [extra xcodebuild test arguments]
# Works on the checkout in $RUNNER_TEMP/NAME and keeps logs in $RUNNER_TEMP/logs.
set -u
PS_COLUMNS=pid,etime,%cpu,command
action=$1 name=$2; shift 2
logs="$RUNNER_TEMP/logs"; mkdir -p "$logs"; cd "$RUNNER_TEMP/$name" || exit 1
common=(-project MC1.xcodeproj -scheme MC1 -destination "platform=iOS Simulator,id=$SIM_ID"
  -derivedDataPath "$RUNNER_TEMP/derived-$name" -clonedSourcePackagesDirPath "$RUNNER_TEMP/packages")
# Runs a command with its output in a log, shows progress every minute, and stops it after a limit.
logged() {
  local log=$1 minutes=$2; shift 2
  "$@" > "$log" 2>&1 & local pid=$! waited=0
  while kill -0 $pid 2>/dev/null; do
    sleep 10; waited=$((waited + 10))
    if [ $((waited % 60)) = 0 ]; then
      echo "$((waited / 60))m, $(wc -l < "$log" | tr -d ' ') lines: $(tail -1 "$log" | cut -c1-200)"
    fi
    if [ $waited -ge $((minutes * 60)) ]; then
      echo "::error::$name: stopped after $minutes minutes. Last lines:%0A$(tail -5 "$log" | cut -c1-300 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')%0ANot finished:%0A$(unfinished "$log")"
      ps -axo "$PS_COLUMNS" | sort -k3 -rn | head -15 | cut -c1-200
      pkill -P $pid; kill $pid; sleep 5; pkill -9 xcodebuild; return 124
    fi
  done
  wait $pid
}
unfinished() {
  python3 - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], errors="replace").read()
started = re.findall(r'Test (?!run|case)"?(.+?)"? started', text)
ended = set(re.findall(r'Test (?!run|case)"?(.+?)"? (?:with \d+ test cases? )?(?:passed|failed) after', text))
print("%0A".join(t for t in dict.fromkeys(started) if t not in ended)[:2000])
PY
}
joined() { awk '!seen[$0]++' | cut -c1-400 | head -30 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}'; }

if [ "$action" = build ]; then
  make generate > "$logs/$name-generate.log" 2>&1
  logged "$logs/$name-build.log" 40 xcodebuild build-for-testing "${common[@]}" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
    COMPILER_INDEX_STORE_ENABLE=NO
  if grep -q "TEST BUILD SUCCEEDED" "$logs/$name-build.log"; then
    echo "::notice::$name: the app and its tests build%0A$(grep -E 'warning:' "$logs/$name-build.log" | grep -E 'DeviceSync|AppleMaps|AppleBasemap|State/AppState' | joined)"
  else
    echo "::error::$name: BUILD FAILED%0A$(grep -E 'error:' "$logs/$name-build.log" | joined)"; exit 1
  fi
elif [ "$action" = services ]; then
  logged "$logs/$name-services-build.log" 45 swift build --package-path MC1Services --build-tests || exit 1
  status=0
  for filter in .; do
    log="$logs/$name-services-$( [ "$filter" = . ] && echo all || echo sync ).log"
    # The project's own CI also stops this after 8 minutes and tries once more, because it sometimes hangs.
    logged "$log" 9 swift test --package-path MC1Services --no-parallel --skip-build --filter "$filter"
    result=$?
    if [ $result = 124 ]; then
      pkill -9 -f "MC1ServicesPackageTests|swiftpm-testing-helper|swift-test"; sleep 3
      logged "$log" 12 swift test --package-path MC1Services --no-parallel --skip-build --filter "$filter"; result=$?
    fi
    [ $result = 0 ] || status=1
    echo "::notice::$name service tests ($filter)%0A$(grep -E 'Test run with' "$log" | tail -1)%0A$(grep -E 'recorded an issue|error:' "$log" | joined | cut -c1-3000)"
  done
  exit $status
else
  log="$logs/$name-$(date +%s)-test.log"
  logged "$log" "${TEST_MINUTES:-50}" xcodebuild test-without-building "${common[@]}" "$@" \
    -parallel-testing-enabled NO -collect-test-diagnostics never
  status=$?
  echo "::notice::$name: $* exit $status%0A$(grep -E 'Test run with' "$log" | tail -1)%0A$(grep -E 'recorded an issue' "$log" | joined | cut -c1-3000)"
  exit $status
fi
