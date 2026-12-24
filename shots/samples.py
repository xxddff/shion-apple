#!/usr/bin/env python3
"""造几份给真窗口截图用的样例，人和事都是编的。用法：samples.py <输出目录>"""
import json, sys
from pathlib import Path
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
MODEL, AT = "openai/gpt-5.6", "2026-12-24T08:{:02d}:00Z"
model = lambda id, name, account, efforts=("low", "medium", "high"), **more: dict(id=id, name=name, provider=id.split("/")[0], account=account, billing="api", supportsImages=True, efforts=list(efforts), available=True, **more)
MODELS = [model(MODEL, "GPT-5.6", "个人"), model("anthropic/claude-sonnet-5", "Claude Sonnet 5", "研究室"),
          {**model("google/gemini-3.5-pro", "Gemini 3.5 Pro", "个人"), "available": False, "problem": {"code": "account_unavailable", "params": {}}}]
def head(id, title, minute, **more):
    return dict(type="summary", sessionId=id, activeBranchId="B", origin="user", title=title, modelId=MODEL, state="idle", unread=False, needsAction=False, updatedAt=AT.format(minute), **{}) | more
OTHERS = [head("s2", "奖学金申请书 第二稿", 40, needsAction=True), head("s3", "山田先生のメール、どう返す？", 35, unread=True), head("s4", "查了 15 篇，这三篇先看", 30, origin="shion", unread=True),
          head("s5", "n=48 那组数据怎么画误差线", 20), head("s6", "Café の 🇯🇵 メニューを訳して", 10, origin="quick", folded=True), head("s8", "この単語の読み方", 8, origin="quick", folded=True), head("s7", "一个特别长的标题：把第三章的方法部分改成过去时，然后检查所有的图表编号是不是连着的", 5)]
def ask(id, text, phase="done", **more): return dict(type="input", inputId=id, phase=phase, at=AT.format(50), text=text) | more
def answer(id, q, text, phase="done", **more): return dict(type="answer", answerId=id, runId="r-" + id, inputIds=[q] if isinstance(q, str) else q, modelId=MODEL, phase=phase, at=AT.format(51), blocks=[dict(type="text", id="b-" + id, text=text)]) | more
def write(name, title, lines, extra=(), **state):
    main = head("main", title, 55, **state)
    steps = [dict(step="send", frame=dict(type="subscribe", scope="index", sub="i")),
             dict(step="receive", frame=dict(type="snapshot", sub="i", n=0, value=dict(type="index", protocolVersion=1, serverVersion="0.1.0", models=MODELS, sessions=[main] + OTHERS, pendingActionCount=1))),
             dict(step="send", frame=dict(type="subscribe", scope="session", sub="m", sessionId="main")),
             dict(step="receive", frame=dict(type="snapshot", sub="m", n=0, value=dict(type="session", summary=main, hasOlder=len(lines) > 6, lines=lines)))] + list(extra)
    (out / f"{name}.jsonl").write_text("".join(json.dumps(s, ensure_ascii=False) + "\n" for s in steps))

RICH = """## 报名要交的三样

截止是 **12 月 28 日（周一）17:00**，窗口在 *学生支援课*，不收邮件。

1. 申请书，要导师签字
   - 山田老师周四下午在研究室
   - 签字栏在第 2 页最下面
2. 成绩单原件，`証明書発行機` 上就能打
3. 研究计划，**不超过 2 页**

> 去年有人因为用了旧版表格被退回，请从[课程主页](https://example.ac.jp/form)重新下载。

---

今天能做完的是第 2 样。"""
TABLE = """按组整理好了，两组差得不多：

| 组 | n | 平均 | 标准差 | p |
|---|---:|---:|---:|---|
| 对照 | 24 | 12.4 | 2.1 | – |
| 实验 | 24 | 13.9 | 2.6 | 0.041 |

效应量是 $d = \\frac{\\bar{x}_1 - \\bar{x}_2}{s_p} \\approx 0.63$。画误差线用这段就行：

```python
import matplotlib.pyplot as plt

means, errors = [12.4, 13.9], [2.1 / 24 ** 0.5, 2.6 / 24 ** 0.5]
plt.bar(["对照", "实验"], means, yerr=errors, capsize=6)  # 误差线用标准误，不是标准差
plt.ylabel("得分")
plt.savefig("fig3.pdf", bbox_inches="tight")
```

- [x] 数据已经核对过
- [ ] 图注还要补上 n"""
write("rich", "报名要交哪些材料", [ask("q1", "帮我看看这份通知，报名要交哪些材料？下周一之前来得及吗"), answer("a1", "q1", RICH)])
write("table", "n=48 那组数据怎么画误差线", [ask("q1", "两组各 24 人，这组数据怎么画误差线？"), answer("a1", "q1", TABLE)])
write("running", "组会稿改到第几版了", [
    ask("q1", "组会稿现在是哪一版？"), answer("a1", "q1", "最新的是 **第 4 版**，昨晚 23:10 存的。和第 3 版比，只改了讨论部分的两段。"),
    ask("q2", "把结论那段改短一点，再给我一个能直接念的版本", "running"),
    answer("a2", "q2", "好，先把结论压到三句：\n\n1. 实验组的得分更高，差别不大但稳定。\n2. 效果主要来自前两周。\n3. 样本只有 48 人，**不能推到其他年级\n\n```text\n念的版本：我们比较了两组学生的", "running"),
    ask("q3", "顺便看看有没有错别字", "queued")], state="running", activeRunId="r-a2")
