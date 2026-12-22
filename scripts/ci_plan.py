#!/usr/bin/env python3
"""Select Apple CI work on Linux before reserving any macOS runner."""
import json
import os
from pathlib import Path
import re
import subprocess

FULL = {"protocol", "swift", "mac", "xcode", "iphone", "ipad"}
MOBILE = {"iphone", "ipad"}
MAC_SOURCES = {
    "Sources/ShionUI/MacMessageInput.swift",
    "Sources/ShionUI/QuickAskPanelController.swift",
    "Sources/ShionKit/MacLoginKeychain.swift",
}
UI_SOURCE = Path(__file__).resolve().parents[1] / "Tests/AppleUITests/ShionIOSUITests.swift"
WINDOWS = r"\.(NativeWindowTests|QuickAskPanelTests|ShionUISnapshotRendererTests)/"


def for_path(path):
    if path.startswith("docs/") or path in (".gitignore", "LICENSE") or ("/" not in path and path.endswith(".md")):
        return set()
    if path.startswith("Apps/ShionMac/") or path in ("scripts/mac_archs.sh", "Apps/Entitlements/ShionMac.entitlements"):
        return {"mac"}
    if path in MAC_SOURCES:
        return {"swift", "mac"}
    if path.startswith(("Tests/ShionUITests/", "Tests/ShionProtocolTests/")) or path == "scripts/test_swift.sh":
        return {"swift"}
    if path.startswith(("Tests/AppleUITests/", "Apps/ShionIOS/", "Apps/ShionShareExtension/",
                        "Apps/ShionNotificationExtension/", "Apps/Entitlements/")) or path in (
            "scripts/verify_simulators.sh", "scripts/verify_frame.swift", "scripts/build_simulator.sh",
            "scripts/simulator.py"):
        return MOBILE
    if path == "scripts/package_xcode.sh":
        return {"xcode"}
    if path.startswith("scripts/tests/"):
        return set()
    if path == "scripts/codegen_swift.py":
        return {"protocol"}
    # Shared code, project settings, dependencies and unknown files need both platforms.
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
    sources = UI_SOURCE.parents[1].glob("Shion*Tests/*.swift")
    def matches(path):
        source = path.read_text()
        if "." in suite and path.parent.name != suite.split(".")[0]:
            return False
        return (not suite or re.search(r"\bclass\s+" + suite.split(".")[-1] + r"\b", source)) and (
            not method or re.search(r"\bfunc\s+" + method + r"\s*\(", source))
    if not any(matches(path) for path in sources):
        raise ValueError("Unknown Swift test. Use a class, testMethod or Class/testMethod from Tests/Shion*Tests.")
    if name.startswith("test") and "/" not in name:
        return "/" + name + "$"
    prefix = "^" if "." in name else r"\."
    return prefix + re.escape(name) + ("$" if "/" in name else "/")


def ui_methods():
    return re.findall(r"\bfunc (test\w+)\(", UI_SOURCE.read_text())


def select(event, ref, inputs, paths=()):
    flags = {k for k, v in inputs.items() if v is True or v == "true"}
    shots = False
    swift_filter = ui_test = ""
    if event == "workflow_dispatch":
        if not ref.startswith("refs/heads/"):
            raise ValueError("Choose a branch for a manual build.")
        tasks = flags & (FULL | {"ios_build", "archive_ios"})
        swift_filter = swift_match(inputs.get("swift_filter", "").strip())
        ui_test = inputs.get("ui_test", "").strip()
        if "full" in flags:
            if swift_filter or ui_test:
                raise ValueError("Full verification cannot be combined with a test filter.")
            tasks.update(FULL)
        if swift_filter:
            tasks.add("swift")
        if ui_test:
            methods = ui_methods()
            if ui_test not in methods:
                raise ValueError("Use one UI test method from " + ", ".join(methods))
            if not tasks & MOBILE:
                tasks.add("iphone")
        if "archive_ios" in tasks:
            tasks.add("xcode")  # The private signing workflow checks the source and lock file.
        shots = "capture_screenshots" in flags
        if shots and not tasks & (MOBILE | {"swift"}):
            tasks.add("swift")
            swift_filter = WINDOWS
        if not tasks:
            tasks.add("mac")
    elif event == "push" and ref.startswith("refs/tags/v"):
        tasks = {"protocol", "swift", "mac"}
    else:
        tasks = set().union(*(for_path(path) for path in paths)) if paths else FULL

    devices = [d for d in ("iPhone", "iPad") if d.lower() in tasks]
    # One test runs locally on one Mac. Two devices share one build-for-testing.
    return {
        "mac": "mac" in tasks, "swift": "swift" in tasks, "protocol": "protocol" in tasks,
        "xcode": "xcode" in tasks, "archive_ios": "archive_ios" in tasks,
        "ios_build": "ios_build" in tasks, "devices": devices,
        "build_first": len(devices) == 2 or (not devices and "ios_build" in tasks),
        "screenshots": shots, "swift_filter": swift_filter, "ui_test": ui_test,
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

    requested = [k for k in ("protocol", "mac", "swift", "xcode", "ios_build", "archive_ios", "screenshots") if plan[k]]
    requested.extend(plan["devices"])
    summary = " · ".join(requested) or "Documentation only"
    print(summary)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print("### Shion Apple\n\n" + summary, file=out)
        for key in ("swift_filter", "ui_test"):
            if plan[key]:
                print(f"\n{key} `{plan[key]}`", file=out)
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        for key, value in plan.items():
            text = value if isinstance(value, str) else json.dumps(value, separators=(",", ":"))
            print(f"{key}={text}", file=out)


if __name__ == "__main__":
    main()
