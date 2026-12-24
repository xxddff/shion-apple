#!/usr/bin/env python3
"""查网页、开网页、引用网页的各种样子。用法：websamples.py <放哪里>"""
import sys
from pathlib import Path
sys.argv = [sys.argv[0], sys.argv[1]]
sys.path.insert(0, str(Path(__file__).parent))
from samples import AT, answer, ask, write
AT3 = AT.format(51)
def look(n, query, state="done", code=None): return dict(type="search", id=f"s{n}", fallbackText=query, data=dict(tool="web_search", query=query, state=state) | (dict(problem=dict(code=code, params={})) if code else {}))
def page(n, url, name=None, state="done", code=None): return dict(type="search", id=f"p{n}", fallbackText=url, data=dict(tool="open_page", query=url, state=state, url=url) | (dict(opened=dict(fileId=f"{n:064x}", name=name, at=AT3)) if name is not None else {}) | (dict(problem=dict(code=code, params={})) if code else {}))
def text(words, *cites): return dict(type="text", id="t", text=words, cites=[dict(mark=m, fileId=f"{n:064x}", name=name, url=url, quote=quote, found=found) for m, n, name, url, quote, found in cites])
LIB, EVENTS = "https://library.example.org/calendar", "https://library.example.org/events/2026/12/winter-special-exhibition-and-temporary-closure"
SAID = "这家图书馆周六 **16:00** 关门[^c3f9a1b2c4d5e6f702]，周日全天休息[^c3f9a1b2c4d5e6f703]。临时闭馆的消息没能核实。"
CITES = [("c3f9a1b2c4d5e6f702", 2, "示例图书馆开放时间", LIB, "本周六 10:00 至 16:00 开放。", True), ("c3f9a1b2c4d5e6f703", 3, "年末特別展と臨時休館のお知らせ（12 月 29 日〜1 月 3 日）", EVENTS, "日曜日は終日休館です。", False)]
one = lambda blocks, phase="done": {**answer("a1", "q1", ""), "blocks": blocks, "phase": phase}
write("web-short", "示例图书馆周六几点关门", [ask("q1", "示例图书馆周六几点关门？"), one([look(1, "示例图书馆 周六 开放时间"), page(2, LIB, "示例图书馆开放时间"), look(4, "示例图书馆 临时闭馆", "failed", "search_rate_limited"), text(SAID, *CITES)])])
write("web-running", "示例图书馆周六几点关门", [ask("q1", "示例图书馆周六几点关门？", "running"), one([look(1, "示例图书馆 周六 开放时间"), page(2, LIB, "示例图书馆开放时间"), page(5, "https://library.example.org/private", None, "failed", "page_unavailable"), look(4, "示例图书馆 临时闭馆", "failed", "search_unavailable"), page(6, EVENTS, None, "running")], "running")], state="running", activeRunId="r-a1")
write("web-many", "三家图书馆比一比", [ask("q1", "三家图书馆周六都开到几点？"), one([look(1, "东区图书馆 周六"), page(2, LIB, "示例图书馆开放时间"), page(3, EVENTS, "年末特別展と臨時休館のお知らせ（12 月 29 日〜1 月 3 日）"), page(7, "https://east.example.org/", ""), look(8, "西区图书馆 周六 几点关门 2026 年 12 月"), text(SAID, *CITES)]),
    ask("q2", "再看看这个网页"), {**answer("a2", "q2", ""), "phase": "stopped", "blocks": [page(9, "https://north.example.org/hours", None, "stopped"), dict(type="text", id="t2", text="还没看完")]}])