write("states", "几种没答成的样子", [
    ask("q1", "这一条答到一半我停了", "stopped"), answer("a1", "q1", "先说结论：可以延期，但要在 26 日之前", "stopped"),
    ask("q2", "这一条供应商出错了", "failed", problem=dict(code="provider_unavailable", params={})), answer("a2", "q2", "", "failed", problem=dict(code="provider_unavailable", params={}))],
    extra=[dict(step="request", key="x", op="ask", sessionId="main", body=dict(branchId="B", inputId="q3", text="这一条服务端没答应，因为模型用不了", modelId=MODEL)),
           dict(step="reply", key="x", status=409, body=dict(code="model_unavailable", params=dict(modelId=MODEL)))])
JA = """## 山田先生への返信案

お世話になっております。田中です。

木曜日の **14時から** でしたら伺えます。申請書は2ページ目の署名欄だけ、お願いできますでしょうか。

- 締切は **12月28日（月）17:00**
- 成績証明書は `証明書発行機` で取得済みです

ご確認のほど、よろしくお願いいたします。"""
write("ja", "山田先生のメール、どう返す？", [ask("q1", "山田先生に、木曜の午後に署名をもらいに行きたいと返事を書いて"), answer("a1", "q1", JA)])
write("en", "Shorten my conclusion", [ask("q1", "Make the conclusion shorter, and keep the numbers"), answer("a1", "q1", "Here is a tighter version:\n\n> The experimental group scored higher (13.9 vs 12.4, *p* = 0.041). Most of the gain came in the first two weeks.\n\nTwo things to check before you submit:\n\n1. The table still says `n = 47`.\n2. Figure 3 uses standard *deviation*; the text says standard **error**.")])
long = []
for i in range(1, 13): long += [ask(f"q{i}", f"第 {i} 个问题：这一节的第 {i} 张图说明什么？"), answer(f"a{i}", f"q{i}", f"第 {i} 张图说的是前后两次测量的变化。\n\n- 对照组几乎没变\n- 实验组多了 {i / 10:.1f} 分\n\n要注意纵轴不是从 0 开始的，看起来差得比实际大。")]
write("long", "十二张图各说明什么", long)

EDGE = """**注意：**这一步不能省。先看**“第 2 节”**的说明，再看 https://example.ac.jp/guide，里面写了怎么配。大概要 3~5 天，费用 10~20 元。

1. 先装好环境：

   ```bash
   pip install -r requirements.txt
   ```

2. 跑一遍。

   这一段是第二步里的补充说明，要跟着第二步缩进。

3. 检查结果
   1. 看日志里有没有 `ERROR`
   2. 再看图对不对

块公式：

$$
\\int_0^1 x^2\\,dx = \\frac{1}{3}
$$

- 第一点
  继续写在同一点里
- ~~不要的~~ 第二点

| 这一列的表头写得特别长，窄窗口里要换行 | 值 |
|---|---|
| `a` | **粗** |"""
write("edge", "难缠的几种写法", [ask("q1", "把步骤写清楚"), answer("a1", "q1", EDGE)])

