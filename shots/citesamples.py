#!/usr/bin/env python3
"""回答里带出处的样例。标记照真服务端的样子，二十来个字。人和事都是编的。用法：citesamples.py <输出目录>"""
import hashlib, sys
sys.argv = [sys.argv[0], sys.argv[1]]
from samples import answer, ask, write
def f(name, size=48, kind="text/plain"): return dict(id=hashlib.sha256(name.encode()).hexdigest(), name=name, mediaType=kind, size=size, unread=False)
PLAN, NOTE = f("计划.txt"), f("研究计划书 第三章 方法 山田老师批注版 v12.md", 18213, "text/markdown")
def build(text, places):
    """{1} 换成第一条出处。places：[(文件, 原句, 核对到没有, 页码或时间)]"""
    cites, seen = [], 0
    while "{" in text:
        i = text.index("{"); j = text.index("}", i); file, quote, found, more = places[int(text[i + 1:j]) - 1]; seen += 1
        mark = "c3f9a1b2c4d5e6f70" + format(seen * 37, "x"); text = text[:i] + f"[^{mark}]" + text[j + 1:]
        cites.append(dict(mark=mark, name=file["name"], fileId=file["id"], quote=quote, found=found) | more)
    return dict(blocks=[dict(type="text", id="b-a1", text=text, cites=cites)])
P = [(PLAN, "计划招募 ４８ 人。", True, {}), (PLAN, "报名周四截止。", False, {}), (NOTE, "两组随机分配，每组 24 人，干预持续八周。", True, {}), (NOTE, "前后测各一次", True, dict(page=3)),
     (f("录音 12-24.m4a", 18000000, "audio/mp4"), "下周二之前把图注补上。", True, dict(startMs=754000, endMs=761000)), (NOTE, "The effect was small (d = 0.21), and two of the trials failed to replicate it.", True, dict(page=12)),
     (PLAN, "地点在三楼 302。", True, {}), (PLAN, "请带学生证。", True, {}), (NOTE, "缺失值用多重插补处理。", True, dict(page=5)), (NOTE, "显著性水平设为 .05。", True, dict(page=6)), (PLAN, "雨天照常。", True, {}), (NOTE, "访谈每次约 40 分钟。", True, dict(page=8))]
SHORT = """人数{1}。

**计划招 48 人**{1}，周四截止{2}。要点：

- 两组随机分配{3}
    - 前后测各一次{4}
- 图注下周二之前补{5}

| 项 | 写了什么 |
|---|---|
| 效果 | 不大{6} |
| 地点 | 三楼{7} |

代码里的不算：`[^a]`。"""
LONG = "人数{1}。\n\n" + "\n\n".join(f"## 第 {n} 点\n\n这一段说得长一点，好让回答有好几屏那么高。先看整体，再看细节，最后回到要不要改。" * 1 + f"原件里是这么写的{{{n}}}，所以先照这个来。\n\n- 先核对一遍\n- 再问山田老师\n- 改完重新发一份" for n in range(1, 13))
q = ask("q1", "要招几人，什么时候截止？方法怎么写的？", files=[PLAN, NOTE])
write("cites-short", "要招几人，何时截止", [q, answer("a1", "q1", "") | build(SHORT, P)])
write("cites-long", "把两份材料过一遍", [q, answer("a1", "q1", "") | build(LONG, P)])
write("cites-running", "写到一半", [q | dict(phase="running"), answer("a1", "q1", "", "running") | build("人数{1}。\n\n接着看方法，两组随机分配{3}，", P)], state="running", activeRunId="r-a1")
