#!/bin/bash
# Runs run.sh from each new commit on ci/try-in and pushes its output folder to ci/try-out, once a minute
# while it runs and once more when it is done. A script gets 40 minutes, or what its file "minutes" says.
# Ends after 50 minutes without a new script, or when run.sh creates "$OUT/stop".
set -u
export OUT="$RUNNER_TEMP/try-out"; in="$RUNNER_TEMP/try-in"; mkdir -p "$OUT"
remote="https://x-access-token:${TOKEN}@github.com/${GITHUB_REPOSITORY}"
git -C "$OUT" init -q -b ci/try-out
last="" idle=$(date +%s)
save() {
  find "$OUT" -type f -size +15M ! -path "$OUT/.git/*" -print -delete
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
    limit=$(( $(cat "$in/minutes" 2>/dev/null || echo 40) * 60 )) start=$(date +%s)
    set -m; ( cd "$in" && exec bash run.sh ) < /dev/null > "$OUT/log.txt" 2>&1 & pid=$!; set +m
    while kill -0 $pid 2>/dev/null; do
      sleep 5; ran=$(( $(date +%s) - start ))
      if [ $ran -ge $limit ]; then
        echo "stopped after $((ran / 60)) minutes" >> "$OUT/log.txt"
        ps -axo pid,etime,%cpu,command | sort -k3 -rn | head -25 | cut -c1-220 >> "$OUT/log.txt"
        kill -TERM -- -$pid; sleep 5; kill -KILL -- -$pid 2>/dev/null
      elif [ $((ran % 60)) -lt 5 ]; then
        { echo "$((ran / 60)) minutes"; for f in "$RUNNER_TEMP"/build.txt "$RUNNER_TEMP"/ui.txt; do [ -f "$f" ] && echo "$f: $(wc -l < "$f") lines, $(tail -1 "$f" | cut -c1-200)"; done; } > "$OUT/progress.txt"
        save "running $now"
      fi
    done
    wait $pid; echo "exit $?" >> "$OUT/log.txt"
    save "done $now"
    [ -e "$OUT/stop" ] && exit 0
    idle=$(date +%s)
  fi
  sleep 8
done