# 查过资料的几种样子：查了一次、连查三次、没查成、正在查；另一份是停在半路的
def search(id, query, state="done", tool="demo_search"): return dict(type="search", id=id, fallbackText=query, data=dict(tool=tool, query=query, state=state))
def text(id, body): return dict(type="text", id=id, text=body)
def looked(id, q, blocks, phase="done", **more): return answer(id, q, "", phase, **more) | dict(blocks=blocks)
write("search", "组会改到哪天了", [
    ask("q1", "组会改到哪天了？"), looked("a1", "q1", [text("b1", "先查一下日程。"), search("k1", "组会 12月 日期"), text("b2", "改到 **12 月 29 日（周二）10:00** 了，地点没变，还在 503。")]),
    ask("q2", "那天有没有别的事撞上"), looked("a2", "q2", [search("k2", "12月29日 上午 日程"), search("k3", "山田先生 29日 出差"), search("k4", "503 教室 预约 29日"), text("b3", "没有撞上的。山田老师 30 日才出差，503 那个时段也还是我们的。")]),
    ask("q3", "再看看交通"), looked("a3", "q3", [text("b4", "我看一下那天的电车。"), search("k5", "12月29日 电车 年末ダイヤ", "failed"), text("b5", "这条没查成，电车的时刻表那边没有回应。先按平日的时刻算，9:20 从站前出发来得及。")]),
    ask("q4", "确认一下年末时刻表是哪天开始", "running"), looked("a4", "q4", [text("b6", "好，再查一次。"), search("k6", "年末年始ダイヤ 開始日 この路線は長い名前なので折り返すはずです", "running")], "running")], state="running", activeRunId="r-a4")
write("search-stopped", "停在查资料的半路", [
    ask("q1", "这三篇哪篇先看", "stopped"), looked("a1", "q1", [text("b1", "先看看题目和年份。"), search("k1", "三篇论文 发表年份"), search("k2", "三篇论文 引用次数", "stopped")], "stopped")])

# 回答的排版：加粗挨着标点、步骤里夹代码、中文公式、宽表格、写到一半的
STEPS = """先说结论：**“第二种：”**更稳，**注意：**旧的做法~~先删后建~~不要用。3~5 天能做完，费用 $10 左右。

### 步骤

1. **装依赖：**
   ```bash
   python3 -m venv .venv
   source .venv/bin/activate
   ```
2. 跑一遍，看[说明](https://example.ac.jp/guide)：
   - 先看 `config.json`
   - 再看日志
     - 错误在 *最后一行*
3. 对一下数字

效应量 $d = \\frac{\\bar{x}_1 - \\bar{x}_2}{s_p}$，$准确率 = \\frac{TP}{TP + FP}$，样本量 $n$ 要大于 48。

$$
\\mathcal{L}(\\theta) = -\\frac{1}{N} \\sum_{i=1}^{N} \\left[ y_i \\log \\hat{y}_i + (1 - y_i) \\log (1 - \\hat{y}_i) \\right]
$$

详见 https://example.ac.jp/guide，里面写了怎么配。"""
TABLES = """| 模型 | 价格<br>（每百万字） | 上下文 | 适合做什么 | 备注 |
|:--|--:|:-:|---|---|
| Claude | $3 | 200K | 改稿、读长文 | **推荐**<br>第二行 |
| 其他 | $2.5 | 128K | 一问一答。很长的一格会自己折行，不会把表格撑出去 | `a|b` 和 $x^2$ |

很宽的：

| 组 | 第一周 | 第二周 | 第三周 | 第四周 | 第五周 | 第六周 | 第七周 | 第八周 | 第九周 | 第十周 | 平均 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 对照 | 12.41 | 12.52 | 12.63 | 12.74 | 12.85 | 12.96 | 13.07 | 13.18 | 13.29 | 13.40 | 12.91 |

> 引用里也有**粗体**和 $x$
>
> 第二段

![架构图](https://example.com/a.png)

- [x] 山田さんに確認した
- [ ] 図 3 を直す

---

最后一句。"""
HALF = """先看表：

| 模型 | 价格 |
|---|---:|
| Claude | $3 |
| 其他 | $2.5 |

再看**这一步很重要：不能省，公式是

$$
\\sum_{i=1}^{n} w_i"""
write("steps", "怎么把旧数据搬过来", [ask("q1", "怎么把旧数据搬过来？给我步骤"), answer("a1", "q1", STEPS)])
write("tables", "几个模型哪个合适", [ask("q1", "几个模型哪个合适？"), answer("a1", "q1", TABLES)])
write("half", "写到一半", [ask("q1", "几个模型哪个合适？", "running"), answer("a1", "q1", HALF, "running")], state="running", activeRunId="r-a1")

