"""Exercise dispatches and change selection without running any Apple tools."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import scripts.ci_plan as ci_plan
from scripts.ci_plan import FULL, ROOT, WINDOWS, changed_files, discover_swift_tests, for_path, last_green, select


def manual(**kwargs):
    return select("workflow_dispatch", "refs/heads/reborn", kwargs)


class SelectionTests(unittest.TestCase):
    EXPECTED_KEYS = {"protocol", "core", "swift", "mac", "xcode", "screenshots", "swift_filter", "swift_packages"}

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

    def test_swift_filter_scans_xctest_and_swift_testing_across_packages(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_root = Path(tmp)
            core_dir = fake_root / "Core/Tests/ShionProtocolTests"
            kit_dir = fake_root / "Core/Tests/ShionKitTests"
            ui_dir = fake_root / "Tests/ShionUITests"
            sys_dir = fake_root / "Tests/ShionMacSystemTests"
            for folder in (core_dir, kit_dir, ui_dir, sys_dir):
                folder.mkdir(parents=True)

            (core_dir / "WireTests.swift").write_text(
                "import XCTest\nfinal class WireTests: XCTestCase {\n    func testServerExchange() {}\n}\n"
            )
            (core_dir / "SampleTests.swift").write_text(
                'import Testing\n@Suite struct SampleTests {\n'
                '    @Test(arguments: ["01.jsonl"]) func everyLine(_ file: String) throws {}\n'
                '    @Test func plainRoundtrip() {}\n'
                '}\n'
            )
            (kit_dir / "NetworkTests.swift").write_text(
                'import Testing\n'
                '@Suite(.enabled(if: true, "ok"), .timeLimit(.minutes(1)))\n'
                'enum NetworkTests {}\n'
                'extension NetworkTests {\n'
                '    @Suite struct HTTP {\n'
                '        @Test(arguments: [("a", 1)])\n'
                '        func pair(token: String?) async throws {}\n'
                '    }\n'
                '}\n'
            )
            (ui_dir / "NativeWindowTests.swift").write_text(
                "import XCTest\nfinal class NativeWindowTests: XCTestCase {\n    func testDarkWindowCheck() {}\n}\n"
            )
            (sys_dir / "ThisMacTests.swift").write_text(
                "import Testing\n@MainActor @Suite struct ThisMacTests {\n    @Test func hasAName() {}\n}\n"
            )

            with patch.object(ci_plan, "ROOT", fake_root):
                # 1. XCTest matching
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

                # 2. Swift Testing (@Suite / @Test) matching, including parameterized & nested suites
                st_param_target = "ShionProtocolTests.SampleTests/everyLine(_:)"
                st_plain_target = "ShionProtocolTests.SampleTests/plainRoundtrip()"
                for selector in (
                    "SampleTests",
                    "ShionProtocolTests.SampleTests",
                    "SampleTests/everyLine",
                    "ShionProtocolTests.SampleTests/everyLine",
                    "everyLine",
                ):
                    with self.subTest(selector=selector):
                        plan = manual(swift_filter=selector)
                        self.assertEqual(self.tasks(plan), {"swift"})
                        self.assertRegex(st_param_target, plan["swift_filter"])
                self.assertNotRegex(
                    "ShionProtocolTests.SampleTests/everyLineExtra(_:)",
                    manual(swift_filter="SampleTests/everyLine")["swift_filter"],
                )
                self.assertRegex(st_plain_target, manual(swift_filter="plainRoundtrip")["swift_filter"])

                nested_target = "ShionKitTests.NetworkTests/HTTP/pair(token:)"
                for selector in (
                    "NetworkTests",
                    "HTTP",
                    "NetworkTests/HTTP",
                    "NetworkTests.HTTP",
                    "HTTP/pair",
                    "NetworkTests/HTTP/pair",
                    "ShionKitTests.NetworkTests/HTTP/pair",
                    "pair",
                ):
                    with self.subTest(selector=selector):
                        plan = manual(swift_filter=selector)
                        self.assertEqual(self.tasks(plan), {"swift"})
                        self.assertRegex(nested_target, plan["swift_filter"])

                mac_sys_target = "ShionMacSystemTests.ThisMacTests/hasAName()"
                self.assertRegex(mac_sys_target, manual(swift_filter="ThisMacTests/hasAName")["swift_filter"])

                # 3. Cross-module mismatches and invalid filters must fail closed.
                for bad in (
                    {"swift_filter": "ShionUITests.WireTests"},
                    {"swift_filter": "ShionUITests.SampleTests"},
                    {"swift_filter": "ShionProtocolTests.NativeWindowTests"},
                    {"swift_filter": "ShionProtocolTests.ThisMacTests"},
                    {"swift_filter": "WireTests/testDoesNotExist"},
                    {"swift_filter": "SampleTests/doesNotExist"},
                    {"swift_filter": "NoSuchTests"},
                    {"swift_filter": "a.*"},
                    {"swift_filter": "testBad\nmac=true"},
                    {"full": "true", "swift_filter": "WireTests"},
                ):
                    with self.subTest(bad=bad), self.assertRaises(ValueError):
                        manual(**bad)

    def test_live_repo_swift_test_discovery_covers_xctest_and_swift_testing(self):
        suites, tests = discover_swift_tests(ROOT)
        xctest_cases = [t for t in tests if t[4] == "xctest"]
        testing_cases = [t for t in tests if t[4] == "testing"]
        self.assertTrue(xctest_cases, "Expected XCTest cases in Tests/ShionUITests")
        self.assertTrue(testing_cases, "Expected Swift Testing @Test cases in Core/Tests and Tests/ShionMacSystemTests")
        self.assertTrue(suites, "Expected discovered Swift test suites")

        _, xc_mod, xc_cls, xc_fn, _ = xctest_cases[0]
        xc_plan = manual(swift_filter=f"{xc_cls}/{xc_fn}")
        self.assertEqual(self.tasks(xc_plan), {"swift"})
        self.assertRegex(f"{xc_mod}.{xc_cls}/{xc_fn}", xc_plan["swift_filter"])

        _, st_mod, st_suite, st_fn, _ = testing_cases[0]
        st_plan = manual(swift_filter=f"{st_suite}/{st_fn}")
        self.assertEqual(self.tasks(st_plan), {"swift"})
        self.assertRegex(f"{st_mod}.{st_suite}/{st_fn}()", st_plan["swift_filter"])

        whole = manual(swift_filter="ShionMacSystemTests")["swift_filter"]
        self.assertRegex("ShionMacSystemTests.ThisMacTests/hasAName()", whole)
        self.assertNotRegex("ShionUITests.NativeWindowTests/testWorkspace", whole)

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

        self.assertEqual(for_path("scripts/vdisplay.m"), {"swift"})
        self.assertEqual(for_path("scripts/stage_mac_display.sh"), {"swift"})

        self.assertEqual(pr_files("README.md", "docs/demo.png", ".gitignore", "LICENSE", "scripts/tests/test_ci_plan.py"), set())
        self.assertEqual(pr_files("scripts/codegen_swift.py"), {"protocol"})
        self.assertEqual(pr_files("protocol/v3/messages.json"), {"protocol", "core", "swift", "screenshots"})
        self.assertEqual(pr_files("Core/Tests/ShionProtocolTests/CoreBootstrapTests.swift"), {"core", "swift"})
        self.assertEqual(pr_files("Core/Sources/ShionKit/Shion.swift"), {"core", "swift", "screenshots"})
        self.assertEqual(pr_files("Core/Package.swift"), {"core", "swift", "screenshots"})
        self.assertEqual(pr_files("Prose/Tests/ProseTests/ProseTests.swift"), {"core"})
        self.assertEqual(pr_files("Prose/Sources/Prose/Prose.swift", "Prose/Package.resolved"), {"core", "swift", "screenshots"})
        self.assertEqual(pr_files("Apps/ShionMac/ShionMacApp.swift", "README.md"), {"mac"})
        self.assertEqual(pr_files("scripts/mac_archs.sh"), {"mac"})
        self.assertEqual(pr_files("Apps/Entitlements/ShionMac.entitlements"), {"mac"})
        self.assertEqual(pr_files("Tests/ShionUITests/NativeWindowTests.swift"), {"swift", "screenshots"})
        self.assertEqual(pr_files("Tests/ShionMacSystemTests/ThisMacTests.swift"), {"swift", "screenshots"})
        self.assertEqual(pr_files("scripts/test_swift.sh"), {"swift", "screenshots"})
        self.assertEqual(pr_files("scripts/vdisplay.m"), {"swift", "screenshots"})
        self.assertEqual(pr_files("scripts/stage_mac_display.sh"), {"swift", "screenshots"})
        self.assertEqual(pr_files("Sources/ShionUI/MacMessageInput.swift"), {"swift", "screenshots"})
        self.assertEqual(pr_files("Sources/ShionMacSystem/Keychain.swift"), {"swift", "screenshots"})
        self.assertEqual(pr_files("scripts/package_xcode.sh"), {"xcode"})

        self.assertEqual(push_files("Sources/ShionUI/WorkspaceView.swift"), {"swift", "mac", "screenshots"})
        self.assertEqual(push_files("Core/Tests/ShionProtocolTests/WireTests.swift"), {"core", "swift"})

        full_with_shots = FULL | {"screenshots"}
        for fallback in ((), ("Package.swift",), ("Package.resolved",), ("project.yml",), (".github/workflows/ci.yml",), ("docs.config",)):
            with self.subTest(fallback=fallback):
                self.assertEqual(pr_files(*fallback), full_with_shots)

    def test_installer_and_core_tests_run_where_they_can_say_something_new(self):
        def plan(event, *names):
            ref = "refs/heads/reborn" if event == "push" else "refs/pull/1/merge"
            chosen = select(event, ref, {}, names)
            return chosen["mac"], chosen["swift_packages"]

        everything = "Core Prose ."
        # The app itself changed: a pull request builds and launches the installer, whatever else it touches.
        self.assertEqual(plan("pull_request", "Core/Sources/ShionKit/Shion.swift", "Apps/ShionMac/ShionMacApp.swift"), (True, everything))
        self.assertEqual(plan("pull_request", "Sources/ShionUI/ComposerView.swift", "Apps/ShionMac/ShionMacApp.swift", "README.md"), (True, "."))
        self.assertEqual(plan("pull_request", "Sources/ShionUI/ComposerView.swift", "project.yml"), (True, everything))
        # Only libraries: the installer waits for the push.
        self.assertEqual(plan("pull_request", "Core/Sources/ShionKit/Shion.swift", "Tests/ShionUITests/NativeWindowTests.swift", "README.md"), (False, everything))
        self.assertEqual(plan("push", "Core/Sources/ShionKit/Shion.swift"), (True, everything))
        self.assertEqual(plan("push", "Sources/ShionUI/ComposerView.swift", "docs/demo.png"), (True, "."))
        # Some Core tests only exist on the Mac: run them there, without the window tests.
        self.assertEqual(plan("pull_request", "Core/Tests/ShionKitTests/PictureTests.swift", "README.md"), (False, "Core"))
        self.assertEqual(plan("pull_request", "Core/Tests/ShionKitTests/PictureTests.swift", "Tests/ShionUITests/NativeWindowTests.swift"), (False, everything))
        # The scripts that run the tests are checked with all of them.
        self.assertEqual(plan("pull_request", "scripts/test_swift.sh"), (False, everything))
        self.assertEqual(plan("pull_request"), (True, everything))
        self.assertEqual(manual(swift=True)["swift_packages"], everything)

    def test_a_push_covers_everything_since_the_last_green_one(self):
        with patch.dict(os.environ, {"GITHUB_REPOSITORY": "o/r"}):
            with patch("scripts.ci_plan.subprocess.check_output", return_value="a" * 40 + "\n") as ask:
                self.assertEqual(last_green("reborn"), "a" * 40)
                self.assertIn("branch=reborn&event=push&status=success", ask.call_args.args[0][2])
            for failure in (FileNotFoundError(), subprocess.CalledProcessError(1, "gh")):
                with patch("scripts.ci_plan.subprocess.check_output", side_effect=failure):
                    self.assertEqual(last_green("reborn"), "")
        # No green push yet, or GitHub did not say: everything runs.
        self.assertEqual(changed_files("null"), [])
        self.assertEqual(self.tasks(select("push", "refs/heads/reborn", {}, [])), FULL | {"screenshots"})

        with tempfile.TemporaryDirectory() as tmp:
            for name, text in (("event.json", json.dumps({"before": "b" * 40})), ("summary.md", ""), ("output.txt", "")):
                (Path(tmp) / name).write_text(text)
            env = {
                "GITHUB_EVENT_NAME": "push",
                "GITHUB_REF": "refs/heads/reborn",
                "GITHUB_EVENT_PATH": f"{tmp}/event.json",
                "GITHUB_STEP_SUMMARY": f"{tmp}/summary.md",
                "GITHUB_OUTPUT": f"{tmp}/output.txt",
            }
            with patch.dict(os.environ, env), patch("scripts.ci_plan.last_green", return_value="a" * 40) as green, \
                    patch("scripts.ci_plan.changed_files", return_value=["Core/Tests/ShionKitTests/ShionTests.swift"]) as changed:
                ci_plan.main()
            green.assert_called_once_with("reborn")
            changed.assert_called_once_with("a" * 40)
            self.assertIn("core=true\nswift=true\nmac=false", (Path(tmp) / "output.txt").read_text())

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
