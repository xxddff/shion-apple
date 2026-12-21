from contextlib import redirect_stdout
from io import StringIO
from unittest import TestCase

from scripts.ci_plan import ui_methods
from scripts.simulator import check, select_device


class SimulatorTests(TestCase):
    def test_device_selection_only_requires_the_requested_family(self):
        def device(name):
            return dict(name=name, udid=name, state="Shutdown", isAvailable=True)
        devices = {"runtime.iOS-26-0": [device("iPad Air")],
                   "runtime.iOS-26-5": [device("iPad Pro"), device("iPad Pro 11-inch")]}
        self.assertEqual(select_device(devices, "iPad"), ("iPad Pro 11-inch", "iPad Pro 11-inch", "26.5", "Shutdown"))
        with self.assertRaises(ValueError):
            select_device(devices, "iPhone")

    def results(self, names):
        summary = dict(result="Passed", failedTests=0, skippedTests=0, totalTestCount=len(names),
                       passedTests=len(names), devicesAndConfigurations=[{"device": {"deviceName": "iPhone 17 Pro"}}])
        nodes = [dict(nodeType="Test Case", name=name + "()", result="Passed") for name in names]
        return summary, {"testNodes": [{"nodeType": "Test Suite", "children": nodes}]}

    def test_single_and_full_summaries_do_not_depend_on_console_banners(self):
        methods = ui_methods()
        with redirect_stdout(StringIO()):
            check(*self.results(methods), "iPhone", "")
            check(*self.results(methods[:1]), "iPhone", methods[0])

    def test_wrong_device_missing_or_wrong_method_and_skips_fail(self):
        methods = ui_methods()
        summary, cases = self.results(methods[:1])
        for device, method in (("iPad", methods[0]), ("iPhone", methods[1]), ("iPhone", "")):
            with self.subTest(device=device, method=method), self.assertRaises(ValueError):
                check(summary, cases, device, method)
        for kwargs in ({"skippedTests": 1}, {"failedTests": 1}, {"passedTests": 0}):
            with self.assertRaises(ValueError):
                check({**summary, **kwargs}, cases, "iPhone", methods[0])
