P="$RUNNER_TEMP/packages"; ls "$P" "$P/checkouts" "$P/artifacts" 2>&1 | head -60; du -sh "$P"/* 2>/dev/null; tail -5 "$RUNNER_TEMP/build.txt"
env | cut -d= -f1 | sort | tr '\n' ' '; echo
ls -la ~/Library/Caches/org.swift.swiftpm 2>&1 | head; ls -la ~/Library/Caches/org.swift.swiftpm/artifacts 2>&1 | head
cd "$RUNNER_TEMP/carplay"
( xcodebuild -resolvePackageDependencies -project MC1.xcodeproj -scheme MC1 -clonedSourcePackagesDirPath "$P" > "$OUT/resolve.txt" 2>&1; echo "resolve exit $?" ) &
for i in 1 2 3 4 5 6 7 8 9; do sleep 20; pgrep -x xcodebuild > /dev/null || break; done
x=$(pgrep -x xcodebuild | head -1); if [ -n "$x" ]; then
  echo "still resolving after 3 minutes"; ps -axo pid,ppid,etime,stat,command | grep -iE "xcodebuild|git|curl|swift|security|SecurityAgent|make" | grep -v grep | cut -c1-200
  lsof -nP -p "$x" 2>/dev/null | grep -iE "TCP|artifact|download|tmp" | head -20
  sample "$x" 3 -mayDie 2>/dev/null | grep -E "^ +[0-9+!:| ]+ [0-9]+ " | grep -vE "mach_msg|kevent|workq" | tail -60 | cut -c1-200
  screencapture -x "$OUT/mac.png"; pkill -9 -x xcodebuild
fi
u=$(grep -oE 'https://[^"]*xcframework[^"]*zip' "$P"/checkouts/maplibre*/Package.swift | head -1); echo "artifact $u"
curl -sSL -m 120 -o /tmp/a.zip -w "%{http_code} %{size_download} bytes %{time_total}s\n" "$u"
tail -15 "$OUT/resolve.txt"
