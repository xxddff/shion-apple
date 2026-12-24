#!/usr/bin/env python3
"""试用时顶替服务端的小程序：照 protocol/ 里公开的协议收文件、收提问，再慢慢地答。只在 CI 的 Mac 上用。
用法：standin.py <端口>。中途换样子：curl 'http://127.0.0.1:<端口>/ctl?speed=400000&unread=true'
  speed 一秒收多少字节，0 不限；queue 排几秒队；think 开口前几秒；words 答几段；gap 每段隔几秒；
  unread 文件上写 true、false，还是空着不写；refuse 收文件时回的错，如 413:file_too_large；fail 答到一半的错；hold=1 就一直排着
  hear 转写每一步隔几秒，空着就是没开通转写；segs 稿子有几段，0 是每四秒一段；upto 只读到全长的几成；lost=1 取稿时说取不到；models=none 一个模型也没配；web=1 先搜一次、开两个网页再答，第二个网页的快照取不回来"""
import base64, hashlib, json, queue, struct, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from socketserver import TCPServer
from urllib.parse import parse_qs, unquote, urlsplit

knobs = dict(speed="0", queue="0.4", think="0.6", words="12", gap="0.05", unread="", refuse="", fail="", hold="", asks="", cite="", hear="0.8", segs="0", upto="", lost="", models="", web="")
lock = threading.RLock()
files, sessions, socks, notes, heard = {}, {}, [], [], {}
MODELS = [dict(id="openai/gpt-5.6", name="GPT-5.6", provider="openai", account="个人", billing="api", supportsImages=True, efforts=["low", "medium", "high"], available=True),
          dict(id="deepseek/r2", name="DeepSeek R2", provider="deepseek", account="研究室", billing="api", supportsImages=False, efforts=["low", "high"], available=True)]
PIECES = ["先看第一份：", "里面写的截止是 **12 月 28 日**，", "和第二份的表格对得上。", "\n\n", "再看图，", "左边那一列少了一格，", "补上就行。", "\n\n", "- 先补签字\n", "- 再打成绩单\n", "- 最后一起交\n", "这样今天就能做完。"]


TALK = ["这次的报告分三部分，先写方法，再写结果，最后是讨论。", "样本量的依据要写清楚，上次有人在这里被退回来了。", "老师，截止是几号？", "下周三下午五点之前，交到学生支援课的窗口，不收邮件。", "表格用新版的，课程主页上有。", "図二と図三の順番を入れ替えてください。", "好，那我今天先把第三章改完。", "One more thing: please keep the raw data for at least five years."]


