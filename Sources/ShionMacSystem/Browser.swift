import AppKit

/// 正在看的网页。用 Apple 事件问开着的浏览器，第一次问时系统会请用户允许。
enum Browser {
    /// 两派浏览器，各用一份脚本字典。
    enum Dialect { case safari, chromium }
    /// 按包名认。空着的是认得、但不让别的 App 问的。
    static let known: [String: Dialect?] = [
        "com.apple.Safari": .safari, "com.apple.SafariTechnologyPreview": .safari,
        "com.google.Chrome": .chromium, "com.microsoft.edgemac": .chromium, "com.brave.Browser": .chromium, "company.thebrowser.Browser": .chromium,
        "company.thebrowser.dia": .chromium, "com.vivaldi.Vivaldi": .chromium, "com.operasoftware.Opera": .chromium, "ai.perplexity.comet": .chromium,
        "org.mozilla.firefox": nil,
    ]

    /// 屏幕上最前面的那个浏览器。
    @MainActor static var front: NSRunningApplication? { ThisMac.appsBehind.first { known.keys.contains($0.bundleIdentifier ?? "") } }

    static func page() async throws(TakeError) -> Taken {
        guard let app = await front else { throw TakeError(.browserMissing) }
        let name = app.localizedName ?? ""
        guard let dialect = known[app.bundleIdentifier ?? ""] ?? nil else { throw TakeError(.browserUnsupported, ["app": name]) }
        let events = AppleEvents(pid: app.processIdentifier, app: name, dialect: dialect)
        // 要等用户点“允许”，也要等浏览器回话，不能占着主线程
        return try await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: Result { () throws(TakeError) in try events.permit(); return try read(app: name, dialect, ask: events.ask) })
            }
        }.get()
    }

    // PDF、SVG 这些页面里，选区和 body 都可能没有
    static let selection = "String(getSelection() ?? '').trim()", body = "document.body?.innerText ?? ''"

    /// 能问标签页的几样。
    enum Question: Equatable { case address, title, text, run(String) }

    static func read(app: String, _ dialect: Dialect, ask: (Question) throws(TakeError) -> String) throws(TakeError) -> Taken {
        // 是一样样问的，中间用户可能切了标签：问完再看一眼网址和标题，不是那一页就从头问，不能拿甲的网址配乙的正文
        for _ in 0..<2 {
            let now = try ask(.address)
            guard let address = URL(string: now), ["http", "https", "file"].contains(address.scheme?.lowercased()) else { throw TakeError(.pageMissing, ["app": app]) }
            var page = Taken(content: .address, app: app, title: try ask(.title), address: shareable(address))
            // 用户在浏览器里打开过“允许 Apple 事件中的 JavaScript”才跑得了，默认是关的
            if let selected = try? ask(.run(selection)), !selected.isEmpty { page.content = .selection(selected) }
            else if let text = try? ask(dialect == .safari ? .text : .run(body)), !text.isEmpty { page.content = .page(text) }
            if try ask(.address) == now, try ask(.title) == page.title { return page }
        }
        throw TakeError(.pageChanged, ["app": app])
    }

    /// 写进提问的网址：不带用户名和口令。打开的是本机的文件就不写，路径里有用户的名字。
    static func shareable(_ address: URL) -> URL? {
        guard address.scheme?.lowercased() != "file", var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return nil }
        parts.user = nil; parts.password = nil
        return parts.url
    }
}

/// 发给一个浏览器的 Apple 事件，问的都是最前面那个窗口里正在看的标签页。
private struct AppleEvents {
    let pid: pid_t, app: String, dialect: Browser.Dialect
    private var browser: NSAppleEventDescriptor { NSAppleEventDescriptor(processIdentifier: pid) }

    /// 第一次会弹窗，一直等到用户答了。
    func permit() throws(TakeError) {
        // aeDesc 指着 target 里面，编译器不知道，得拿住 target 不放
        let target = browser, status = withExtendedLifetime(target) { AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true) }
        if status != noErr { throw refused(Int(status)) }
    }

    func ask(_ question: Browser.Question) throws(TakeError) -> String {
        let safari = dialect == .safari
        let window = part("cwin", "indx", .init(int32: 1), of: .null())
        let tab = property(safari ? "cTab" : "acTa", of: window)
        switch question {
        case .address: return try send("core", "getd", ["----": property(safari ? "pURL" : "URL ", of: tab)])
        case .title: return try send("core", "getd", ["----": property("pnam", of: tab)])
        case .text: return try send("core", "getd", ["----": property("ctxt", of: tab)])
        case .run(let script):
            let script = NSAppleEventDescriptor(string: script)
            return try safari ? send("sfri", "dojs", ["----": script, "dcnm": tab]) : send("CrSu", "ExJa", ["----": tab, "JvSc": script])
        }
    }

    private func send(_ suite: String, _ id: String, _ values: [String: NSAppleEventDescriptor]) throws(TakeError) -> String {
        let event = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(id), targetDescriptor: browser, returnID: -1, transactionID: 0)
        for (key, value) in values { event.setParam(value, forKeyword: code(key)) }
        let reply: NSAppleEventDescriptor
        do { reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 10) } catch { throw refused((error as NSError).code) }
        // 问得到、答不上来的，错写在回信里
        if let status = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, status != 0 { throw refused(Int(status)) }
        return reply.paramDescriptor(forKeyword: code("----"))?.stringValue ?? ""
    }

    private func refused(_ status: Int) -> TakeError {
        let reason: TakeError.Reason = switch status {
        case errAEEventNotPermitted: .browserDenied
        case errAEIllegalIndex, errAENoSuchObject: .pageMissing       // 一个窗口都没有
        default: .browserSilent
        }
        return TakeError(reason, ["app": app, "error": "\(status)"])
    }

    private func property(_ name: String, of whole: NSAppleEventDescriptor) -> NSAppleEventDescriptor { part("prop", "prop", .init(typeCode: code(name)), of: whole) }
    private func part(_ kind: String, _ form: String, _ which: NSAppleEventDescriptor, of whole: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        for (key, value) in ["want": .init(typeCode: code(kind)), "form": .init(enumCode: code(form)), "seld": which, "from": whole] { record.setDescriptor(value, forKeyword: code(key)) }
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }
    private func code(_ letters: String) -> FourCharCode { letters.utf8.reduce(0) { $0 << 8 + FourCharCode($1) } }
}

extension ThisMac {
    /// 正在看的是哪个浏览器，给按钮用。没有就是空的。
    public static var browser: String? { Browser.front?.localizedName }
}
