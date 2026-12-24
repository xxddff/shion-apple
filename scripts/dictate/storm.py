# 数一数：哪种断法、停完有没有接着说，各认了多少句，崩了、卡住了多少句。
import collections, sys
total, bad, lines = collections.Counter(), collections.Counter(), []
for path in sys.argv[1:]:
    now = None
    for line in open(path, encoding="utf-8", errors="replace"):
        cells = line.rstrip("\n").split("\t")
        if cells[0] == "开始":
            now = cells; keys = [("一共", ""), ("断法", cells[2]), ("断法", cells[2] + ("，没再说" if cells[5] == "-" else "，接着说")), ("说的", cells[4].split("-")[-1][:2].rstrip("123456789"))]
            for k in keys: total[k] += 1
        elif cells[0] in ("没了", "卡住了", "出错") and now:
            what = "崩了 " + cells[1] if cells[0] == "没了" else cells[0]
            lines.append(" ".join([what] + now[1:]))
            for k in keys: bad[k + (what,)] += 1
            now = None
for key in sorted(total): print(f"  {key[0]} {key[1]}  {total[key]} 句", *(f"{k[2]} {n}" for k, n in sorted(bad.items()) if k[:2] == key), sep="  ")
print(*lines[:40], sep="\n")
