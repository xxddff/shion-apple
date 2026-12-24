#!/usr/bin/env python3
"""Select Shion Reborn CI work on Linux before reserving any macOS runner."""
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
FULL = {"protocol", "core", "swift", "mac", "xcode"}
WINDOWS = r"\.(NativeWindowTests|QuickAskPanelTests|ShionUISnapshotRendererTests)/"


def for_path(path):
    if path.startswith("docs/") or path in (".gitignore", "LICENSE") or ("/" not in path and path.endswith(".md")):
        return set()
    if path.startswith("scripts/tests/"):
        return set()
    if path == "scripts/codegen_swift.py":
        return {"protocol"}
    if path.startswith("protocol/"):
        return {"protocol", "core", "swift", "mac"}
    if path.startswith(("Core/Tests/", "Prose/Tests/")):
        return {"core"}
    if path.startswith(("Core/", "Prose/")):
        return {"core", "swift", "mac"}
    if path.startswith("Apps/ShionMac/") or path in ("scripts/mac_archs.sh", "Apps/Entitlements/ShionMac.entitlements"):
        return {"mac"}
    if path.startswith(("Tests/ShionUITests/", "Tests/ShionMacSystemTests/")) or path == "scripts/test_swift.sh":
        return {"swift"}
    if path.startswith(("Sources/ShionUI/", "Sources/ShionMacSystem/")):
        return {"swift", "mac"}
    if path == "scripts/package_xcode.sh":
        return {"xcode"}
    # Root package manifests, XcodeGen spec, CI workflows, shared assets, and unknown files run full verification.
    return FULL


def changed_files(base):
    if not base or not re.fullmatch(r"[a-f0-9]{40}", base) or not base.strip("0"):
        return []
    try:
        # HEAD is the tested merge commit for a PR. Include both sides of renames.
        data = subprocess.check_output(["git", "diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"])
    except subprocess.CalledProcessError:
        return []
    return [os.fsdecode(p) for p in data.split(b"\0") if p]


def swift_match(name):
    """Match the whole XCTest class or method, with an optional module prefix."""
    if not name:
        return ""
    if not re.fullmatch(r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?(?:/test\w+)?", name, re.ASCII):
        raise ValueError("Swift filter must be a class, testMethod or Class/testMethod.")
    # Reject misspellings before starting macOS. SwiftPM also verifies actual matches at runtime.
    suite, _, method = name.rpartition("/")
    if not suite and not name.startswith("test"):
        suite, method = name, ""
    sources = [
        *(ROOT / "Core/Tests").glob("Shion*Tests/*.swift"),
        *(ROOT / "Tests").glob("Shion*Tests/*.swift"),
    ]

    def matches(path):
        source = path.read_text()
        if "." in suite and path.parent.name != suite.split(".")[0]:
            return False
        return (not suite or re.search(r"\bclass\s+" + suite.split(".")[-1] + r"\b", source)) and (
            not method or re.search(r"\bfunc\s+" + method + r"\s*\(", source)
        )

    if not any(matches(path) for path in sources):
        raise ValueError(
            "Unknown Swift test. Use a class, testMethod or Class/testMethod from Core/Tests/Shion*Tests or Tests/Shion*Tests."
        )
    if name.startswith("test") and "/" not in name:
        return "/" + name + "$"
    prefix = "^" if "." in name else r"\."
    return prefix + re.escape(name) + ("$" if "/" in name else "/")


def select(event, ref, inputs, paths=()):
    flags = {k for k, v in inputs.items() if v is True or v == "true"}
    shots = False
    swift_filter = ""
    if event == "workflow_dispatch":
        if not ref.startswith("refs/heads/"):
            raise ValueError("Choose a branch for a manual build.")
        tasks = flags & FULL
        swift_filter = swift_match(inputs.get("swift_filter", "").strip())
        if "full" in flags:
            if swift_filter:
                raise ValueError("Full verification cannot be combined with a test filter.")
            tasks.update(FULL)
        if swift_filter:
            tasks.add("swift")
        shots = "capture_screenshots" in flags
        if shots and "swift" not in tasks:
            tasks.add("swift")
            swift_filter = WINDOWS
        if not tasks:
            tasks.add("mac")
    elif event == "push" and ref.startswith("refs/tags/v"):
        tasks = {"protocol", "core", "swift", "mac"}
        shots = True
    else:
        tasks = set().union(*(for_path(path) for path in paths)) if paths else FULL
        shots = event in ("push", "pull_request") and "swift" in tasks

    return {
        "protocol": "protocol" in tasks,
        "core": "core" in tasks,
        "swift": "swift" in tasks,
        "mac": "mac" in tasks,
        "xcode": "xcode" in tasks,
        "screenshots": shots,
        "swift_filter": swift_filter,
    }


def main():
    event, ref = os.environ["GITHUB_EVENT_NAME"], os.environ["GITHUB_REF"]
    data = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    paths = []
    if event == "pull_request":
        paths = changed_files(data["pull_request"]["base"]["sha"])
    elif event == "push" and not ref.startswith("refs/tags/"):
        paths = changed_files(data.get("before"))
    try:
        plan = select(event, ref, data.get("inputs", {}), paths)
    except ValueError as exc:
        raise SystemExit(str(exc)) from exc

    requested = [k for k in ("protocol", "core", "swift", "mac", "xcode", "screenshots") if plan[k]]
    summary = " · ".join(requested) or "Documentation only"
    print(summary)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print("### Shion Apple\n\n" + summary, file=out)
        if plan["swift_filter"]:
            print(f"\nswift_filter `{plan['swift_filter']}`", file=out)
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        for key, value in plan.items():
            text = value if isinstance(value, str) else json.dumps(value, separators=(",", ":"))
            print(f"{key}={text}", file=out)


if __name__ == "__main__":
    main()
