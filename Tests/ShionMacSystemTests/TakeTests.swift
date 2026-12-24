import AppKit
import ShionKit
import Testing
@testable import ShionMacSystem

/// 用自己的剪贴板试，不碰用户正在用的那个。
@Suite struct ClipboardTests {
    let board = NSPasteboard.withUniqueName()

    /// 从“访达”复制一个文件，剪贴板里还有文件名和图标。
    @Test func aCopiedFileIsNeitherItsNameNorItsIcon() throws {
        let file = URL(filePath: "/tmp/田中.pdf")
        put([.fileURL: file.dataRepresentation, .string: Data("田中.pdf".utf8), .tiff: try picture().tiff])
        #expect(Clipboard.kind(board) == .files)
        #expect(try Clipboard.read(board) == Taken(content: .files([file])))
    }

    /// 从表格复制几格，剪贴板里还有一张图。
    @Test func copiedCellsAreTextNotAPicture() throws {
        put([.string: Data("山田\t3".utf8), .png: try picture().png])
        #expect(try Clipboard.read(board) == Taken(content: .text("山田\t3")))
    }

    @Test func aPictureComesBackAsPNGAtItsOwnSize() throws {
        let (png, tiff) = try picture()
        put([.png: png, .tiff: tiff])
        #expect(try Clipboard.read(board).content == .image(png))
        put([.tiff: tiff])
        #expect(Clipboard.kind(board) == .image)
        guard case .image(let data) = try Clipboard.read(board).content else { Issue.record("不是图"); return }
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(NSBitmapImageRep(data: data)?.pixelsWide == 40)
    }

    @Test func nothingToBringIsAProblem() {
        put([.color: Data("不是能带的东西".utf8)])
        #expect(Clipboard.kind(board) == nil)
        #expect(throws: TakeError(.clipboardEmpty)) { try Clipboard.read(board) }
        put([.string: Data()])
        #expect(throws: TakeError(.clipboardEmpty)) { try Clipboard.read(board) }
    }

    private func put(_ values: KeyValuePairs<NSPasteboard.PasteboardType, Data>) {
        board.clearContents()
        for (type, data) in values { board.setData(data, forType: type) }
    }
    /// 40 像素宽、按 20 点画的一张图，和 2 倍屏上截下来的一样。
    private func picture() throws -> (png: Data, tiff: Data) {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = NSSize(width: 20, height: 10)
        return (try #require(bitmap.representation(using: .png, properties: [:])), try #require(bitmap.tiffRepresentation))
    }
}

/// 换成一个假的浏览器：问什么、答什么都写在一张表里，没写的就是不肯答。
@Suite struct BrowserTests {
    private func read(_ dialect: Browser.Dialect, _ answers: [(Browser.Question, String)]) throws -> Taken {
        try Browser.read(app: "浏览器", dialect) { question throws(TakeError) in
            guard let answer = answers.first(where: { $0.0 == question }) else { throw TakeError(.browserSilent) }
            return answer.1
        }
    }
    private let page: [(Browser.Question, String)] = [(.address, "https://example.org/a?b=1"), (.title, "山田の来信")]
    private let selection = Browser.Question.run("String(getSelection()).trim()"), body = Browser.Question.run("document.body.innerText")

    /// 界面靠这个告诉用户带了多少。
    @Test func tellsSelectionWholePageAndBareAddressApart() throws {
        func got(_ content: Taken.Content) -> Taken { Taken(content: content, app: "浏览器", title: "山田の来信", address: URL(string: "https://example.org/a?b=1")) }
        #expect(try read(.safari, page + [(.text, "全文")]) == got(.page("全文")))
        #expect(try read(.safari, page + [(.text, "全文"), (selection, "一段")]) == got(.selection("一段")))
        #expect(try read(.safari, page + [(.text, "全文"), (selection, "")]) == got(.page("全文")))
        #expect(try read(.safari, page + [(.text, "")]) == got(.address))
        #expect(try read(.chromium, page) == got(.address))
        #expect(try read(.chromium, page + [(selection, ""), (body, "全文")]) == got(.page("全文")))
        #expect(try read(.chromium, page + [(selection, "一段"), (body, "全文")]) == got(.selection("一段")))
    }

