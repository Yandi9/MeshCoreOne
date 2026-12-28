"""Reports tests that fail on a feature branch but pass on the unchanged code."""
import os, pathlib, re, sys

LOGS = pathlib.Path(os.environ["RUNNER_TEMP"]) / "logs"
NAME = r'[✔✘] Test (?!run with|case passing)"?(.+?)"? (?:with \d+ test cases? )?%s after'

def read(name):
    text = "\n".join(p.read_text(errors="replace") for p in sorted(LOGS.glob(f"{name}-*-test.log")))
    find = lambda verb: {m.group(1) for m in re.finditer(NAME % verb, text)}
    started = [m.group(1) for m in re.finditer(r'Test (?!run|case)"?(.+?)"? started', text)]
    return dict(text=text, passed=find("passed"), failed=find("failed"), started=started)

def message(level, lines):
    print(f"::{level}::" + "%0A".join(line.replace("%", "%25") for line in lines))

runs = {name: read(name) for name in ("unchanged", "device-sync", "apple-maps-style")}
for name, run in runs.items():
    stuck = [t for t in run["started"] if t not in run["passed"] | run["failed"]]
    message("notice", [f"{name}: {len(run['passed'])} passed, {len(run['failed'])} failed", f"not finished: {stuck[-3:]}"])
base, status = runs["unchanged"], 0
for name in ("device-sync", "apple-maps-style"):
    run = runs[name]
    new = sorted(run["failed"] & (base["passed"] - base["failed"]) - run["passed"])
    unknown = sorted(run["failed"] - base["passed"] - base["failed"])
    lines = [f"{name}: {len(new)} fail here but pass on the unchanged code; {len(unknown)} fail here and did not run there"]
    for test in new + unknown:
        why = re.search(r'Test "?' + re.escape(test) + r'"? recorded an issue.*', run["text"])
        lines.append("- " + (why.group(0) if why else test)[:300])
    message("error" if new else "notice", lines[:50])
    status |= bool(new)
message("notice", ["Failing on the unchanged code:"] + sorted(base["failed"])[:80])
sys.exit(status)
