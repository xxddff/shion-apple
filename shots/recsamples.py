#!/usr/bin/env python3
"""录音的卡片、长讨论。用法：recsamples.py <放哪里>。要先跑 samples.py"""
import sys
from pathlib import Path
sys.argv = [sys.argv[0], sys.argv[1]]
sys.path.insert(0, str(Path(__file__).parent))
from samples import RICH, TABLE, answer, ask, write
rec = lambda sides=("microphone", "computer"): dict(startedAt="2026-12-24T01:00:00.000Z", sources=list(sides), sleeps=[dict(atMs=600000, ms=900000)])
def sound(id, name, state, size=43_200_000, ms=None, recording=None, type="audio/mp4", **more):
    status = dict(state=state) | {k: more.pop(k) for k in ("untilMs", "problem") if k in more}
    return dict(id=(id * 64)[:64], name=name, mediaType=type, size=size, transcript=status) | (dict(durationMs=ms) if ms else {}) | (dict(recording=recording) if recording else {}) | more
hour = 5_400_000
write("rec-cards", "第三回研究方法论", [
    ask("q1", "整理一下今天要交的东西", files=[sound("a", "录音 2026-12-24 10-00-00.m4a", "done", ms=hour, untilMs=hour, recording=rec(), unread=False, readUntilMs=4_080_000), dict(id="b" * 64, name="讲义 第3回.txt", mediaType="text/plain", size=18_200, unread=False), dict(id="c" * 64, name="图 2 前后对比.png", mediaType="image/png", size=210_000, width=200, height=320, unread=False)]),
    answer("a1", "q1", "读到 01:08:00。要交三样：\n\n1. 申请书，下周三 17:00 前\n2. 成绩单原件\n3. 研究计划，不超过 2 页"),
    ask("q2", "", files=[sound("d", "语音备忘录 12-23.m4a", "done", size=253_707, ms=17_000, untilMs=17_000, type="audio/x-m4a", unread=True)]),
    ask("q3", "这段也看看", files=[sound("e", "录音 2026-12-24 13-05-12.m4a", "failed", recording=rec(("computer",)), problem=dict(code="transcription_unavailable", params={}), unread=True), sound("f", "とても長い名前の録音ファイル 令和8年度 第3回 研究方法論 山田先生 補講 最終版.m4a", "failed", ms=9_000_000, problem=dict(code="transcription_uncertain", params={}), unread=True)]),
    answer("a3", "q3", "这两份录音都没转成文字，我还没读到里面的内容。"),
    ask("q4", "刚才那段会", phase="running", files=[sound("1", "录音 2026-12-24 15-30-00.m4a", "running", ms=hour, untilMs=1_830_000, recording=rec())])], state="running", activeRunId="r-a4")
long = []
for i in range(30): long += [ask(f"q{i}", f"第 {i + 1} 个问题：再把第三章的方法部分看一遍，哪里还要改"), answer(f"a{i}", f"q{i}", RICH if i % 2 else TABLE)]
write("rec-long", "聊了很久的一段", long)
