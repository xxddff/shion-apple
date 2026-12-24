# 数一数：哪种断法、哪种语言、停完有没有接着说，各认了多少句，崩了多少句。
import collections, sys
total, bad, lines = collections.Counter(), collections.Counter(), []
for path in sys.argv[1:]:
    now = None
    for line in open(path, encoding="utf-8", errors="replace"):
        cells = line.rstrip("\n").split("\t")
        if cells[0] == "开始":
            now = cells; key = [("断法", cells[2]), ("谁听", cells[3]), ("停完", "没说" if cells[5] == "-" else "接着说"), ("说的", cells[4].split("-")[-1][:2])]
            for k in key: total[k] += 1
        elif cells[0] in ("没了", "卡住了", "出错") and now:
            lines.append(" ".join(cells[:1] + (cells[1:2] if cells[0] == "没了" else cells[2:3]) + now[1:]))
            for k in key: bad[k] += 1
            now = None
print("一共", sum(n for (k, _), n in total.items() if k == "断法"), "句")
for key in sorted(total): print(f"  {key[0]} {key[1]:5}  {total[key]:5} 句  出事 {bad[key]}")
print(*lines[:40], sep="\n")
