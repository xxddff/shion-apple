# 试验用的程序崩过的话，把崩在哪里打出来，原样的报告也留一份。用法：python3 crash.py <放哪里>
import collections, glob, json, os, shutil, sys
os.makedirs(sys.argv[1], exist_ok=True)
where = collections.Counter()
for path in sorted(p for name in ("Hear", "probe") for p in glob.glob(os.path.expanduser(f"~/Library/Logs/DiagnosticReports/{name}*.ips"))):
    shutil.copy(path, sys.argv[1])
    head, body = open(path, encoding="utf-8").read().split("\n", 1); d = json.loads(body)
    images = d["usedImages"]; thread = next(t for t in d["threads"] if t.get("triggered"))
    frames = [f"{images[f['imageIndex']].get('name')} {f.get('symbol', hex(f['imageOffset']))} + {f.get('symbolLocation', '')} {f.get('sourceFile', '')} {f.get('sourceLine', '')}" for f in thread["frames"][:12]]
    where[frames[0]] += 1
    print("==", os.path.basename(path), d.get("bundleInfo", {}).get("CFBundleIdentifier", ""), d.get("captureTime"), d.get("exception", {}).get("type"), d.get("asi") or "", "" if where[frames[0]] == 1 else "和前面的崩在同一处")
    if where[frames[0]] == 1:
        print("  线程", thread.get("queue") or thread.get("name") or "", *frames, sep="\n    ")
        state = thread.get("threadState", {}); print("  寄存器", " ".join(f"x{i}={r.get('value', 0):x}{'(' + r['symbol'] + ')' if 'symbol' in r else ''}" for i, r in enumerate(state.get("x", []))))
        print("  指令", d.get("instructionByteStream"))
print("一共崩了", sum(where.values()), "次", *(f"{n} 次 {f}" for f, n in where.items()), sep="\n  ")
