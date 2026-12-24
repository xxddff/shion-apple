// 假云盘的扩展：东西都写在 /private/tmp/cloud/server.json，下载一次就在 fetched.log 里记一行。
// iCloud 云盘、OneDrive、Dropbox 在 Mac 上走的都是这一套（File Provider）。
import FileProvider
import os
import UniformTypeIdentifiers

struct Remote: Codable { var id: String, parent: String?, name: String, text: String?, written: Double, created: Double?, version: Int }
func note(_ line: String) {
    Logger(subsystem: "org.example.cloud", category: "ext").notice("\(line, privacy: .public)")
    let file = URL(filePath: "/private/tmp/cloud/fetched.log"), data = Data("\(Date.now.formatted(.iso8601)) \(line)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: file) { handle.seekToEndOfFile(); handle.write(data); try? handle.close() } else { try? data.write(to: file) }
}
func server() -> [Remote] { (try? JSONDecoder().decode([Remote].self, from: Data(contentsOf: URL(filePath: "/private/tmp/cloud/server.json")))) ?? [] }
func find(_ id: NSFileProviderItemIdentifier) -> Item? {
    if id == .rootContainer { return Item(Remote(id: "root", parent: nil, name: "根", text: nil, written: 0, created: nil, version: 1)) }
    return server().first { $0.id == id.rawValue }.map(Item.init)
}

final class Item: NSObject, NSFileProviderItem {
    let remote: Remote
    init(_ remote: Remote) { self.remote = remote }
    var itemIdentifier: NSFileProviderItemIdentifier { remote.id == "root" ? .rootContainer : .init(remote.id) }
    var parentItemIdentifier: NSFileProviderItemIdentifier { remote.parent.map { .init($0) } ?? .rootContainer }
    var filename: String { remote.name }
    var contentType: UTType { remote.text == nil ? .folder : .plainText }
    var capabilities: NSFileProviderItemCapabilities { [.allowsReading, .allowsWriting, .allowsRenaming, .allowsReparenting, .allowsDeleting, .allowsEvicting, .allowsAddingSubItems, .allowsContentEnumerating] }
    var itemVersion: NSFileProviderItemVersion { .init(contentVersion: Data("\(remote.version)".utf8), metadataVersion: Data("\(remote.version)".utf8)) }
    var documentSize: NSNumber? { remote.text.map { NSNumber(value: $0.utf8.count) } }
    var contentModificationDate: Date? { Date(timeIntervalSince1970: remote.written) }
    var creationDate: Date? { remote.created.map { Date(timeIntervalSince1970: $0) } }
}

final class Listing: NSObject, NSFileProviderEnumerator {
    let container: NSFileProviderItemIdentifier
    init(_ container: NSFileProviderItemIdentifier) { self.container = container }
    func invalidate() {}
    private var items: [Item] { server().filter { container == .workingSet || ($0.parent ?? NSFileProviderItemIdentifier.rootContainer.rawValue) == container.rawValue }.map(Item.init) }
    private var anchor: NSFileProviderSyncAnchor { .init(Data("\(server().map(\.version).reduce(0, +))".utf8)) }
    func enumerateItems(for observer: any NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) { note("列 \(container.rawValue)：\(items.map(\.filename))"); observer.didEnumerate(items); observer.finishEnumerating(upTo: nil) }
    func enumerateChanges(for observer: any NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) { observer.didUpdate(items); observer.finishEnumeratingChanges(upTo: self.anchor, moreComing: false) }
    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) { completionHandler(anchor) }
}

@objc(CloudExtension) final class CloudExtension: NSObject, NSFileProviderReplicatedExtension {
    let domain: NSFileProviderDomain
    required init(domain: NSFileProviderDomain) { self.domain = domain; super.init(); note("扩展起来了") }
    func invalidate() {}
    func item(for id: NSFileProviderItemIdentifier, request: NSFileProviderRequest, completionHandler: @escaping (NSFileProviderItem?, (any Error)?) -> Void) -> Progress {
        let item = find(id); completionHandler(item, item == nil ? NSFileProviderError(.noSuchItem) : nil); return Progress()
    }
    func fetchContents(for id: NSFileProviderItemIdentifier, version: NSFileProviderItemVersion?, request: NSFileProviderRequest, completionHandler: @escaping (URL?, NSFileProviderItem?, (any Error)?) -> Void) -> Progress {
        guard let item = find(id), let folder = try? NSFileProviderManager(for: domain)?.temporaryDirectoryURL() else { completionHandler(nil, nil, NSFileProviderError(.noSuchItem)); return Progress() }
        note("下载 \(item.filename) 第 \(item.remote.version) 版")
        let file = folder.appending(path: UUID().uuidString)
        do { try Data((item.remote.text ?? "").utf8).write(to: file); completionHandler(file, item, nil) } catch { completionHandler(nil, nil, error) }
        return Progress()
    }
    func createItem(basedOn template: any NSFileProviderItem, fields: NSFileProviderItemFields, contents url: URL?, options: NSFileProviderCreateItemOptions, request: NSFileProviderRequest, completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void) -> Progress { completionHandler(template, [], false, nil); return Progress() }
    func modifyItem(_ item: any NSFileProviderItem, baseVersion: NSFileProviderItemVersion, changedFields: NSFileProviderItemFields, contents: URL?, options: NSFileProviderModifyItemOptions, request: NSFileProviderRequest, completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void) -> Progress { completionHandler(item, [], false, nil); return Progress() }
    func deleteItem(identifier: NSFileProviderItemIdentifier, baseVersion: NSFileProviderItemVersion, options: NSFileProviderDeleteItemOptions, request: NSFileProviderRequest, completionHandler: @escaping ((any Error)?) -> Void) -> Progress { completionHandler(nil); return Progress() }
    func enumerator(for container: NSFileProviderItemIdentifier, request: NSFileProviderRequest) throws -> any NSFileProviderEnumerator { Listing(container) }
}
