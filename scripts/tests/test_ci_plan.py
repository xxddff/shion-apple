"""Exercise dispatches and change selection without running any Apple tools."""
import re
import unittest
from unittest.mock import patch

from scripts.ci_plan import changed_files, select


def manual(**kwargs):
    return select("workflow_dispatch", "refs/heads/feature", kwargs)


class SelectionTests(unittest.TestCase):
    def tasks(self, plan):
        return {name for name, flag in plan.items() if flag is True and name != "build_first"} | set(plan["devices"])

    def test_builds_are_independent(self):
        self.assertEqual(self.tasks(manual()), {"mac"})
        for key in ("mac", "swift", "protocol", "xcode", "ios_build"):
            with self.subTest(key=key):
                self.assertEqual(self.tasks(manual(**{key: "true"})), {key})
        self.assertTrue(manual(ios_build=True)["build_first"])
        self.assertEqual(self.tasks(manual(mac=True, xcode=True, swift=False)), {"mac", "xcode"})

    def test_device_archive_is_explicit_and_needs_matching_project(self):
        self.assertEqual(self.tasks(manual(archive_ios="true")), {"archive_ios", "xcode"})
        self.assertEqual(self.tasks(manual(mac=True, archive_ios=True)), {"archive_ios", "xcode", "mac"})
        self.assertNotIn("archive_ios", self.tasks(manual(full=True)))
        with self.assertRaises(ValueError):
            select("workflow_dispatch", "refs/tags/v1", {"archive_ios": True})

    def test_single_device_and_shared_build(self):
        for device in ("iPhone", "iPad"):
            request = manual(**{device.lower(): "true"})
            self.assertEqual(self.tasks(request), {device})
            self.assertFalse(request["build_first"])
        self.assertFalse(manual(iphone=True, ios_build=True)["build_first"])
        both = manual(iphone=True, ipad=True)
        self.assertEqual(self.tasks(both), {"iPhone", "iPad"})
        self.assertTrue(both["build_first"])

    def test_exact_swift_method_class_and_qualified_selector(self):
        name = "ConversationWireTests/testServerConversationExchange"
        test = "ShionProtocolTests." + name
        for selector in (name, test, "testServerConversationExchange", "ConversationWireTests"):
            plan = manual(swift_filter=selector)
            self.assertEqual(self.tasks(plan), {"swift"})
            self.assertRegex(test, plan["swift_filter"])
        self.assertNotRegex(test + "Extra", manual(swift_filter=name)["swift_filter"])
        self.assertNotRegex("ShionProtocolTests.My" + name, manual(swift_filter=name)["swift_filter"])

    def test_mobile_method_does_not_schedule_a_second_device(self):
        method = "testProviderModelAndThinkingSelection"
        self.assertEqual(self.tasks(manual(ui_test=method)), {"iPhone"})
        self.assertEqual(self.tasks(manual(ipad="true", ui_test=method)), {"iPad"})
        self.assertEqual(manual(iphone=True, ipad=True, ui_test=method)["ui_test"], method)

    def test_invalid_filters_fail_closed(self):
        for kwargs in ({"swift_filter": "NoSuchTests"}, {"swift_filter": "a.*"},
                       {"swift_filter": "ConversationWireTests/testDoesNotExist"},
                       {"ui_test": "testBad\nmac=true"}, {"ui_test": "testMissing"},
                       {"full": "true", "swift_filter": "ConversationWireTests"}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                manual(**kwargs)

    def test_screenshots_only_run_the_selected_ui(self):
        windows = manual(capture_screenshots=True)
        self.assertEqual(self.tasks(windows), {"swift", "screenshots"})
        self.assertTrue(re.search(windows["swift_filter"], "ShionUITests.QuickAskPanelTests/testWindow"))
        self.assertEqual(self.tasks(manual(iphone=True, capture_screenshots=True)), {"iPhone", "screenshots"})

    def test_paths_and_fallbacks(self):
        def files(*names):
            return self.tasks(select("pull_request", "refs/pull/1/merge", {}, names))
        self.assertEqual(files("README.md", "docs/demo.png"), set())
        self.assertEqual(files("Apps/ShionMac/ShionMacApp.swift", "README.md"), {"mac"})
        self.assertEqual(files("Sources/ShionUI/MacMessageInput.swift"), {"swift", "mac"})
        self.assertEqual(files("Tests/ShionUITests/NativeWindowTests.swift"), {"swift"})
        self.assertEqual(files("Apps/ShionIOS/Info.plist", "Tests/AppleUITests/T.swift"), {"iPhone", "iPad"})
        self.assertEqual(files("scripts/package_xcode.sh"), {"xcode"})
        self.assertEqual(files("scripts/codegen_swift.py"), {"protocol"})
        expected = {"mac", "swift", "protocol", "iPhone", "iPad", "xcode"}
        self.assertEqual(self.tasks(manual(full="true")), expected)
        for paths in ((), ("future.config",), ("Sources/ShionUI/MessageComposer.swift",), ("project.yml",)):
            self.assertEqual(files(*paths), expected)

    def test_tag_is_never_an_ios_build(self):
        self.assertEqual(self.tasks(select("push", "refs/tags/v2", {})), {"mac", "swift", "protocol"})

    def test_diff_includes_both_sides_of_a_rename_and_preserves_newlines(self):
        self.assertEqual(changed_files("0"*40), [])
        with patch("scripts.ci_plan.subprocess.check_output", return_value=b"Apps/ShionMac/old\0docs/new\nfile\0") as diff:
            self.assertEqual(changed_files("f"*40), ["Apps/ShionMac/old", "docs/new\nfile"])
            self.assertIn("--no-renames", diff.call_args.args[0])
