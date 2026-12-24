"""Exercise dispatches and change selection without running any Apple tools."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import scripts.ci_plan as ci_plan
from scripts.ci_plan import FULL, ROOT, WINDOWS, changed_files, select


def manual(**kwargs):
    return select("workflow_dispatch", "refs/heads/reborn", kwargs)


class SelectionTests(unittest.TestCase):
    EXPECTED_KEYS = {"protocol", "core", "swift", "mac", "xcode", "screenshots", "swift_filter"}

    def tasks(self, plan):
        self.assertEqual(set(plan.keys()), self.EXPECTED_KEYS)
        return {name for name, flag in plan.items() if flag is True}

    def test_manual_builds_are_independent(self):
        default = manual()
        self.assertEqual(self.tasks(default), {"mac"})
        self.assertEqual(default["swift_filter"], "")
        for key in ("protocol", "core", "swift", "mac", "xcode"):
            with self.subTest(key=key):
                self.assertEqual(self.tasks(manual(**{key: "true"})), {key})
        self.assertEqual(self.tasks(manual(mac=True, core=True, xcode=True, swift=False)), {"mac", "core", "xcode"})
        self.assertEqual(self.tasks(manual(full="true")), FULL)
        with self.assertRaises(ValueError):
            select("workflow_dispatch", "refs/tags/v1.0.0", {"mac": True})

    def test_swift_filter_scans_both_core_tests_and_root_tests(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_root = Path(tmp)
            core_dir = fake_root / "Core/Tests/ShionProtocolTests"
            ui_dir = fake_root / "Tests/ShionUITests"
            core_dir.mkdir(parents=True)
            ui_dir.mkdir(parents=True)
            (core_dir / "WireTests.swift").write_text(
                "import XCTest\nfinal class WireTests: XCTestCase {\n    func testServerExchange() {}\n}\n"
            )
            (ui_dir / "NativeWindowTests.swift").write_text(
                "import XCTest\nfinal class NativeWindowTests: XCTestCase {\n    func testDarkWindowCheck() {}\n}\n"
            )

            with patch.object(ci_plan, "ROOT", fake_root):
                core_target = "ShionProtocolTests.WireTests/testServerExchange"
                for selector in (
                    "WireTests/testServerExchange",
                    core_target,
                    "testServerExchange",
                    "WireTests",
                    "ShionProtocolTests.WireTests",
                ):
                    with self.subTest(selector=selector):
                        plan = manual(swift_filter=selector)
                        self.assertEqual(self.tasks(plan), {"swift"})
                        self.assertRegex(core_target, plan["swift_filter"])
                self.assertNotRegex(core_target + "Extra", manual(swift_filter="WireTests/testServerExchange")["swift_filter"])
                self.assertNotRegex("ShionProtocolTests.MyWireTests/testServerExchange", manual(swift_filter="WireTests")["swift_filter"])

                ui_target = "ShionUITests.NativeWindowTests/testDarkWindowCheck"
                for selector in (
                    "NativeWindowTests/testDarkWindowCheck",
                    ui_target,
                    "testDarkWindowCheck",
                    "NativeWindowTests",
                    "ShionUITests.NativeWindowTests",
                ):
                    with self.subTest(selector=selector):
                        plan = manual(swift_filter=selector)
                        self.assertEqual(self.tasks(plan), {"swift"})
                        self.assertRegex(ui_target, plan["swift_filter"])

                # Cross-module mismatches and invalid filters must fail closed.
                for bad in (
                    {"swift_filter": "ShionUITests.WireTests"},
                    {"swift_filter": "ShionProtocolTests.NativeWindowTests"},
                    {"swift_filter": "WireTests/testDoesNotExist"},
                    {"swift_filter": "NoSuchTests"},
                    {"swift_filter": "a.*"},
                    {"swift_filter": "testBad\nmac=true"},
                    {"full": "true", "swift_filter": "WireTests"},
                ):
                    with self.subTest(bad=bad), self.assertRaises(ValueError):
                        manual(**bad)

    def test_live_repo_swift_test_discovery(self):
        sources = [
            *(ROOT / "Core/Tests").glob("Shion*Tests/*.swift"),
            *(ROOT / "Tests").glob("Shion*Tests/*.swift"),
        ]
        self.assertTrue(sources, "Expected at least one Swift XCTest file under Core/Tests or Tests")
        discovered = None
        for path in sources:
            text = path.read_text()
            cls_match = re.search(r"\bclass\s+(\w+)\b", text)
            fn_match = re.search(r"\bfunc\s+(test\w+)\s*\(", text)
            if cls_match and fn_match:
                discovered = (path.parent.name, cls_match.group(1), fn_match.group(1))
                break
        self.assertIsNotNone(discovered, "Expected at least one XCTest class and test method in the repository")
        module, cls, method = discovered
        plan = manual(swift_filter=f"{cls}/{method}")
        self.assertEqual(self.tasks(plan), {"swift"})
        self.assertRegex(f"{module}.{cls}/{method}", plan["swift_filter"])

    def test_screenshots_manual_and_automatic_selection(self):
        windows = manual(capture_screenshots=True)
        self.assertEqual(self.tasks(windows), {"swift", "screenshots"})
        self.assertEqual(windows["swift_filter"], WINDOWS)
        for target in (
            "ShionUITests.NativeWindowTests/testWorkspace",
            "ShionUITests.QuickAskPanelTests/testPanel",
            "ShionUITests.ShionUISnapshotRendererTests/testSnapshot",
        ):
            self.assertRegex(target, windows["swift_filter"])
        self.assertNotRegex("ShionProtocolTests.CoreBootstrapTests/testRoundtrip", windows["swift_filter"])

        mac_and_shots = manual(mac=True, capture_screenshots=True)
        self.assertEqual(self.tasks(mac_and_shots), {"mac", "swift", "screenshots"})
        self.assertEqual(mac_and_shots["swift_filter"], WINDOWS)

        swift_and_shots = manual(swift=True, capture_screenshots=True)
        self.assertEqual(self.tasks(swift_and_shots), {"swift", "screenshots"})
        self.assertEqual(swift_and_shots["swift_filter"], "")

        swift_only = manual(swift=True)
        self.assertEqual(self.tasks(swift_only), {"swift"})
        self.assertFalse(swift_only["screenshots"])

    def test_paths_routing_and_automatic_pr_push_screenshots(self):
        def pr_files(*names):
            return self.tasks(select("pull_request", "refs/pull/1/merge", {}, names))

        def push_files(*names):
            return self.tasks(select("push", "refs/heads/reborn", {}, names))

        self.assertEqual(pr_files("README.md", "docs/demo.png", ".gitignore", "LICENSE", "scripts/tests/test_ci_plan.py"), set())
        self.assertEqual(pr_files("scripts/codegen_swift.py"), {"protocol"})
        self.assertEqual(pr_files("protocol/v3/messages.json"), {"protocol", "core", "swift", "mac", "screenshots"})
        self.assertEqual(pr_files("Core/Tests/ShionProtocolTests/CoreBootstrapTests.swift"), {"core"})
        self.assertEqual(pr_files("Core/Sources/ShionKit/Shion.swift"), {"core", "swift", "mac", "screenshots"})
        self.assertEqual(pr_files("Core/Package.swift"), {"core", "swift", "mac", "screenshots"})
        self.assertEqual(pr_files("Prose/Tests/ProseTests/ProseTests.swift"), {"core"})
        self.assertEqual(pr_files("Prose/Sources/Prose/Prose.swift", "Prose/Package.resolved"), {"core", "swift", "mac", "screenshots"})
        self.assertEqual(pr_files("Apps/ShionMac/ShionMacApp.swift", "README.md"), {"mac"})
        self.assertEqual(pr_files("scripts/mac_archs.sh"), {"mac"})
        self.assertEqual(pr_files("Apps/Entitlements/ShionMac.entitlements"), {"mac"})
        self.assertEqual(pr_files("Tests/ShionUITests/NativeWindowTests.swift"), {"swift", "screenshots"})
        self.assertEqual(pr_files("Tests/ShionMacSystemTests/ThisMacTests.swift"), {"swift", "screenshots"})
        self.assertEqual(pr_files("scripts/test_swift.sh"), {"swift", "screenshots"})
        self.assertEqual(pr_files("Sources/ShionUI/MacMessageInput.swift"), {"swift", "mac", "screenshots"})
        self.assertEqual(pr_files("Sources/ShionMacSystem/Keychain.swift"), {"swift", "mac", "screenshots"})
        self.assertEqual(pr_files("scripts/package_xcode.sh"), {"xcode"})

        self.assertEqual(push_files("Sources/ShionUI/WorkspaceView.swift"), {"swift", "mac", "screenshots"})
        self.assertEqual(push_files("Core/Tests/ShionProtocolTests/WireTests.swift"), {"core"})

        full_with_shots = FULL | {"screenshots"}
        for fallback in ((), ("Package.swift",), ("Package.resolved",), ("project.yml",), (".github/workflows/ci.yml",), ("docs.config",)):
            with self.subTest(fallback=fallback):
                self.assertEqual(pr_files(*fallback), full_with_shots)

    def test_release_tag_runs_protocol_core_swift_and_mac(self):
        self.assertEqual(
            self.tasks(select("push", "refs/tags/v2.0.0", {})),
            {"protocol", "core", "swift", "mac", "screenshots"},
        )

    def test_diff_includes_both_sides_of_a_rename_and_preserves_newlines(self):
        self.assertEqual(changed_files("0" * 40), [])
        self.assertEqual(changed_files("not-a-sha"), [])
        with patch("scripts.ci_plan.subprocess.check_output", side_effect=subprocess.CalledProcessError(1, "git")):
            self.assertEqual(changed_files("a" * 40), [])
        with patch("scripts.ci_plan.subprocess.check_output", return_value=b"Apps/ShionMac/old\0docs/new\nfile\0") as diff:
            self.assertEqual(changed_files("f" * 40), ["Apps/ShionMac/old", "docs/new\nfile"])
            self.assertIn("--no-renames", diff.call_args.args[0])

    def test_main_writes_outputs_and_step_summary(self):
        with tempfile.TemporaryDirectory() as tmp:
            event_path = Path(tmp) / "event.json"
            summary_path = Path(tmp) / "summary.md"
            output_path = Path(tmp) / "output.txt"
            event_path.write_text(json.dumps({"inputs": {"capture_screenshots": "true"}}))
            env = {
                "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_REF": "refs/heads/reborn",
                "GITHUB_EVENT_PATH": str(event_path),
                "GITHUB_STEP_SUMMARY": str(summary_path),
                "GITHUB_OUTPUT": str(output_path),
            }
            with patch.dict(os.environ, env, clear=False):
                ci_plan.main()
            outputs = dict(line.split("=", 1) for line in output_path.read_text().splitlines())
            self.assertEqual(set(outputs.keys()), self.EXPECTED_KEYS)
            self.assertEqual(outputs["swift"], "true")
            self.assertEqual(outputs["screenshots"], "true")
            self.assertEqual(outputs["core"], "false")
            self.assertEqual(outputs["swift_filter"], WINDOWS)
            self.assertIn("swift · screenshots", summary_path.read_text())
            self.assertIn("swift_filter", summary_path.read_text())


if __name__ == "__main__":
    unittest.main()