# 戴帽子的字母，和放不下、该折行的表格
HATS = """回归方程 $\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i$，均值 $\\bar{x}$，$\\tilde{n}_k$，$\\vec{v}_1$。

$$
\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i + \\varepsilon_i, \\quad \\bar{x}_1 = \\frac{1}{n}\\sum_{i=1}^{n} x_i
$$

$$
\\hat{y}_i^2 + \\dot{x}_t + \\hat{a}_j
$$

| 方法 | 优点 | 缺点 | 什么时候用 |
|---|---|---|---|
| 双因素方差分析 | 能看两个因素各自的作用，也能看它们有没有交互，结果好解释 | 每一格人数差得多的时候不稳，前提是方差差不多 | 两个分组变量、一个连续的结果 |
| 混合效应模型 | 缺几个数据也能算，能管住每个人自己的差别 | 写起来麻烦，审稿人可能会问为什么这样设 | 同一个人测了好几次 |

最后一句。"""
write("hats", "回归的公式怎么写", [ask("q1", "回归的公式怎么写？几种方法怎么选？"), answer("a1", "q1", HATS)])

MORE = """行内：$\\hat{y}_i$，$\\hat{\\beta}_1 = \\frac{S_{xy}}{S_{xx}}$，$\\bar{x}_1 - \\bar{x}_2$，$\\tilde{\\theta}^{(t)}$，$\\hat{\\sigma}^2$，$\\dot{x}_t$，$\\hat{p}(1-\\hat{p})$。

$$
\\hat{y}_i = \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i + \\varepsilon_i, \\quad \\bar{x}_1 = \\frac{1}{n}\\sum_{i=1}^{n} x_i
$$

$$
\\hat{\\sigma}^2 = \\frac{1}{n-2} \\sum_{i=1}^{n} (y_i - \\hat{y}_i)^2
$$

$$
\\begin{aligned}
\\hat{\\beta}_1 &= \\frac{\\sum (x_i - \\bar{x})(y_i - \\bar{y})}{\\sum (x_i - \\bar{x})^2} \\\\
\\hat{\\beta}_0 &= \\bar{y} - \\hat{\\beta}_1 \\bar{x}
\\end{aligned}
$$

$$
f(x) = \\begin{cases} \\hat{x}_1 & x > 0 \\\\ 0 & \\text{其他} \\end{cases}
$$

$$
\\tilde{\\theta}^{(t+1)} = \\tilde{\\theta}^{(t)} - \\eta \\nabla \\hat{L}(\\tilde{\\theta}^{(t)})
$$"""
write("more", "再多几条公式", [ask("q1", "多写几条"), answer("a1", "q1", MORE)])

WIDE = """裸写的对齐：

$$
\\hat{y}_i &= \\hat{\\beta}_0 + \\hat{\\beta}_1 x_i \\\\
\\bar{x}_1 &= \\frac{1}{n} \\sum_{i=1}^{n} x_i
$$

两行不对齐：

$$
\\hat{a}_j = 1 \\\\ \\hat{b}_j + \\bar{c}_k = 22
$$

特别长的：

$$
\\hat{L}(\\theta) = \\sum_{i=1}^{n} \\left( y_i - \\hat{\\beta}_0 - \\hat{\\beta}_1 x_{i1} - \\hat{\\beta}_2 x_{i2} - \\hat{\\beta}_3 x_{i3} - \\hat{\\beta}_4 x_{i4} \\right)^2 + \\lambda \\sum_{j=1}^{p} \\hat{\\beta}_j^2 + \\mu \\sum_{j=1}^{p} |\\hat{\\beta}_j| + \\hat{\\sigma}^2 \\bar{x}_1
$$

最后一句。"""
write("wide", "长公式和裸写的对齐", [ask("q1", "写长一点"), answer("a1", "q1", WIDE)])
