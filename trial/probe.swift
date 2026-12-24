// 试验用的小 App：一个二进制，按参数做一件事，把看到的写进文件。用法：<App> <题目> --out <前缀> [其他]
import AppKit
import CoreImage
import CoreMedia
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
func option(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } }
let topic = arguments.dropFirst().first { !$0.hasPrefix("-") } ?? "service"
let out = option("--out") ?? NSTemporaryDirectory() + (Bundle.main.bundleIdentifier ?? "probe")
let start = Date()
func note(_ text: String) {
    let line = String(format: "%6.2f ", Date().timeIntervalSince(start)) + text + "\n"
    if let file = FileHandle(forWritingAtPath: out + ".txt") { file.seekToEndOfFile(); file.write(Data(line.utf8)); file.closeFile() }
    else { try? line.write(toFile: out + ".txt", atomically: false, encoding: .utf8) }
}
func png(_ image: CGImage) -> Data? { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) }

// MARK: 选窗口

final class Picking: NSObject, SCContentSharingPickerObserver {
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { note("取消了，主线程 \(Thread.isMainThread)"); finish() }
    func contentSharingPickerStartDidFailWithError(_ error: any Error) { note("开不出来 \(error as NSError)"); finish() }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        note("选好了，主线程 \(Thread.isMainThread)，样式 \(filter.style.rawValue)，范围 \(filter.contentRect)，倍数 \(filter.pointPixelScale)")
        note("窗口 " + filter.includedWindows.map { "\($0.windowID) \($0.title ?? "没标题") \($0.owningApplication?.applicationName ?? "?") \($0.owningApplication?.bundleIdentifier ?? "?") \($0.frame)" }.joined(separator: " / "))
        Task {
            let began = Date()
            do {
                let image = try await shoot(filter)
                guard let data = png(image) else { note("没有图"); return }
                try data.write(to: URL(filePath: out + ".png"))
                note("拍到了，\(image.width)x\(image.height)，PNG \(data.count) 字节，" + String(format: "%.2f 秒", Date().timeIntervalSince(began)) + "，有屏幕录制权限 \(CGPreflightScreenCaptureAccess())")
            } catch { note("拍不了 \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)，有屏幕录制权限 \(CGPreflightScreenCaptureAccess())") }
            finish()
        }
    }
    func finish() { SCContentSharingPicker.shared.isActive = false; note("收尾"); if option("--stay") == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) } } }
}
let picking = Picking()

/// 三种拍法：screenshot（macOS 26 的新写法）、image（macOS 14 的写法）、stream（开一条流，只要第一帧）
func shoot(_ filter: SCContentFilter) async throws -> CGImage {
    let how = option("--shoot") ?? "stream", scale = CGFloat(filter.pointPixelScale)
    note("用 \(how) 拍")
    if how == "screenshot" {
        let settings = SCScreenshotConfiguration(); settings.showsCursor = false; settings.ignoreShadows = true
        return try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: settings).sdrImage!
    }
    let settings = SCStreamConfiguration()
    settings.width = Int(filter.contentRect.width * scale); settings.height = Int(filter.contentRect.height * scale)
    settings.showsCursor = false; settings.ignoreShadowsSingleWindow = true; settings.shouldBeOpaque = true
    if how == "image" { return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings) }
    let frame = OneFrame(), stream = SCStream(filter: filter, configuration: settings, delegate: frame)
    try stream.addStreamOutput(frame, type: .screen, sampleHandlerQueue: nil)
    return try await withCheckedThrowingContinuation { done in
        frame.done = { result in stream.stopCapture { note("停了 \($0.map { "\($0)" } ?? "")") }; done.resume(with: result) }
        stream.startCapture { error in note("开始了 \(error.map { "\($0 as NSError)" } ?? "")"); if let error { frame.finish(.failure(error)) } }
    }
}
final class OneFrame: NSObject, SCStreamOutput, SCStreamDelegate {
    var done: ((Result<CGImage, any Error>) -> Void)?
    func finish(_ result: Result<CGImage, any Error>) { let done = done; self.done = nil; done?(result) }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        if done != nil { note("来了一帧，状态 \(info?[.status] ?? "没有")，范围 \(info?[.contentRect] ?? "没有")，缩放 \(info?[.contentScale] ?? "没有")，倍数 \(info?[.scaleFactor] ?? "没有")") }
        guard info?[.status] as? Int == SCFrameStatus.complete.rawValue, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let picture = CIImage(cvPixelBuffer: pixels)
        if let image = CIContext().createCGImage(picture, from: picture.extent) { finish(.success(image)) }
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { note("流自己停了 \(error as NSError)"); finish(.failure(error)) }
}