def length(data):
    """m4a 有多长，毫秒。照 mvhd 里写的算，读不出来就当 12 秒。"""
    at = bytes(data).find(b"mvhd")
    if at < 0: return 12000
    if data[at + 4] == 1: scale, long = struct.unpack("!IQ", bytes(data[at + 24:at + 36]))
    else: scale, long = struct.unpack("!II", bytes(data[at + 16:at + 24]))
    return max(1000, long * 1000 // scale) if scale else 12000


def script(id, source):
    """转好的那些段。两路都录了的，左右轮着说。"""
    one = heard[id]; count = int(knobs["segs"]) or max(2, one["ms"] // 4000); step = one["ms"] / count
    sides = [source] if source in ("microphone", "computer") else [None] if source == "mixed" or not one["sides"] else one["sides"]
    out = [dict(startMs=int(i * step), endMs=int(i * step + step * 0.8), text=TALK[i % len(TALK)]) | (dict(side=sides[i % len(sides)]) if sides[i % len(sides)] else {}) for i in range(count)]
    return dict(fileId=id, durationMs=one["ms"], transcript=one["status"], segments=[s for s in out if s["endMs"] <= one["status"].get("untilMs", 0)])


def page():
    """当时读到的那一版网页，存成一份文字。编号是内容的 sha256。"""
    text = "示例图书馆开放时间\nhttp://127.0.0.1:8790/page?calendar\n\n平日 9:00 至 21:00。\n本周六 10:00 至 16:00 开放。\n年末年始は 12 月 29 日から 1 月 3 日まで休館です。\n".encode()
    id = hashlib.sha256(text).hexdigest(); files.setdefault(id, bytearray(text)); return id


def now():
    t = time.time()
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(t)) + f".{int(t * 1000) % 1000:03d}Z"


def note(*what):
    line = time.strftime("%H:%M:%S ") + " ".join(str(w) for w in what)
    notes.append(line)
    print(line, flush=True)


class Sock:
    """一条长连接。每个订阅各记各的序号。"""
    def __init__(self, handler):
        self.out, self.subs, self.wire = handler.wfile, {}, threading.Lock()

    def raw(self, op, data):
        n = len(data)
        head = bytes([0x80 | op]) + (bytes([n]) if n < 126 else struct.pack("!BH", 126, n) if n < 65536 else struct.pack("!BQ", 127, n))
        with self.wire:
            try:
                self.out.write(head + data); self.out.flush()
            except OSError:
                pass

    def say(self, frame): self.raw(1, json.dumps(frame, ensure_ascii=False).encode())

    def push(self, scope, frame):
        for sub, state in list(self.subs.items()):
            if state["scope"] == scope:
                state["n"] += 1
                self.say(frame | dict(sub=sub, n=state["n"]))

    def subscribe(self, ask):
        sub, scope = ask["sub"], "index" if ask["scope"] == "index" else ask["sessionId"]
        with lock:
            if scope == "index":
                value = dict(type="index", protocolVersion=1, serverVersion="0.1.0", models=[] if knobs["models"] else MODELS, sessions=[s.summary for s in sessions.values()], pendingActionCount=0)
            elif scope in sessions:
                value = dict(type="session", summary=sessions[scope].summary, lines=sessions[scope].lines, hasOlder=False)
            else:
                return self.say(dict(type="gone", sub=sub, n=0, reason="unavailable"))
            self.subs[sub] = dict(scope=scope, n=0)
            self.say(dict(type="snapshot", sub=sub, n=0, value=value))


def publish(scope, frame):
    for sock in list(socks): sock.push(scope, frame)


class Session:
    """一段讨论：一句一句地答。"""
    def __init__(self, id, ask):
        title = (ask["text"].strip() or ask["files"][0]["name"])[:40]
        self.id, self.lines, self.jobs, self.stopped = id, [], queue.Queue(), set()
        self.summary = dict(type="summary", sessionId=id, activeBranchId=ask["branchId"], origin=ask.get("origin", "user"), title=title, modelId=ask["modelId"], state="idle", unread=False, needsAction=False, updatedAt=now())
        threading.Thread(target=self.work, daemon=True).start()

    def head(self, **change):
        with lock:
            self.summary = {k: v for k, v in (self.summary | change).items() if v is not None}
            publish("index", dict(type="put", item=self.summary)); publish(self.id, dict(type="put", item=self.summary))

    def put(self, line):
        key = "inputId" if line["type"] == "input" else "answerId"
        with lock:
            for i, old in enumerate(self.lines):
                if old.get(key) == line[key]: self.lines[i] = line; break
            else: self.lines.append(line)
            publish(self.id, dict(type="put", item=json.loads(json.dumps(line))))

    def take(self, ask):
        line = dict(type="input", inputId=ask["inputId"], text=ask["text"], phase="queued", at=now())
        if ask.get("files"):
            line["files"] = [f | dict(size=len(files.get(f["id"], b""))) | (dict(unread=knobs["unread"] == "true") if knobs["unread"] else {}) for f in ask["files"]]
        sounds = [f for f in line.get("files", []) if f["mediaType"].startswith("audio/")]
        for f in sounds:
            heard.setdefault(f["id"], dict(ms=length(files[f["id"]]), sides=f.get("recording", {}).get("sources", []), status=dict(state="queued") if knobs["hear"] else dict(state="failed", problem=dict(code="transcription_unavailable", params={}))))
            f["transcript"] = heard[f["id"]]["status"]
        if sounds and not ask["text"].strip():                               # 只有录音没有字：存着、转着，不回答
            for f in line["files"]: f["unread"] = True
            self.put(line := line | dict(phase="done")); return threading.Thread(target=self.hear, args=(line, sounds), daemon=True).start()
        self.put(line); self.jobs.put((line, ask["modelId"]))

    def hear(self, line, sounds):
        """一步步转，每一步都告诉那一行。"""
        for f in sounds:
            one = heard[f["id"]]; f["durationMs"] = one["ms"]
            if one["status"]["state"] in ("done", "failed"): f["transcript"] = one["status"]; self.put(line); continue
            for i in range(1, 5):
                time.sleep(float(knobs["hear"] or 0)); one["status"] = f["transcript"] = dict(state="running", untilMs=one["ms"] * i // 4); self.put(line)
            time.sleep(float(knobs["hear"] or 0)); one["status"] = f["transcript"] = dict(state="done", untilMs=one["ms"]); self.put(line)

    def work(self):
        while True:
            line, model = self.jobs.get(); id = line["inputId"]
            time.sleep(float(knobs["queue"]))
            while knobs["hold"] and id not in self.stopped: time.sleep(0.1)
            if id in self.stopped: self.put(line | dict(phase="stopped")); continue
            run, answer = "r-" + id, dict(type="answer", answerId="a-" + id, runId="r-" + id, inputIds=[id], modelId=model, phase="running", at=now(), blocks=[])
            self.head(state="running", activeRunId=run, updatedAt=now(), modelId=model); self.put(line := line | dict(phase="running"))
            sounds = [f for f in line.get("files", []) if f["mediaType"].startswith("audio/")]
            self.hear(line, sounds)
            for f in sounds:
                f["unread"] = f["transcript"]["state"] != "done"
                if knobs["upto"] and not f["unread"]: f["readUntilMs"] = int(f["durationMs"] * float(knobs["upto"]))
            if sounds: self.put(line)
            time.sleep(float(knobs["think"]))
            block = dict(type="text", id="b-" + id, text=""); answer["blocks"] = [block]
            if knobs["web"]:
                def step(n, tool, query, state, **more): return dict(type="search", id=f"s{n}-{id}", fallbackText=query, data=dict(tool=tool, query=query, state=state) | more)
                one, two = "http://127.0.0.1:8790/page?calendar", "http://127.0.0.1:8790/page?events"; done = []
                for last in (step(1, "web_search", "示例图书馆 周六 开放时间", "done"), step(2, "open_page", one, "done", url=one, opened=dict(fileId=page(), name="示例图书馆开放时间", at=now())),
                             step(3, "open_page", two, "done", url=two, opened=dict(fileId="0" * 63 + "2", name="活动通知（年末特别展与临时闭馆安排）", at=now())), step(4, "web_search", "示例图书馆 临时闭馆", "failed", problem=dict(code="search_rate_limited", params={}))):
                    answer["blocks"] = done + [last | dict(data={k: v for k, v in last["data"].items() if k in ("tool", "query", "url")} | dict(state="running"))]; self.put(answer); time.sleep(float(knobs["think"])); done.append(last)
                answer["blocks"] = done + [block]
            self.put(answer)
            count, end = int(knobs["words"]), "done"
            for i in range(count):
                if {id, run} & self.stopped: end = "stopped"; break
                if knobs["fail"] and i > count // 2: end = "failed"; break
                time.sleep(float(knobs["gap"])); piece = PIECES[i % len(PIECES)]
                with lock:
                    block["text"] += piece; publish(self.id, dict(type="append", answerId=answer["answerId"], blockId=block["id"], text=piece))
            if knobs["cite"]:                                                # 答完补上两处出处：一处是真有的原件，一处服务端也没有
                block["text"] = "人数[^c3f9a1b2c4d5e6f701]，截止[^c3f9a1b2c4d5e6f70a]。\n\n" + block["text"]
                block["cites"] = [dict(mark="c3f9a1b2c4d5e6f701", name="会议记录.txt", fileId=knobs["cite"], quote="数据已经核对过。", found=True),
                                  dict(mark="c3f9a1b2c4d5e6f70a", name="不见了.txt", fileId="0" * 63 + "1", quote="这份取不回来。", found=False)]
            if knobs["web"]:
                block["text"] = "这家图书馆周六 16:00 关门[^c3f9a1b2c4d5e6f702]。\n\n" + block["text"]
                block["cites"] = [dict(mark="c3f9a1b2c4d5e6f702", name="示例图书馆开放时间", fileId=page(), url="http://127.0.0.1:8790/page?calendar", quote="本周六 10:00 至 16:00 开放。", found=True)]
            more = dict(problem=dict(code=knobs["fail"], params={})) if end == "failed" else {}
            self.put(answer | dict(phase=end) | more); self.put(line | dict(phase=end) | more)
            self.head(state="idle", activeRunId=None, unread=True, updatedAt=now())


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *_): pass

    def answer(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)

    def do_GET(self):
        url = urlsplit(self.path); path = unquote(url.path)
        if path == "/ctl":
            knobs.update({k: v[0] for k, v in parse_qs(url.query, keep_blank_values=True).items()}); note("换成", {k: v for k, v in knobs.items() if v}); return self.answer(200, knobs)
        if path == "/page": note("打开了原网址", url.query); return self.answer(200, "<!doctype html><meta charset=utf-8><title>示例图书馆</title><h1>现在的网页</h1>".encode(), "text/html; charset=utf-8")
        if path == "/log": return self.answer(200, "\n".join(notes).encode(), "text/plain; charset=utf-8")
        if path.startswith("/api/v1/files/") and path.endswith("/transcript"):
            id, source = path.split("/")[4], parse_qs(url.query).get("source", [""])[0]; note("取稿子", id[:8], source or "两路", heard.get(id, {}).get("status"))
            return self.answer(200, script(id, source)) if id in heard and not knobs["lost"] else self.answer(404, dict(code="transcript_missing", params={}))
        if path.startswith("/api/v1/files/"):
            id = path.rsplit("/", 1)[1]; note("取文件", id[:8], len(files.get(id, b"")))
            return self.answer(200, bytes(files[id]), "application/octet-stream") if id in files else self.answer(404, dict(code="file_missing", params=dict(fileId=id)))
        if path != "/api/v1/ws": return self.answer(404, dict(code="not_found", params={}))
        accept = base64.b64encode(hashlib.sha1((self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response(101); self.send_header("Upgrade", "websocket"); self.send_header("Connection", "Upgrade"); self.send_header("Sec-WebSocket-Accept", accept); self.end_headers()
        sock = Sock(self); socks.append(sock); note("连上了"); self.close_connection = True
        try:
            while True:
                head = self.rfile.read(2)
                if len(head) < 2: break
                op, n = head[0] & 15, head[1] & 127
                if n == 126: n = struct.unpack("!H", self.rfile.read(2))[0]
                elif n == 127: n = struct.unpack("!Q", self.rfile.read(8))[0]
                mask = self.rfile.read(4) if head[1] & 128 else b"\0\0\0\0"
                data = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))
                if op == 8: break
                if op == 9: sock.raw(10, data)
                if op == 1:
                    frame = json.loads(data)
                    if frame["type"] == "subscribe": sock.subscribe(frame)
                    else: sock.subs.pop(frame["sub"], None)
        except OSError: pass
        socks.remove(sock); note("断了")

    def do_POST(self):
        url = urlsplit(self.path); path = unquote(url.path); body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if path == "/api/v1/pair": note("来配对", body.decode()[:120]); return self.answer(200, dict(deviceId="d1", deviceToken="stand-in"))
        if path.startswith("/api/v1/files/"):
            id, ask = path.rsplit("/", 1)[1], parse_qs(url.query); at, size = int(ask["from"][0]), int(ask["size"][0])
            if knobs["refuse"] and body:
                status, code = knobs["refuse"].split(":"); note("不收文件", id[:8], status, code); return self.answer(int(status), dict(code=code, params={}))
            if body and float(knobs["speed"]): time.sleep(len(body) / float(knobs["speed"]))
            have = files.setdefault(id, bytearray())
            if at == len(have): have += body
            done = len(have) == size and hashlib.sha256(have).hexdigest() == id
            note("收文件", id[:8], f"从 {at} 来了 {len(body)}，现在 {len(have)}/{size}", "齐了" if done else "")
            return self.answer(200, dict(received=len(have), complete=done))
        parts = path.split("/")                                              # /api/v1/sessions/<编号>/<做什么>
        ask, id, verb = json.loads(body), parts[4], parts[5]
        if verb == "inputs":
            note("收到提问", ask["inputId"][:8], repr(ask["text"][:40]), [f["name"] for f in ask.get("files", [])], ask.get("origin", ""), ask.get("whenBusy", ""))
            if knobs["asks"]:
                status, code = knobs["asks"].split(":"); return self.answer(int(status), dict(code=code, params={}))
            for f in ask.get("files", []):
                if f["id"] not in files: return self.answer(409, dict(code="file_missing", params=dict(fileId=f["id"])))
            with lock:
                fresh = id not in sessions
                if fresh: sessions[id] = Session(id, ask)
            sessions[id].take(ask)
            if fresh: sessions[id].head()
            return self.answer(202, dict(sessionId=id, branchId=ask["branchId"], inputId=ask["inputId"], phase="queued", deduplicated=False))
        if verb == "stop":
            target = ask["target"]; note("停", target); s = sessions.get(id)
            known = s and any(target["id"] in (l.get("inputId"), l.get("runId")) for l in s.lines)
            if s: s.stopped.add(target["id"])
            return self.answer(200, dict(requestId=ask["requestId"], target=target, stopApplied=True, outcome="stopping" if known and target["type"] == "run" else "withdrawn" if known else "cancelledBeforeStart"))
        if verb == "read" and id in sessions:
            sessions[id].head(unread=False); return self.answer(200, sessions[id].summary)
        self.answer(404, dict(code="unavailable", params={}))


class Quiet(ThreadingHTTPServer):
    """自带的开张时会去问本机叫什么名字，系统就弹“想查找本地网络上的设备”，挡住正在走的那个窗口。"""
    def server_bind(self): TCPServer.server_bind(self); self.server_name, self.server_port = "localhost", self.server_address[1]


if __name__ == "__main__":
    server = Quiet(("127.0.0.1", int(sys.argv[1])), Handler); server.daemon_threads = True
    note("开在", sys.argv[1]); server.serve_forever()
