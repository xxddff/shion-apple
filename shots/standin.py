#!/usr/bin/env python3
"""试用时顶替服务端的小程序：照 protocol/ 里公开的协议收文件、收提问，再慢慢地答。只在 CI 的 Mac 上用。
用法：standin.py <端口>。中途换样子：curl 'http://127.0.0.1:<端口>/ctl?speed=400000&unread=true'
  speed 一秒收多少字节，0 不限；queue 排几秒队；think 开口前几秒；words 答几段；gap 每段隔几秒；
  unread 文件上写 true、false，还是空着不写；refuse 收文件时回的错，如 413:file_too_large；fail 答到一半的错；hold=1 就一直排着"""
import base64, hashlib, json, queue, struct, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

knobs = dict(speed="0", queue="0.4", think="0.6", words="12", gap="0.05", unread="", refuse="", fail="", hold="", asks="", cite="")
lock = threading.RLock()
files, sessions, socks, notes = {}, {}, [], []
MODELS = [dict(id="openai/gpt-5.6", name="GPT-5.6", provider="openai", account="个人", billing="api", supportsImages=True, efforts=["low", "medium", "high"], available=True),
          dict(id="deepseek/r2", name="DeepSeek R2", provider="deepseek", account="研究室", billing="api", supportsImages=False, efforts=["low", "high"], available=True)]
PIECES = ["先看第一份：", "里面写的截止是 **12 月 28 日**，", "和第二份的表格对得上。", "\n\n", "再看图，", "左边那一列少了一格，", "补上就行。", "\n\n", "- 先补签字\n", "- 再打成绩单\n", "- 最后一起交\n", "这样今天就能做完。"]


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
                value = dict(type="index", protocolVersion=1, serverVersion="0.1.0", models=MODELS, sessions=[s.summary for s in sessions.values()], pendingActionCount=0)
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
        self.put(line); self.jobs.put((line, ask["modelId"]))

    def work(self):
        while True:
            line, model = self.jobs.get(); id = line["inputId"]
            time.sleep(float(knobs["queue"]))
            while knobs["hold"] and id not in self.stopped: time.sleep(0.1)
            if id in self.stopped: self.put(line | dict(phase="stopped")); continue
            run, answer = "r-" + id, dict(type="answer", answerId="a-" + id, runId="r-" + id, inputIds=[id], modelId=model, phase="running", at=now(), blocks=[])
            self.head(state="running", activeRunId=run, updatedAt=now(), modelId=model); self.put(line := line | dict(phase="running"))
            time.sleep(float(knobs["think"]))
            block = dict(type="text", id="b-" + id, text=""); answer["blocks"] = [block]; self.put(answer)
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
        if path == "/log": return self.answer(200, "\n".join(notes).encode(), "text/plain; charset=utf-8")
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
        if path == "/api/v1/pair": return self.answer(200, dict(deviceId="d1", deviceToken="stand-in"))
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


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler); server.daemon_threads = True
    note("开在", sys.argv[1]); server.serve_forever()
