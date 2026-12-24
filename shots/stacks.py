"""从 sample 的结果里挑出主线程，看时间花在哪几样上。用法：stacks.py <文件>"""
import re, sys
text = open(sys.argv[1], errors="replace").read()
graph = text.split("Call graph:")[1].split("Total number in stack")[0] if "Call graph:" in text else ""
threads = re.split(r"\n(?=    \d+ Thread_)", graph)
main = next((t for t in threads if "com.apple.main-thread" in t), "")
total = int(re.search(r"(\d+) Thread_", main)[1]) if main else 0
def worst(*names):
    """同一条栈里只算最外面那一层：缩进更深的不重复算。"""
    count, until = 0, None
    for line in main.split("\n"):
        m = re.match(r"^([ +!:|]*)(\d+) (.*)", line)
        if not m: continue
        depth = len(m[1])
        if until is not None and depth > until: continue
        until = None
        if any(n in m[3] for n in names): count += int(m[2]); until = depth
    return count
idle = worst("mach_msg2_trap", "__CFRunLoopServiceMachPort")
rows = [("空着", idle), ("NSImage 读文件", worst("initWithContentsOfURL", "NSImage(contentsOf")), ("解图", worst("PNGReadPlugin", "AppleJPEGReadPlugin", "IIOReadPlugin", "CGImageSourceCreateImageAtIndex", "copyImageBlockSet", "CopyImageBlock", "decodeImageImp")),
        ("缩图、画图", worst("CGContextDrawImage", "vImageScale", "resample", "CA::Render", "create_image_by_copying", "CA_copyRenderValue")), ("读文件", worst("__open", "read", "mmap") if False else 0), ("看屏幕上有哪些窗口", worst("CGWindowListCopyWindowInfo")), ("看剪贴板", worst("NSPasteboard", "CFPasteboard"))]
print("  主线程 %d 次取样：" % total + "，".join(f"{n} {c}（{c * 100 // max(total, 1)}%）" for n, c in rows if c))
