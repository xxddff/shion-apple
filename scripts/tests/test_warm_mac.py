"""手上的样子怎么做成提交、日志里挑哪几行，不用 Mac 也能试。"""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

import scripts.warm_mac as warm


class WarmMacTests(unittest.TestCase):
    def test_a_snapshot_has_what_changed_but_not_files_nobody_added(self):
        with tempfile.TemporaryDirectory() as folder:
            def git(*args):
                return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@localhost", *args], cwd=folder, check=True, capture_output=True, text=True).stdout.strip()

            git("init", "-q")
            for name in ("改过的", "删掉的", "没动的"):
                (Path(folder) / name).write_text("原来")
            git("add", "-A"); git("commit", "-qm", "开头")
            (Path(folder) / "改过的").write_text("改了")
            (Path(folder) / "删掉的").unlink()
            (Path(folder) / "加了的").write_text("新的"); git("add", "加了的")
            (Path(folder) / "私人的").write_text("不该公开")
            before = git("status", "--porcelain")
            made = warm.snapshot({"filter": "ComposerTests", "pictures": False}, cwd=Path(folder))
            self.assertEqual(set(git("-c", "core.quotepath=off", "ls-tree", "--name-only", made).splitlines()), {"改过的", "没动的", "加了的"})
            self.assertEqual(git("show", f"{made}:改过的"), "改了")
            self.assertEqual(json.loads(git("log", "-1", "--format=%B", made))["filter"], "ComposerTests")
            self.assertEqual(git("status", "--porcelain"), before)

    def test_only_the_lines_that_matter_once_each(self):
        path = "/Users/runner/work/shion-apple/shion-apple/Sources/A.swift"
        log = (f"[12 / 40] ShionUI\nerror: SwiftCompile normal arm64 {path} failed with a nonzero exit code.\n\x1b[1;31m{path}:3:4: error: 少了一个括号\x1b[0m\n"
               f"  |   `- error: 少了一个括号\n{path}:3:4: error: 少了一个括号\nerror: Build failed\n✔ Test 好的() passed\n✘ Test 坏的() failed\n")
        self.assertEqual(warm.worth_reading(log), "Sources/A.swift:3:4: error: 少了一个括号\n✘ Test 坏的() failed")


if __name__ == "__main__":
    unittest.main()
