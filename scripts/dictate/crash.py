# 小 App 崩过的话，把崩在哪里打出来。
import glob, json, os
for path in sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/Hear*.ips"))):
    head, body = open(path, encoding="utf-8").read().split("\n", 1); d = json.loads(body)
    print("==", os.path.basename(path), d.get("captureTime"), d.get("exception"), d.get("termination"), d.get("asi"))
    images = d["usedImages"]
    for t in d["threads"]:
        if not t.get("triggered"): continue
        print("  线程", t.get("queue") or t.get("name") or "")
        for f in t["frames"][:22]: print("   ", images[f["imageIndex"]].get("name"), f.get("symbol", hex(f["imageOffset"])), f.get("sourceFile", ""), f.get("sourceLine", ""))
