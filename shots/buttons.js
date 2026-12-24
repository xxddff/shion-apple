// 列出第一个窗口（或它的弹出页）里每个按钮对外报的名字。用法：osascript -l JavaScript buttons.js <进程名>
function run(argv) {
  const w = Application("System Events").processes.byName(argv[0]).windows[0], out = [];
  for (const e of w.entireContents()) {
    try {
      if (e.role() != "AXButton") continue;
      const all = {};
      for (const a of e.attributes()) { try { const v = a.value(), n = a.name(); if (typeof v == "string" && v !== "" && !/Role$/.test(n)) all[n] = v; } catch (x) {} }
      out.push(JSON.stringify(all));
    } catch (x) {}
  }
  return out.length + " 个按钮\n" + out.join("\n");
}