func pick(panel: NSWindow) {
    note("一开始有屏幕录制权限 \(CGPreflightScreenCaptureAccess())，面板窗口号 \(panel.windowNumber)")
    let picker = SCContentSharingPicker.shared
    var settings = SCContentSharingPickerConfiguration()
    settings.allowedPickerModes = .singleWindow
    settings.allowsChangingSelectedContent = false
    switch option("--exclude") {
    case "bundle": settings.excludedBundleIDs = [Bundle.main.bundleIdentifier!]
    case "window": settings.excludedWindowIDs = [panel.windowNumber]
    default: break
    }
    picker.defaultConfiguration = settings
    picker.add(picking)
    picker.isActive = true
    if option("--open") == "plain" { picker.present() } else { picker.present(using: .window) }
    note("叫出了选取器")
}

// MARK: 框一块

/// 系统自带的“截屏”App：它自己是一个 App，拍下来放进剪贴板，看问不问我们。
func screenshotApp() {
    let settings = NSWorkspace.OpenConfiguration()
    settings.arguments = (option("--flags") ?? "-i -c").split(separator: " ").map(String.init); settings.createsNewApplicationInstance = true
    let before = NSPasteboard.general.changeCount
    NSWorkspace.shared.openApplication(at: URL(filePath: "/System/Applications/Utilities/Screenshot.app"), configuration: settings) { app, error in note("打开了“截屏” \(app?.processIdentifier ?? 0) \(error.map { "\($0)" } ?? "")") }
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { timer in
        if NSPasteboard.general.changeCount != before { note("剪贴板变了：\(NSPasteboard.general.types?.map(\.rawValue) ?? [])，PNG \(NSPasteboard.general.data(forType: .png)?.count ?? -1)"); timer.invalidate(); NSApp.terminate(nil) }
        else if Date().timeIntervalSince(start) > 30 { note("一直没变"); timer.invalidate(); NSApp.terminate(nil) }
    }
}
func region() {
    note("一开始有屏幕录制权限 \(CGPreflightScreenCaptureAccess())")
    if option("--tool") == "app" { screenshotApp(); return }
    let tool = Process()
    tool.executableURL = URL(filePath: "/usr/sbin/screencapture")
    tool.arguments = (option("--flags") ?? "-i -x").split(separator: " ").map(String.init) + [out + ".png"]
    let errors = Pipe(); tool.standardError = errors
    tool.terminationHandler = { tool in
        let said = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        note("screencapture 结束，状态 \(tool.terminationStatus)，原因 \(tool.terminationReason.rawValue)，有文件 \(FileManager.default.fileExists(atPath: out + ".png"))，说了 \(said.debugDescription)，有权限 \(CGPreflightScreenCaptureAccess())")
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
    do { try tool.run(); note("启动了 screencapture \(tool.processIdentifier)") } catch { note("启动不了 \(error)") }
}

// MARK: 问浏览器

func code(_ text: String) -> OSType { text.utf8.reduce(0) { $0 << 8 + OSType($1) } }
func part(_ want: String, _ form: String, _ data: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
    let record = NSAppleEventDescriptor.record()
    record.setDescriptor(.init(typeCode: code(want)), forKeyword: code("want"))
    record.setDescriptor(container, forKeyword: code("from"))
    record.setDescriptor(.init(enumCode: code(form)), forKeyword: code("form"))
    record.setDescriptor(data, forKeyword: code("seld"))
    return record.coerce(toDescriptorType: code("obj "))!
}
func ask(_ target: NSAppleEventDescriptor, _ suite: String, _ id: String, _ direct: NSAppleEventDescriptor, _ more: [String: NSAppleEventDescriptor] = [:], wait: TimeInterval = 60) -> String {
    let event = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(id), targetDescriptor: target, returnID: -1, transactionID: 0)
    event.setParam(direct, forKeyword: code("----"))
    for (key, value) in more { event.setParam(value, forKeyword: code(key)) }
    let began = Date()
    func took() -> String { String(format: "（%.2f 秒）", Date().timeIntervalSince(began)) }
    do {
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: wait)
        if let number = reply.paramDescriptor(forKeyword: code("errn")) { return "回信里的错 \(number.int32Value) \(reply.paramDescriptor(forKeyword: code("errs"))?.stringValue ?? "")" + took() }
        let result = reply.paramDescriptor(forKeyword: code("----"))
        return "\(result?.stringValue.map { "「\($0.prefix(160))」共 \($0.count) 字" } ?? "没有字：\(String(describing: result))")" + took()
    } catch { let e = error as NSError; return "发不出 \(e.domain) \(e.code) \(e.localizedDescription)" + took() }
}
func browser() {
    let bundle = option("--app") ?? "com.apple.Safari"
    let front = NSWorkspace.shared.frontmostApplication
    note("最前面的是 \(front?.bundleIdentifier ?? "没有")，自己在前面 \(NSApp.isActive)")
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    note("从前到后的普通窗口：" + list.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { ($0[kCGWindowOwnerPID as String] as? pid_t).flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier } }.joined(separator: " → "))
    DispatchQueue.global().async {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
        note("\(bundle) 开着 \(app != nil)")
        let target = app.map { NSAppleEventDescriptor(processIdentifier: $0.processIdentifier) } ?? NSAppleEventDescriptor(bundleIdentifier: bundle)
        func permission(_ label: String) {
            var address = NSAppleEventDescriptor(bundleIdentifier: bundle).aeDesc!.pointee
            note("\(label) 不弹窗地问有没有权限：\(AEDeterminePermissionToAutomateTarget(&address, typeWildCard, typeWildCard, false))")
        }
        permission("之前")
        let safari = bundle.hasPrefix("com.apple.Safari")
        let window = part("cwin", "indx", .init(int32: 1), of: .null())
        let tab = part("prop", "prop", .init(typeCode: code(safari ? "cTab" : "acTa")), of: window)
        func property(_ name: String) -> NSAppleEventDescriptor { part("prop", "prop", .init(typeCode: code(name)), of: tab) }
        note("网址 " + ask(target, "core", "getd", property(safari ? "pURL" : "URL ")))
        permission("之后")
        note("标题 " + ask(target, "core", "getd", property("pnam")))
        if safari { note("正文 " + ask(target, "core", "getd", property("ctxt"))) }
        else { note("Safari 的正文写法 " + ask(target, "core", "getd", property("ctxt"))) }
        let script = NSAppleEventDescriptor(string: option("--js") ?? "String(getSelection())")
        note("脚本 " + (safari ? ask(target, "sfri", "dojs", script, ["dcnm": tab]) : ask(target, "CrSu", "ExJa", tab, ["JvSc": script])))
        note("窗口标题 " + ask(target, "core", "getd", part("prop", "prop", .init(typeCode: code("pnam")), of: window)))
        if safari {
            let document = part("docu", "indx", .init(int32: 1), of: .null())
            for name in ["pURL", "pnam", "ctxt"] { note("按文稿问 \(name) " + ask(target, "core", "getd", part("prop", "prop", .init(typeCode: code(name)), of: document))) }
            note("在文稿里跑脚本 " + ask(target, "sfri", "dojs", script, ["dcnm": document]))
        }
        if option("--copy") != nil {
            note("让它复制选中的 " + ask(target, "CrSu", "Cop ", tab)); Thread.sleep(forTimeInterval: 0.5)
            note("剪贴板里是 \(NSPasteboard.general.string(forType: .string)?.prefix(120) ?? "没有字")")
        }
        note("完")
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}

