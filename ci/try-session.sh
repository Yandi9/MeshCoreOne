#!/bin/bash
# Runs run.sh from each new commit on ci/try-in and pushes its output folder to ci/try-out.
# Ends after 50 minutes without a new script, or when run.sh creates "$OUT/stop".
set -u
export OUT="$RUNNER_TEMP/try-out"; in="$RUNNER_TEMP/try-in"; mkdir -p "$OUT"
remote="https://x-access-token:${TOKEN}@github.com/${GITHUB_REPOSITORY}"
git -C "$OUT" init -q -b ci/try-out
last="" idle=$(date +%s)
save() {
  find "$OUT" -path "$OUT/.git" -prune -o -type f -size +15M -print -delete
  git -C "$OUT" add -A
  git -C "$OUT" -c user.name=ci -c user.email=ci@localhost commit -q --allow-empty -m "$1"
  git -C "$OUT" push -q -f "$remote" ci/try-out
}
echo "ready $(date)" > "$OUT/log.txt"; save "ready"
while [ $(( $(date +%s) - idle )) -lt 3000 ]; do
  now=$(git ls-remote origin refs/heads/ci/try-in | cut -f1)
  if [ -n "$now" ] && [ "$now" != "$last" ]; then
    last=$now
    git fetch -q origin ci/try-in; rm -rf "$in"; mkdir -p "$in"; git archive FETCH_HEAD | tar -x -C "$in"
    echo "running $now"
    find "$OUT" -mindepth 1 -maxdepth 1 -not -name .git -exec rm -rf {} +
    ( cd "$in" && bash run.sh ) > "$OUT/log.txt" 2>&1
    echo "exit $?" >> "$OUT/log.txt"
    save "done $now"
    [ -e "$OUT/stop" ] && exit 0
    idle=$(date +%s)
  fi
  sleep 8
done
