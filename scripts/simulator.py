"""Select the requested simulator and verify the resulting XCTest report."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from scripts.ci_plan import ui_methods


def select_device(devices, family):
    if family not in ("iPhone", "iPad"):
        raise ValueError("Choose iPhone or iPad")
    eligible = []
    for runtime, entries in devices.items():
        match = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
        if not match or int(match[1]) < 26:
            continue
        for item in entries:
            name = item["name"]
            if not name.startswith(family) or not item.get("isAvailable"):
                continue
            priority = 0 if name in ("iPhone 17 Pro", "iPhone 16 Pro") or "11-inch" in name else 1
            eligible.append((-int(match[1]), -int(match[2]), priority, name, item["udid"]))
    if not eligible:
        raise ValueError(f"No supported {family} simulator available")
    version, minor, _, name, udid = min(eligible)
    return name, udid, f"{-version}.{-minor}"


def select(family, evidence):
    devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
    name, udid, runtime = select_device(devices["devices"], family)
    evidence.mkdir(parents=True, exist_ok=True)
    (evidence / "devices.txt").write_text(f"{family}|{udid}|{name}|{runtime}\n")


def check(summary, cases, family, method):
    expected = [method] if method else ui_methods()
    devices = [config["device"]["deviceName"] for config in summary["devicesAndConfigurations"]]
    if len(devices) != 1 or not devices[0].startswith(family):
        raise ValueError(f"Expected {family}, got {devices}")
    if (not expected or summary["result"] != "Passed" or summary["failedTests"] or summary["skippedTests"]
            or summary["totalTestCount"] != len(expected) or summary["passedTests"] != len(expected)):
        raise ValueError(f"Unexpected test summary: {summary}")

    def passed(nodes):
        for node in nodes:
            if node.get("nodeType") == "Test Case" and node.get("result") == "Passed":
                yield node["name"].removesuffix("()")
            yield from passed(node.get("children", []))

    actual = sorted(passed(cases["testNodes"]))
    if actual != sorted(expected):
        raise ValueError(f"Expected {expected}, got {actual}")
    print(f"Verified {family}: {len(actual)} test(s) passed. " + ", ".join(actual))


if __name__ == "__main__":
    command, device = sys.argv[1:]
    folder = Path(os.environ["RUNNER_TEMP"]) / "mobile-verification"
    if command == "select":
        select(device, folder)
    elif command == "check":
        check(json.loads((folder / f"{device}.json").read_text()),
              json.loads((folder / f"{device}-tests.json").read_text()), device, os.environ.get("UI_TEST", ""))
    else:
        raise SystemExit("Expected select or check")