// MARK: 剪贴板

func clipboard(_ why: String, read: Bool = true) {
    let board = NSPasteboard.general
    func timed<T>(_ label: String, _ work: () -> T) { let began = Date(); let value = work(); note("[\(why)] \(label) = \(value) " + String(format: "（%.2f 秒）", Date().timeIntervalSince(began))) }
    timed("次数") { board.changeCount }
    timed("种类") { board.types?.map(\.rawValue).joined(separator: ", ") ?? "没有" }
    timed("能读成图") { board.canReadObject(forClasses: [NSImage.self]) }
    timed("能读成文件") { board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) }
    timed("几样") { board.pasteboardItems?.count ?? -1 }
    guard read else { timed("规定") { board.accessBehavior.rawValue }; return }
    timed("文字") { board.string(forType: .string).map { "「\($0.prefix(60))」" } ?? "没有" }
    timed("PNG") { board.data(forType: .png)?.count ?? -1 }
    timed("TIFF") { board.data(forType: .tiff)?.count ?? -1 }
    let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    note("[\(why)] 文件 \(files.map(\.path))")
    if let first = files.first { timed("读第一个文件") { do { return "\(try Data(contentsOf: first).count) 字节" } catch { return "读不了 \((error as NSError).code)" } } }
    timed("规定") { board.accessBehavior.rawValue }          // 27.0.1 打开预览开关以后，这一句自己就会卡住，所以放最后
}
func detect() async {
    let board = NSPasteboard.general
    do {
        note("探测种类 \(String(describing: try await board.detectedMetadata(for: [\.contentType]).contentType))")
        let patterns = try await board.detectedPatterns(for: [\.probableWebURL, \.links, \.number])
        note("探测样子 网址 \(patterns.contains(\.probableWebURL)) 链接 \(patterns.contains(\.links)) 数字 \(patterns.contains(\.number))")
    } catch { note("探测出错 \(error)") }
}
final class Paster: NSView {
    override var acceptsFirstResponder: Bool { true }
    @objc func paste(_ sender: Any?) { clipboard("按了粘贴") }
    @objc func pressed(_ sender: Any?) { clipboard("点了普通按钮") }
}

