"""把要防的错误一个一个放回去，看测试拦不拦得住。在仓库根目录跑。拦不住的会列出来，并以失败结束。"""
import re, subprocess, sys
from pathlib import Path

TAPE, RECORDER, PICKUP = (f"Sources/ShionMacSystem/{name}.swift" for name in ("Tape", "Recorder", "Pickup"))
WRONG = [
    ("断断续续的也当好的", PICKUP, "whole = heard.samples.count(where: { $0 == 0 }) * 8 > heard.samples.count ? 0 :", "whole = heard.samples.allSatisfy({ $0 == 0 }) ? whole :"),
    ("停顿一下就当坏了", PICKUP, "if whole > 0.5 {", "if whole > 1.5 {"),
    ("两边的时钟差不管", TAPE, "broken || abs(off) < 4 ? to - from : to - end", "to - from"),
    ("新旧两套同时交的挤在一起", TAPE, "guard count > (to - from) / 2, let", "guard count > 0, let"),
    ("断过的地方不留空", TAPE, "if broken { fill(to: from) }", ""),
    ("不等晚到的声音", TAPE, "max(on.map(\\.lane.end).min() ?? current, current - Lane.rate)", "current"),
    ("不分段落盘", TAPE, "writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)", ""),
    ("关了那一路，设备没关", TAPE, "line.pickup?.close(); line.pickup = nil; line.problem = nil", "line.pickup = nil; line.problem = nil"),
    ("开着的又开一次，断了重来", TAPE, "        guard line.isOn != on else { return }\n", ""),
    ("关了以后才开成的，留着没关", TAPE, "guard line.pickup === pickup else { pickup.close(); return }", "guard line.pickup === pickup else { return }"),
    ("换了麦克风不理", TAPE, " || line.pickup?.isCurrent == false", ""),
    ("设备没动静不理", TAPE, "now.awake - line.heard > 3 || ", ""),
    ("没给权限也反复去开", TAPE, "if refused {", "if false {"),
    ("错误号没了", TAPE, "(error as? AudioHardwareError)?.error ?? kAudioHardwareUnspecifiedError", "(error as NSError).code"),
    ("没录到的也说录了", TAPE, "if problem == nil, !recording.sources.contains(source)", "if !recording.sources.contains(source)"),
    ("睡着过不记", TAPE, "if away - slept > 1 {", "if false {"),
    ("没声音不计数", TAPE, "if peak > 0.001 {", "if true {"),
    ("音量不清零", TAPE, "        for line in lines.values { line.level = 0 }\n", ""),
    ("左右放反", TAPE, "mixed[j * 2 + i] = sample", "mixed[j * 2 + 1 - i] = sample"),
    ("录着还能另起一段", RECORDER, "guard recording == nil else { return }", ""),
    ("正在录的也算没停好", RECORDER, " && one.id != recording?.id", ""),
    ("写不了也不说", RECORDER, "self.recording = nil; trouble = Problem(RecorderProblem.unwritable)", "self.recording = nil"),
    ("找回以后不记下", RECORDER, "            try? one.save(in: folder)\n", ""),
]
survived = []
for name, path, old, new in WRONG:
    file = Path(path); good = file.read_text()
    assert good.count(old) == 1, (name, good.count(old))
    file.write_text(good.replace(old, new))
    try:
        run = subprocess.run(["swift", "test", "--filter", "RecorderTests|HealthTests|LaneTests"], capture_output=True, text=True, timeout=400)
        out = run.stdout + run.stderr
        failed = sorted(set(re.findall(r'Test "?([\w]+)[(\w: )]*"? (?:recorded an issue|failed)', out)))
        if "error:" in out and "Test run" not in out: print(f"？ {name}：没编过", [l for l in out.splitlines() if "error:" in l][:2]); survived.append(name)
        elif run.returncode == 0: print(f"✗ {name}：没拦住"); survived.append(name)
        else: print(f"✓ {name}：{'、'.join(failed)}")
    except subprocess.TimeoutExpired: print(f"✓ {name}：卡住不动了")
    finally: file.write_text(good)
    sys.stdout.flush()
sys.exit(f"没拦住：{survived}" if survived else 0)
