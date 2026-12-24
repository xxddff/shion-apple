# 取 book-* 的原文（都在公有领域）：鲁迅《阿长与〈山海经〉》、夏目漱石《硝子戸の中》一到三、Buckley 的讲稿第二讲前半。用法：python3 texts.py <放哪里>
import html, re, sys, urllib.parse, urllib.request
from pathlib import Path
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
def get(url): return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=60).read()
page = get("https://zh.wikisource.org/w/index.php?" + urllib.parse.urlencode({"title": "阿長與《山海經》", "action": "raw"})).decode()
page = re.sub(r"\{\{[^{}]*\}\}|<ref[^>]*>.*?</ref>|<[^>]+>|\[\[[^\]|]*\|", "", re.sub(r"\{\{[^{}]*\}\}", "", page), flags=re.S)
(out / "book-zh.txt").write_text(re.sub(r"\[\[|\]\]|'{2,}", "", page), encoding="utf-8")
page = get("https://www.gutenberg.org/cache/epub/37589/pg37589.txt").decode("utf-8", "replace")
(out / "book-en.txt").write_text(page, encoding="utf-8")
page = get("https://www.aozora.gr.jp/cards/000148/files/760_14940.html").decode("shift_jis", "replace")
page = page[page.index('<div class="main_text">'):]
page = re.sub(r"<rp>.*?</rp>|<rt>.*?</rt>", "", page); page = re.sub(r"<br\s*/?>", "\n", page); page = html.unescape(re.sub(r"<[^>]+>", "", page))
parts = re.split(r"\n\s*([一二三四]|[一二三四五六七八九十]+)\s*\n", page)
(out / "book-ja.txt").write_text("\n".join(parts[2:8:2]) if len(parts) > 8 else page[:9000], encoding="utf-8")
print({p.name: len(p.read_text(encoding="utf-8")) for p in out.glob("book-*.txt")})
