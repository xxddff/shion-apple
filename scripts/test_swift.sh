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

pattern = os.environ.get("SWIFT_FILTER", "")
if not pattern:
    print("Core Prose .")
    raise SystemExit(0)

packages = [("Core", Path("Core/Tests")), (".", Path("Tests"))]
selected = []
for pkg, test_root in packages:
    matched = False
    for path in test_root.glob("Shion*Tests/*.swift"):
        module = path.parent.name
        source = path.read_text()
        classes = re.findall(r"\bclass\s+(\w+)\b", source)
        methods = re.findall(r"\bfunc\s+(test\w+)\s*\(", source)
        if any(re.search(pattern, f"{module}.{cls}/{method}") for cls in classes for method in methods):
            matched = True
            break
    if matched:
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
  args=(--parallel)
  if [[ "$pkg" != "." ]]; then
    args=(--package-path "$pkg" "${args[@]}")
  fi
  if [[ -n "${SWIFT_FILTER:-}" ]]; then
    args+=(--filter "$SWIFT_FILTER")
  fi
  swift test "${args[@]}" 2>&1 | tee "$pkg_log"
  cat "$pkg_log" >> "$log"
  if [[ -z "${SWIFT_FILTER:-}" ]]; then
    python3 - "$pkg" "$pkg_log" <<'PY'
import re, sys
from pathlib import Path
pkg, log_path = sys.argv[1], sys.argv[2]
text = Path(log_path).read_text()
cases = (
    re.findall(r"\[\d+/\d+\] Testing (\w+\.\w+/\w+)", text)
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
