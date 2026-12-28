#!/bin/bash
# usage: feature-check.sh build|test NAME [extra xcodebuild test arguments]
# Works on the checkout in $RUNNER_TEMP/NAME and keeps logs in $RUNNER_TEMP/logs.
set -u
action=$1 name=$2; shift 2
logs="$RUNNER_TEMP/logs"; mkdir -p "$logs"; cd "$RUNNER_TEMP/$name" || exit 1
common=(-project MC1.xcodeproj -scheme MC1 -destination "platform=iOS Simulator,id=$SIM_ID"
  -derivedDataPath "$RUNNER_TEMP/derived-$name" -clonedSourcePackagesDirPath "$RUNNER_TEMP/packages")
joined() { awk '!seen[$0]++' | cut -c1-400 | head -30 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}'; }

if [ "$action" = build ]; then
  make generate > "$logs/$name-generate.log" 2>&1
  xcodebuild build-for-testing "${common[@]}" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
    COMPILER_INDEX_STORE_ENABLE=NO > "$logs/$name-build.log" 2>&1
  if grep -q "TEST BUILD SUCCEEDED" "$logs/$name-build.log"; then
    echo "::notice::$name: the app and its tests build%0A$(grep -E 'warning:' "$logs/$name-build.log" | grep -E 'DeviceSync|AppleMaps|AppleBasemap|State/AppState' | joined)"
  else
    echo "::error::$name: BUILD FAILED%0A$(grep -E 'error:' "$logs/$name-build.log" | joined)"; exit 1
  fi
else
  log="$logs/$name-$(date +%s)-test.log"
  xcodebuild test-without-building "${common[@]}" "$@" \
    -parallel-testing-enabled NO -collect-test-diagnostics never > "$log" 2>&1
  status=$?
  echo "::notice::$name: $* exit $status%0A$(grep -E 'Test run with' "$log" | tail -1)%0A$(grep -E 'recorded an issue' "$log" | joined | cut -c1-3000)"
  exit $status
fi
