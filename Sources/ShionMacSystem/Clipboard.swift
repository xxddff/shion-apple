import AppKit

/// 剪贴板。用户点了才读内容，平时只看里面是哪一种。
enum Clipboard {
    static func kind(_ board: NSPasteboard) -> ThisMac.Clip? {
        // 从“访达”复制的文件也带着文件名和图标，所以先看是不是文件；表格复制出来的也带着一张图，所以图排在最后
        if board.types?.contains(.fileURL) == true { return .files }
        if board.types?.contains(.string) == true { return .text }
        return board.canReadObject(forClasses: [NSImage.self]) ? .image : nil
    }

    static func read(_ board: NSPasteboard = .general) throws(TakeError) -> Taken {
        let content: Taken.Content? = switch kind(board) {
        // 从“访达”复制的，记的是文件的编号，换成路径才有名字；已经扔掉的换不出来
        case .files: (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL]).map { $0.compactMap(\.filePathURL) }.flatMap { $0.isEmpty ? nil : .files($0) }
        case .text: board.string(forType: .string).flatMap { $0.isEmpty ? nil : .text($0) }
        case .image: (board.data(forType: .png) ?? NSImage(pasteboard: board)?.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])).map { .image($0) }
        case nil: nil
        }
        guard let content else { throw TakeError(.clipboardEmpty) }
        return Taken(content: content)
    }
}

extension ThisMac {
    public enum Clip: Sendable { case files, text, image }
    /// 剪贴板里是什么，给按钮用。只看种类、不读内容，系统不会为这个问用户。
    public static var clipboard: Clip? { Clipboard.kind(.general) }
}
