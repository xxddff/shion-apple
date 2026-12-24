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
        #expect(try Clipboard.read(board) == Attached(content: .files([file])))
    }

    /// 从表格复制几格，剪贴板里还有一张图。
    @Test func copiedCellsAreTextNotAPicture() throws {
        put([.string: Data("山田\t3".utf8), .png: try picture().png])
        #expect(try Clipboard.read(board) == Attached(content: .text("山田\t3")))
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
        #expect(throws: AttachError(.clipboardEmpty)) { try Clipboard.read(board) }
        put([.string: Data()])
        #expect(throws: AttachError(.clipboardEmpty)) { try Clipboard.read(board) }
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
    private func read(_ dialect: Browser.Dialect, _ answers: [(Browser.Question, String)]) throws -> Attached {
        try Browser.read(app: "浏览器", dialect) { question throws(AttachError) in
            guard let answer = answers.first(where: { $0.0 == question }) else { throw AttachError(.browserSilent) }
            return answer.1
        }
    }
    private let page: [(Browser.Question, String)] = [(.address, "https://example.org/a?b=1"), (.title, "山田の来信")]
    private let selection = Browser.Question.run("String(getSelection()).trim()"), body = Browser.Question.run("document.body.innerText")

    /// 界面靠这个告诉用户带了多少。
    @Test func tellsSelectionWholePageAndBareAddressApart() throws {
        func got(_ content: Attached.Content) -> Attached { Attached(content: content, app: "浏览器", title: "山田の来信", address: URL(string: "https://example.org/a?b=1")) }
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
        #expect(throws: AttachError(.pageMissing, ["app": "浏览器"])) { try read(.safari, [(.address, address), (.title, "起始页"), (.text, "")]) }
    }

    /// 不肯答网址的原因要原样交出去，不能当成空白页。
    @Test func aRefusalIsPassedOn() {
        #expect(throws: AttachError(.browserSilent)) { try read(.safari, [(.title, "山田の来信")]) }
    }
}

@MainActor @Suite struct AreaTests {
    let board = NSPasteboard.withUniqueName()

    /// 剪贴板里原来就有的图不能拿，等着的时候复制了别的也不算。
    @Test func waitsForANewPicture() async throws {
        put(.png, "旧的图")
        let waiting = Task { try await Screen.area(from: board) }
        try await Task.sleep(for: .milliseconds(500))
        put(.string, "顺手复制的字")
        try await Task.sleep(for: .milliseconds(500))
        put(.png, "刚框的图")
        #expect(try await waiting.value == Attached(content: .image(Data("刚框的图".utf8))))
    }

    @Test(.timeLimit(.minutes(1))) func givingUpGivesNothing() async throws {
        let waiting = Task { try await Screen.area(from: board) }
        try await Task.sleep(for: .milliseconds(300))
        waiting.cancel()
        #expect(try await waiting.value == nil)
    }

    private func put(_ type: NSPasteboard.PasteboardType, _ text: String) { board.clearContents(); board.setData(Data(text.utf8), forType: type) }
}

/// “服务”靠几处的名字对上才走得通，写错一处不报错，只是菜单里没有或者点了没反应。
@MainActor @Suite struct SelectionServiceTests {
    private static let app = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Apps/ShionMac").standardizedFileURL

    @Test func namesInTheAppMatchTheCode() throws {
        let info = try #require(NSDictionary(contentsOf: Self.app.appending(path: "Info.plist")))
        let service = try #require((info["NSServices"] as? [[String: Any]])?.first)
        let message = try #require(service["NSMessage"] as? String)
        #expect(SelectionService.instancesRespond(to: NSSelectorFromString(message + ":userData:error:")))
        #expect(service["NSPortName"] as? String == "$(PRODUCT_NAME)")
        #expect(service["NSRequiredContext"] != nil, "没有这一项，系统登记了也不显示")
        let name = try #require((service["NSMenuItem"] as? [String: String])?["default"])
        for language in ["en", "zh-Hans", "ja"] {
            let menu = try #require(NSDictionary(contentsOf: Self.app.appending(path: "\(language).lproj/ServicesMenu.strings")) as? [String: String])
            #expect(menu[name]?.isEmpty == false, "\(language) 还没有名字")
            let words = try #require(NSDictionary(contentsOf: Self.app.appending(path: "\(language).lproj/InfoPlist.strings")) as? [String: String])
            for key in info.allKeys.compactMap({ $0 as? String }) where key.hasSuffix("UsageDescription") { #expect(words[key]?.isEmpty == false, "\(language) 还没有 \(key)") }
        }
    }

    @Test func handsOverTheSelection() throws {
        var got: [Attached] = []
        let service = SelectionService { got.append($0) }, board = NSPasteboard.withUniqueName()
        for text in ["选中的一段：山田さん", ""] {
            board.clearContents(); board.setString(text, forType: .string)
            var error: NSString = ""
            service.askShion(board, userData: "", error: &error)
        }
        #expect(got.map(\.content) == [.selection("选中的一段：山田さん")])
    }
}
