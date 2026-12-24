"""用 LibreOffice 自己的“存储”把三种文件各改一次、存一次，和按 ⌘S 走的是同一段。用法：python office.py <文件夹>"""
import os, sys, time, uno
from com.sun.star.beans import PropertyValue

folder = sys.argv[1]
start = uno.getComponentContext().ServiceManager.createInstance("com.sun.star.bridge.UnoUrlResolver")
for _ in range(90):
    try: there = start.resolve("uno:socket,host=127.0.0.1,port=2002;urp;StarOffice.ComponentContext"); break
    except Exception: time.sleep(1)
desk = there.ServiceManager.createInstanceWithContext("com.sun.star.frame.Desktop", there)
seen = lambda: {n: (os.stat(f"{folder}/{n}").st_ino, os.stat(f"{folder}/{n}").st_birthtime) for n in sorted(os.listdir(folder))}
for kind, ext, form in [("swriter", "docx", "MS Word 2007 XML"), ("scalc", "xlsx", "Calc MS Excel 2007 XML"), ("simpress", "pptx", "Impress MS PowerPoint 2007 XML")]:
    url = uno.systemPathToFileUrl(f"{folder}/稿子.{ext}")
    new = desk.loadComponentFromURL(f"private:factory/{kind}", "_blank", 0, ())
    new.storeToURL(url, (PropertyValue("FilterName", 0, form, 0),)); new.close(True); time.sleep(6); before = seen()
    doc = desk.loadComponentFromURL(url, "_blank", 0, ())
    if kind == "swriter": doc.Text.insertString(doc.Text.End, "more words", False)
    elif kind == "scalc": doc.Sheets.getByIndex(0).getCellByPosition(0, 0).String = "more words"
    else: doc.DrawPages.insertNewByIndex(1)
    print(ext, "开着的时候目录里：", sorted(os.listdir(folder))); doc.store(); after = seen(); name = f"稿子.{ext}"
    print(ext, "存过以后：编号", "同" if before[name][0] == after[name][0] else "变", "创建时间", "同" if before[name][1] == after[name][1] else "变"); time.sleep(6); doc.close(True)
