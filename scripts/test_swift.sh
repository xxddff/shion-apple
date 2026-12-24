#!/usr/bin/env bash
set -euo pipefail

tmp_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
if [[ "${CAPTURE_SCREENSHOTS:-false}" == true ]]; then
  export SHION_RENDER_SNAPSHOTS_DIR="$tmp_dir/shion-ui-screenshots"
  mkdir -p "$SHION_RENDER_SNAPSHOTS_DIR"
fi

selected_pkgs="$(python3 - <<'PY'
import os, re, sys
from pathlib import Path

sys.path.insert(0, str(Path("scripts").resolve()))
import ci_plan

pattern = os.environ.get("SWIFT_FILTER", "")
if not pattern:
    print(os.environ.get("SWIFT_PACKAGES") or "Core Prose .")
    raise SystemExit(0)

suites, tests = ci_plan.discover_swift_tests(Path(".").resolve())
selected = []
for pkg in ("Core", "."):
    candidates = []
    for s_pkg, module, suite_path in suites:
        if s_pkg == pkg:
            candidates.append(f"{module}.{suite_path}/")
            candidates.append(f"{module}.{suite_path.replace('/', '.')}/")
    for t_pkg, module, suite_path, method, kind in tests:
        if t_pkg == pkg:
            suffix = "(_:)" if kind == "testing" else ""
            candidates.append(f"{module}.{suite_path}/{method}{suffix}")
            candidates.append(f"{module}.{suite_path.replace('/', '.')}/{method}{suffix}")
            if kind == "testing":
                candidates.append(f"{module}.{suite_path}/{method}()")
                candidates.append(f"{module}.{suite_path.replace('/', '.')}/{method}()")
    if any(re.search(pattern, candidate) for candidate in candidates):
        selected.append(pkg)

if not selected:
    sys.exit("No matching Swift tests, or the executed tests did not match the requested filter.")
print(" ".join(selected))
PY
)"

log="$tmp_dir/swift-tests.log"
: > "$log"

for pkg in $selected_pkgs; do
  pkg_log="$tmp_dir/swift-tests-${pkg//./root}.log"
  args=(--package-path "$pkg")
  if [[ "$pkg" != "." ]]; then
    # Headless Core tests run in parallel; root AppKit/ScreenCaptureKit window tests
    # must run in a single xctest process so workers never fight for NSApp activation or replayd XPC.
    args+=(--parallel)
  fi
  if [[ -n "${SWIFT_FILTER:-}" ]]; then
    args+=(--filter "$SWIFT_FILTER")
  fi
  swift test ${args[@]+"${args[@]}"} 2>&1 | tee "$pkg_log"
  cat "$pkg_log" >> "$log"
  if [[ -z "${SWIFT_FILTER:-}" ]]; then
    python3 - "$pkg" "$pkg_log" <<'PY'
import re, sys
from pathlib import Path
pkg, log_path = sys.argv[1], sys.argv[2]
text = Path(log_path).read_text()
cases = (
    re.findall(r"\[\d+/\d+\] Testing (\w+\.\w+/\w+)", text)
    + [f"{m}.{c}/{fn}" for m, c, fn in re.findall(r"Test Case '-\[(\w+)\.(\w+) (test\w+)\]' passed", text)]
    + re.findall(r"✔ Test (?!run with )(.+?) (?:with \d+ test cases? )?passed", text)
)
if not cases:
    sys.exit(f"No test cases were executed in package '{pkg}'.")
PY
  fi
done

# SwiftPM can exit successfully for an empty selection. Check the actual test progress.
python3 - "$log" <<'PY'
import os, re, sys
from pathlib import Path
lines = Path(sys.argv[1]).read_text()
xctest_cases = re.findall(r"\[\d+/\d+\] Testing (\w+\.\w+/\w+)", lines)
if not xctest_cases:
    xctest_cases = [
        f"{m}.{c}/{fn}" for m, c, fn in re.findall(r"Test Case '-\[(\w+)\.(\w+) (test\w+)\]' passed", lines)
    ]
swift_test_cases = re.findall(r"✔ Test (?!run with )(.+?) (?:with \d+ test cases? )?passed", lines)
cases = xctest_cases + swift_test_cases
pattern = os.environ.get("SWIFT_FILTER", "")
if not cases or (pattern and xctest_cases and not all(re.search(pattern, c) for c in xctest_cases)):
    sys.exit("No matching Swift tests, or the executed tests did not match the requested filter.")
print(f"Verified {len(cases)} Swift tests")
summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
if summary_path:
    with open(summary_path, "a") as out:
        print(f"### {len(cases)} Swift tests passed", file=out)
        if pattern:
            for case in cases:
                print(f"- `{case}`", file=out)
PY
