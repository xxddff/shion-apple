#!/usr/bin/env python3
"""在一台一直开着的 Mac 上编译、跑测试，不用排队，也不用从头编。

  scripts/warm_mac.py                                  编一遍：核心、界面、App 和全部测试代码
  scripts/warm_mac.py ComposerTests                    跑这一组测试，名字的写法和 CI 的 swift_filter 一样
  scripts/warm_mac.py CitationUITests --pictures 目录    测试里存的真窗口截图也带回来
  scripts/warm_mac.py --run '命令' --pictures 目录       在那台 Mac 上跑别的，从仓库根目录跑，往 $OUT 里放的都带回来

拿去的是手上现在的样子，改了没提交的也算；新加的文件要先 `git add`，免得把不该公开的一起推上去。
没有开着的 Mac 就开一台，这一次要排队。二十分钟没人用，它自己关。只图快，合并还是看 PR 自己的检查。

怎么传：把手上的样子做成一个提交，推到 refs/warm/in/<时刻>；那边做完，把日志和截图推到 refs/warm/out/<时刻>。
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import ci_plan  # noqa: E402

IDLE, LIFE = 20 * 60, 5.4 * 3600        # 闲多久就关；一台最多开六小时，留一点收尾
# 日志里要紧的那几行
WORTH = re.compile(r"\berror:|✘|recorded an issue|Fatal error|unexpected signal|Executed \d+ tests|Test run with|Verified \d+|Build complete|^ERROR|No matching")

# 同一个错又说一遍的
DOUBLE = re.compile(r"^error: (SwiftCompile|Build failed|fatalError)|^\s*\|")
RUNNER = "/Users/runner/work/shion-apple/shion-apple/"


def git(*args, env=None, cwd=ROOT, check=True):
    done = subprocess.run(["git", *args], cwd=cwd, env={**os.environ, **(env or {})}, capture_output=True, text=True)
    if check and done.returncode:
        raise SystemExit(f"git {args[0]}：{done.stderr.strip()}")
    return done.stdout.strip()


def commit(tree, message, cwd=ROOT):
    who = {f"GIT_{role}_{key}": value for role in ("AUTHOR", "COMMITTER") for key, value in (("NAME", "warm-mac"), ("EMAIL", "warm-mac@localhost"))}
    return git("commit-tree", tree, "-m", message, env=who, cwd=cwd)


def snapshot(request, cwd=ROOT):
    """手上现在的样子，做成一个提交。不碰分支，也不碰暂存区。"""
    with tempfile.TemporaryDirectory() as folder:
        index = {"GIT_INDEX_FILE": f"{folder}/index"}
        shutil.copy(git("rev-parse", "--path-format=absolute", "--git-path", "index", cwd=cwd), f"{folder}/index")
        git("add", "-u", ":/", env=index, cwd=cwd)
        return commit(git("write-tree", env=index, cwd=cwd), json.dumps(request), cwd=cwd)


def worth_reading(log, most=60):
    """日志里要紧的行，重复的只留一次，路径从仓库算起。"""
    lines = (line.strip().removeprefix(RUNNER) for line in re.sub(r"\x1b\[[0-9;]*m", "", log).splitlines() if WORTH.search(line) and not DOUBLE.search(line))
    return "\n".join([line[:300] for line in dict.fromkeys(lines)][-most:])


# ---------- 这一头：推过去，等结果


def running():
    """开着的、排着队的那一台，没有就是空的。"""
    runs = json.loads(subprocess.check_output(["gh", "api", "repos/{owner}/{repo}/actions/runs?branch=warm/on&per_page=10"], cwd=ROOT, text=True))["workflow_runs"]
    return next((run for run in runs if run["status"] != "completed"), None)


def start():
    """开一台。用主干上的那份脚本，手上改到一半的不算。"""
    git("fetch", "-q", "origin", "reborn")
    base = os.environ.get("WARM_BASE") or "FETCH_HEAD"
    git("push", "-q", "-f", "origin", f"{commit(git('rev-parse', base + '^{tree}'), f'开一台 Mac {time.time():.0f}')}:refs/heads/warm/on")


def ask(name, pictures, run):
    try:
        name = ci_plan.swift_match(name)
    except ValueError as problem:
        raise SystemExit(str(problem))
    missed = git("ls-files", "--others", "--exclude-standard").splitlines()
    if missed:
        print(f"没带上的新文件，要带就先 git add：{'、'.join(missed[:5])}{' 等' if len(missed) > 5 else ''}")
    stamp, began, told = str(int(time.time() * 1000)), time.time(), ""
    git("push", "-q", "origin", f"{snapshot({'filter': name, 'pictures': bool(pictures), 'run': run})}:refs/warm/in/{stamp}")
    looked = opened = 0
    while not git("ls-remote", "origin", f"refs/warm/out/{stamp}", check=False):
        if time.time() - began > 45 * 60:
            raise SystemExit("等了四十五分钟还没有结果。")
        if time.time() - looked > 15:
            mac, looked = running(), time.time()
            # 推过去的时候它可能正好在关，所以每次看都算
            if not mac and time.time() - opened > 60:
                start()
                opened = time.time()
            now = "在做" if mac and mac["status"] == "in_progress" else "Mac 还在排队" if mac else "没有开着的 Mac，开一台"
            if now != told:
                print(f"{now}……", flush=True)
                told = now
        time.sleep(3)
    git("fetch", "-q", "--depth", "1", "origin", f"refs/warm/out/{stamp}")
    answer = json.loads(git("log", "-1", "--format=%B", "FETCH_HEAD"))
    log = git("show", "FETCH_HEAD:log.txt")
    folder = Path(tempfile.gettempdir()) / f"warm-mac-{os.getuid()}"
    folder.mkdir(exist_ok=True)
    (folder / "log.txt").write_text(log)
    print(log[-6000:] if run else worth_reading(log) or log[-2000:])
    if pictures:
        Path(pictures).mkdir(parents=True, exist_ok=True)
        shots = [one for one in git("ls-tree", "-r", "--name-only", "-z", "FETCH_HEAD", "pictures/").split("\0") if one]
        for one in shots:
            (Path(pictures) / Path(one).name).write_bytes(subprocess.check_output(["git", "show", f"FETCH_HEAD:{one}"], cwd=ROOT))
        print(f"带回来 {len(shots)} 个文件，在 {pictures}" if shots else "没有要带回来的文件。")
    git("push", "-q", "origin", f":refs/warm/out/{stamp}", check=False)
    print(f"{'过了' if answer['ok'] else '没过'}：在 Mac 上用了 {answer['seconds']} 秒，一共等了 {time.time() - began:.0f} 秒。整份日志：{folder / 'log.txt'}")
    return 0 if answer["ok"] else 1


# ---------- Mac 那一头


def serve():
    began = last = time.time()
    served = 0
    while time.time() - last < (IDLE if served else IDLE / 2) and time.time() - began < LIFE:
        waiting = sorted(line.split("\t")[1] for line in git("ls-remote", "origin", "refs/warm/in/*", check=False).splitlines())
        if not waiting:
            time.sleep(2)
            continue
        ref, stamp = waiting[0], waiting[0].rsplit("/", 1)[1]
        git("fetch", "-q", "--depth", "1", "origin", ref)
        git("push", "-q", "origin", f":{ref}", check=False)
        if time.time() - int(stamp) / 1000 < 3600:       # 太旧的，推的人早不等了
            work(stamp)
            served += 1
        last = time.time()


def work(stamp):
    """编出来的东西都留着，下一份只编改过的。"""
    began = time.time()
    git("checkout", "-q", "-f", "--detach", "FETCH_HEAD")
    git("clean", "-fdq")
    request = json.loads(git("log", "-1", "--format=%B"))
    print(f"{stamp} {request}", flush=True)
    with tempfile.TemporaryDirectory() as folder:
        out, shots = Path(folder) / "out", Path(folder) / "shion-ui-screenshots"
        shots.mkdir()
        env = {**os.environ, "RUNNER_TEMP": folder, "SWIFT_FILTER": request["filter"], "CAPTURE_SCREENSHOTS": str(request["pictures"]).lower(), "OUT": str(shots)}
        env.pop("GITHUB_STEP_SUMMARY", None)
        do = ["bash", "-c", request["run"]] if request.get("run") else ["bash", "scripts/test_swift.sh"] if request["filter"] else ["swift", "build", "--build-tests"]
        try:
            done = subprocess.run(do, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=20 * 60)
            log, ok = done.stdout, done.returncode == 0
        except subprocess.TimeoutExpired as slow:
            log, ok = (slow.stdout or b"").decode(errors="replace") + "\nERROR: 二十分钟还没做完，停了。", False
        out.mkdir()
        (out / "log.txt").write_text(log[-2_000_000:])
        if request["pictures"]:
            shutil.copytree(shots, out / "pictures")
        index = {"GIT_INDEX_FILE": f"{folder}/index", "GIT_WORK_TREE": str(out), "GIT_DIR": str(ROOT / ".git")}
        git("add", "-A", "-f", ".", env=index, cwd=out)
        tree = git("write-tree", env=index, cwd=out)
    answer = {"ok": ok, "seconds": round(time.time() - began)}
    git("push", "-q", "origin", f"{commit(tree, json.dumps(answer))}:refs/warm/out/{stamp}")
    print(answer, flush=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["serve"]:
        serve()
    else:
        read = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
        read.add_argument("filter", nargs="?", default="", help="测试名；不写就只编译")
        read.add_argument("--pictures", metavar="目录", help="把截图和 $OUT 里的文件放到这里")
        read.add_argument("--run", metavar="命令", default="", help="不编也不测，跑这条命令")
        given = read.parse_args()
        sys.exit(ask(given.filter, given.pictures, given.run))