// MARK: 服务

final class Provider: NSObject {
    @objc func askShion(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        note("服务来了：「\(board.string(forType: .string) ?? "没有字")」，种类 \(board.types?.map(\.rawValue) ?? [])，板子 \(board.name.rawValue)，附带 \(userData)，最前面的是 \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "没有")，自己在前面 \(NSApp.isActive)，开完了 \(launched)")
    }
}
let provider = Provider()
var launched = false

// MARK: 开场

final class Delegate: NSObject, NSApplicationDelegate {
    var panel: NSPanel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        launched = true
        note("开了，\(Bundle.main.bundleIdentifier ?? "没有包名")，\(ProcessInfo.processInfo.operatingSystemVersionString)，题目 \(topic)")
        let screen = NSScreen.main!.visibleFrame
        // 和真的速问一样：浮在上面的一条
        // 试剪贴板时贴着屏幕顶上放，系统的弹窗在中间，不会盖住要点的按钮
        let panel = NSPanel(contentRect: NSRect(x: screen.midX - 314, y: topic == "clipboard" ? screen.maxY - 70 : screen.minY + screen.height * 0.74 - 66, width: 628, height: 66),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "速问"; panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
        panel.level = .floating; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .systemOrange
        self.panel = panel
        let edit = NSMenu(title: "Edit"); edit.addItem(withTitle: "Paste", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
        let menu = NSMenu(); menu.addItem(withTitle: "App", action: nil, keyEquivalent: ""); menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = menu
        if topic == "service" { NSApp.servicesProvider = provider; note("登记好了"); return }
        let paster = Paster(frame: panel.contentView!.bounds)
        if topic == "clipboard" {
            let button = NSButton(title: "普通按钮", target: paster, action: #selector(Paster.pressed)); button.frame = NSRect(x: 20, y: 16, width: 120, height: 32); paster.addSubview(button)
            let system = NSHostingView(rootView: PasteButton(supportedContentTypes: [.plainText, .image, .fileURL]) { items in
                note("系统的粘贴按钮给了 \(items.map(\.registeredTypeIdentifiers))")
                clipboard("点了系统的粘贴按钮")
            })
            system.frame = NSRect(x: 200, y: 16, width: 140, height: 32); paster.addSubview(system)
        }
        panel.contentView = paster
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(paster)
        note("面板在 \(panel.frame)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            switch topic {
            case "picker": pick(panel: panel)
            case "region": region()
            case "file":
                DispatchQueue.global().async {
                    note("去读 \(option("--path")!)")
                    do { note("读到 \(try Data(contentsOf: URL(filePath: option("--path")!)).count) 字节") } catch { note("读不了 \(error as NSError)") }
                }
            case "access":
                note("请求权限 \(CGRequestScreenCaptureAccess())")
                Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in note("现在有没有 \(CGPreflightScreenCaptureAccess())") }
            case "browser": browser()
            case "clipboard":
                switch option("--how") {
                case "peek": clipboard("只看不读", read: false); Task { await detect(); note("完") }
                case "read": clipboard("自己读"); note("完")
                default: note("等人按")
                }
            default: break
            }
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { note("到前面来了") }
    func applicationWillTerminate(_ notification: Notification) { note("退出") }
}
let delegate = Delegate()
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
