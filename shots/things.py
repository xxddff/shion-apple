#!/usr/bin/env python3
"""造几份拿来带的文件，名字和内容都是编的。用法：things.py <放哪里>"""
import os, struct, subprocess, sys, zipfile, zlib
from pathlib import Path
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
def png(path, w, h, noise=False):
    rows = bytearray()
    for y in range(h): rows += b"\0" + (os.urandom(w * 3) if noise else bytes(v for x in range(w) for v in ((x * 255 // w), (y * 255 // h), 160)))
    chunk = lambda t, d: struct.pack("!I", len(d)) + t + d + struct.pack("!I", zlib.crc32(t + d))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack("!2I5B", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(rows), 1)) + chunk(b"IEND", b""))
png(out / "图 1 分组示意.png", 320, 200); png(out / "图 2 前后对比.png", 200, 320); png(out / "clip.png", 420, 260)
png(out / "大图 20MB.png", 2650, 2650, noise=True)
(out / "会议记录.txt").write_text("12 月 24 日 组会\n山田：下周二之前把图注补上。\n田中：数据已经核对过。\n" * 6)
(out / "同一份 甲.txt").write_text("一样的内容"); (out / "同一份 乙.txt").write_text("一样的内容"); (out / "空文件.txt").write_text("")
(out / "成绩 第二批.csv").write_text("组,n,平均\n对照,24,12.4\n实验,24,13.9\n" * 40)
(out / "note.md").write_text("# 笔记\n\n- 先补签字\n" * 90)
(out / "2026年度冬学期 研究计划书 第三章 方法部分 过去时修改版 山田老师批注 最终版（真的最终版）v12.docx").write_bytes(os.urandom(48213))
(out / "令和8年度 研究計画書（第三章・方法）山田先生コメント反映済み 最終版の最終版 v12.docx").write_bytes(os.urandom(51222))
(out / "Winter term research plan - chapter 3 methods, past tense, with Prof. Yamada's comments, final FINAL v12.docx").write_bytes(os.urandom(53111))
(out / "スケジュール.xlsx").write_bytes(os.urandom(18431)); (out / "発表スライド.key").write_bytes(os.urandom(700000)); (out / "录音 12-24.m4a").write_bytes(os.urandom(1800000)); (out / "演示.mov").write_bytes(os.urandom(3300000))
with zipfile.ZipFile(out / "资料.zip", "w") as z: z.writestr("a.txt", "x" * 4000)
def pdf(path):
    body = b"%PDF-1.4\n"; at = []
    for i, o in enumerate([b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>", b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]>>"], 1): at.append(len(body)); body += b"%d 0 obj" % i + o + b"endobj\n"
    x = len(body); path.write_bytes(body + b"xref\n0 4\n0000000000 65535 f \n" + b"".join(b"%010d 00000 n \n" % a for a in at) + b"trailer<</Size 4/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF" % x)
pdf(out / "申请书 签过字的.pdf"); (out / "一个文件夹").mkdir(exist_ok=True); (out / "一个文件夹" / "里面.txt").write_text("字")
wall = "/System/Library/CoreServices/DefaultBackground.jpg"
subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "90", "-z", "4000", "4000", wall, "--out", str(out / "照片 4000.jpg")], capture_output=True)
subprocess.run(["sips", "-s", "format", "jpeg", "-Z", "900", wall, "--out", str(out / "合照.jpg")], capture_output=True)
for f in sorted(out.iterdir()): print(f"{f.stat().st_size:>10} {f.name}")
