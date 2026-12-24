#!/usr/bin/env python3
"""带文件的讨论各种样子的样例，给 --shion-sample 用。人和事都是编的。用法：filesamples.py <输出目录>"""
import hashlib, sys
sys.argv = [sys.argv[0], sys.argv[1]]
from samples import MODEL, answer, ask, write          # 同一个目录里的 samples.py
KINDS = dict(png="image/png", jpg="image/jpeg", pdf="application/pdf", txt="text/plain", csv="text/csv", docx="application/vnd.openxmlformats-officedocument.wordprocessingml.document", zip="application/zip", m4a="audio/mp4", mov="video/quicktime", xlsx="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", md="text/markdown", key="application/octet-stream")
def f(name, size, **more): return dict(id=hashlib.sha256(name.encode()).hexdigest(), name=name, mediaType=KINDS[name.rsplit(".", 1)[1]], size=size) | more
LONG = "2026年度冬学期 研究计划书 第三章 方法部分 过去时修改版 山田老师批注 最终版（真的最终版）v12.docx"
OK = "看完了。申请书缺第 2 页的签字，表格和正文对得上。"
write("files-done", "报名材料看看缺什么", [
    ask("q1", "这几份帮我看看缺什么", files=[f("申请书 签过字的.pdf", 231044), f("合照.jpg", 1843200)]), answer("a1", "q1", OK),
    ask("q2", "", files=[f("讲义 03.txt", 1830, unread=True), f("录音 12-24.m4a", 18000000, unread=True)]),
    ask("q3", "录音先不管，把这份方法部分改成过去时，图也一起看", files=[f(LONG, 48213, unread=False), f("图 1 分组示意.png", 40960, unread=False), f("成绩 第二批.csv", 1204, unread=True)]), answer("a3", "q3", "好，改好的在下面。录音没有听，只存着。")])
write("files-phases", "几种进行中的样子", [
    ask("q1", "先看这一份", files=[f("申请书 签过字的.pdf", 231044)]), answer("a1", "q1", OK),
    ask("q2", "再看这两份", "running", files=[f("讲义 03.txt", 1830, unread=True), f("图 1 分组示意.png", 40960)]),
    ask("q3", "", "queued", files=[f("录音 12-24.m4a", 18000000, unread=True), f("成绩 第二批.csv", 1204)])], state="running", activeRunId="r-a2",
    extra=[dict(step="request", key="x", op="ask", sessionId="main", body=dict(branchId="B", inputId="q4", text="这一句还没送到", modelId=MODEL, files=[{k: v for k, v in f("演示.mov", 0).items() if k != "size"}]))])
write("files-failed", "几种没成的样子", [
    ask("q1", "这一句刚开口就停了", "stopped", files=[f("申请书 签过字的.pdf", 231044)]),
    ask("q2", "", "failed", files=[f("讲义 03.txt", 1830, unread=True), f("合照.jpg", 1843200)], problem=dict(code="provider_unavailable", params={}))],
    extra=[dict(step="request", key="x", op="ask", sessionId="main", body=dict(branchId="B", inputId="q3", text="", modelId=MODEL, files=[{k: v for k, v in f("演示.mov", 0).items() if k != "size"}])),
           dict(step="reply", key="x", status=413, body=dict(code="file_too_large", params={}))])
write("files-many", "十二份一起带", [
    ask("q1", "一起看", files=[f(n, s, **m) for n, s, m in [(LONG, 48213, {}), ("合照.jpg", 1843200, {}), ("图 1 分组示意.png", 40960, {}), ("申请书 签过字的.pdf", 231044, {}), ("会议记录.txt", 640, {}), ("成绩 第二批.csv", 1204, {}), ("スケジュール.xlsx", 18431, dict(unread=True)), ("発表スライド.key", 700000, dict(unread=True)), ("录音 12-24.m4a", 18000000, dict(unread=True)), ("演示.mov", 330000000, dict(unread=True)), ("资料.zip", 4120, dict(unread=True)), ("note.md", 1890, {})]]), answer("a1", "q1", OK),
    ask("q2", "只带一份", files=[f("会议记录.txt", 640)]), answer("a2", "q2", "收到。")])