    @Test(arguments: ["favorites://", "chrome://newtab/", "about:blank", ""])
    func aBlankTabIsNoPage(address: String) {
        #expect(throws: TakeError(.pageMissing, ["app": "浏览器"])) { try read(.safari, [(.address, address), (.title, "起始页"), (.text, "")]) }
    }

    /// 读到一半用户切了标签：不能拿甲的网址配乙的正文。切完停下来的，重读一遍就好；一直在换的说出来。
    @Test func switchingTabsHalfway() throws {
        func read(switchingAt turns: [Int]) throws -> Taken {
            var asked = 0, tab = 0
            return try Browser.read(app: "浏览器", .safari) { question throws(TakeError) in
                asked += 1; if turns.contains(asked) { tab += 1 }
                switch question {
                case .address: return "https://example.org/\(tab)"
                case .title: return "第 \(tab) 页"
                case .text: return "第 \(tab) 页的正文"
                case .run: return ""
                }
            }
        }
        for turn in 2...5 { #expect(try read(switchingAt: [turn]) == Taken(content: .page("第 1 页的正文"), app: "浏览器", title: "第 1 页", address: URL(string: "https://example.org/1"))) }
        #expect(throws: TakeError(.pageChanged, ["app": "浏览器"])) { try read(switchingAt: [3, 8]) }
    }

    /// 用户名、口令和本机的路径不写进提问。
    @Test func addressesSafeToShare() throws {
        #expect(try read(.chromium, [(.address, "https://yamada:secret@example.org:8443/a?b=1#c"), (.title, "")]).address?.absoluteString == "https://example.org:8443/a?b=1#c")
        let local = try read(.safari, [(.address, "file:///Users/yamada/%E8%AE%B2%E4%B9%89.html"), (.title, "讲义"), (.text, "全文")])
        #expect(local.address == nil && local.data == Data("讲义\n\n全文".utf8))
    }

    /// 不肯答网址的原因要原样交出去，不能当成空白页。
    @Test func aRefusalIsPassedOn() {
        #expect(throws: TakeError(.browserSilent)) { try read(.safari, [(.title, "山田の来信")]) }
    }
}

@MainActor @Suite struct SelectionServiceTests {
    @Test func handsOverTheSelection() throws {
        var got: [Taken] = []
        let service = SelectionService { got.append($0) }, board = NSPasteboard.withUniqueName()
        for text in ["选中的一段：山田さん", ""] {
            board.clearContents(); board.setString(text, forType: .string)
            var error: NSString = ""
            service.askShion(board, userData: "", error: &error)
        }
        #expect(got.map(\.content) == [.selection("选中的一段：山田さん")])
    }
}

@Suite struct TakenTests {
    /// 从网页来的，开头写明是哪一页；剪贴板里的字原样给。
    @Test func whatGoesIntoTheQuestion() {
        let page = Taken(content: .page("全文"), app: "Safari", title: "山田の来信", address: URL(string: "https://example.org/a"))
        #expect(page.data == Data("山田の来信\nhttps://example.org/a\n\n全文".utf8) && page.mediaType == "text/plain")
        #expect(Taken(content: .address, title: "山田の来信", address: page.address).data == Data("山田の来信\nhttps://example.org/a".utf8))
        #expect(Taken(content: .text("一段")).data == Data("一段".utf8))
        #expect(Taken(content: .image(Data([1]))).data == Data([1]) && Taken(content: .image(Data([1]))).mediaType == "image/png")
        #expect(Taken(content: .files([])).data == nil)
    }

    /// 系统弹窗里要说明的话，三种语言都得有，缺了一打开就被系统关掉。
    @Test func permissionWordsInThreeLanguages() throws {
        let app = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Apps/ShionMac").standardizedFileURL
        let info = try #require(NSDictionary(contentsOf: app.appending(path: "Info.plist")))
        for language in ["en", "zh-Hans", "ja"] {
            let words = try #require(NSDictionary(contentsOf: app.appending(path: "\(language).lproj/InfoPlist.strings")) as? [String: String])
            for key in info.allKeys.compactMap({ $0 as? String }) where key.hasSuffix("UsageDescription") { #expect(words[key]?.isEmpty == false, "\(language) 还没有 \(key)") }
        }
        #expect(info["NSAppleEventsUsageDescription"] != nil)
    }
}
