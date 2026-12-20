import Foundation
import ShionProtocol
#if canImport(UserNotifications)
import UserNotifications
#endif

public enum ShionNotificationActionID: Sendable {
    public static let approve = "SHION_ACTION_APPROVE"
    public static let reject = "SHION_ACTION_REJECT"
    public static let snooze1Hour = "SHION_ACTION_SNOOZE_1H"
    public static let expandToThread = "SHION_ACTION_EXPAND_THREAD"
    public static let appleDefaultTap = "com.apple.UNNotificationDefaultActionIdentifier"
    public static let appleDismiss = "com.apple.UNNotificationDismissActionIdentifier"
}

public struct ShionNotificationActionSpec: Identifiable, Sendable, Equatable {
    public var id: String { identifier }
    public let identifier: String, title: String, opensForeground: Bool, isDestructive: Bool, requiresAuthentication: Bool
    public init(identifier: String, title: String, opensForeground: Bool = false, isDestructive: Bool = false, requiresAuthentication: Bool = false) {
        self.identifier = identifier; self.title = title; self.opensForeground = opensForeground
        self.isDestructive = isDestructive; self.requiresAuthentication = requiresAuthentication
    }
}

public struct ShionNotificationCategorySpec: Identifiable, Sendable, Equatable {
    public var id: String { categoryIdentifier }
    public let categoryIdentifier: String, actions: [ShionNotificationActionSpec]
    public init(categoryIdentifier: String, actions: [ShionNotificationActionSpec]) {
        self.categoryIdentifier = categoryIdentifier; self.actions = actions
    }
}

public enum ShionExtensionError: Error, Sendable, Equatable, LocalizedError {
    case missingEndpointConfig, invalidNotificationPayload(String), unsupportedShareContent(String)
    public var errorDescription: String? {
        switch self {
        case .missingEndpointConfig: ShionL10n.string("error.ext.missing_config")
        case .invalidNotificationPayload(let d): ShionL10n.format("error.ext.invalid_payload", d)
        case .unsupportedShareContent(let d): ShionL10n.format("error.ext.unsupported_share", d)
        }
    }
}

public enum ShionNotificationSupport: Sendable {
    public static func defaultCategorySpecs(language: ShionLanguage? = nil) -> [ShionNotificationCategorySpec] {
        func tr(_ k: String) -> String { ShionL10n.string(k, language: language) }
        return [
            ShionNotificationCategorySpec(categoryIdentifier: ApnsNotificationPayloadApsCategory.shionMicroAsk.rawValue, actions: [
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.snooze1Hour, title: tr("notification.action.snooze_1h")),
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.expandToThread, title: tr("notification.action.discuss_in_shion"), opensForeground: true)
            ]),
            ShionNotificationCategorySpec(categoryIdentifier: ApnsNotificationPayloadApsCategory.shionProposal.rawValue, actions: [
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.approve, title: tr("notification.action.approve")),
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.reject, title: tr("notification.action.reject"), isDestructive: true),
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.expandToThread, title: tr("notification.action.expand_to_thread"), opensForeground: true)
            ]),
            ShionNotificationCategorySpec(categoryIdentifier: ApnsNotificationPayloadApsCategory.shionDiscussion.rawValue, actions: [
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.expandToThread, title: tr("notification.action.expand_discussion"), opensForeground: true),
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.snooze1Hour, title: tr("notification.action.snooze_1h"))
            ]),
            ShionNotificationCategorySpec(categoryIdentifier: ApnsNotificationPayloadApsCategory.shionExtension.rawValue, actions: [
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.approve, title: tr("notification.action.enable_extension"), requiresAuthentication: true),
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.reject, title: tr("notification.action.reject"), isDestructive: true),
                ShionNotificationActionSpec(identifier: ShionNotificationActionID.expandToThread, title: tr("notification.action.inspect_diff"), opensForeground: true)
            ])
        ]
    }

    public static func dynamicCategorySpec(for payload: ApnsNotificationPayload, language: ShionLanguage? = nil) -> ShionNotificationCategorySpec {
        let auth = payload.aps.category == .shionExtension
        var actions = payload.shion.quickActions.prefix(3).map { ShionNotificationActionSpec(identifier: $0.actionIdentifier, title: $0.title, requiresAuthentication: auth) }
        actions.append(ShionNotificationActionSpec(identifier: ShionNotificationActionID.expandToThread, title: ShionL10n.string("notification.action.discuss", language: language), opensForeground: true))
        let cid = payload.shion.quickActions.isEmpty ? payload.aps.category.rawValue : "\(payload.aps.category.rawValue)_\(payload.shion.cardId)"
        return ShionNotificationCategorySpec(categoryIdentifier: cid, actions: actions)
    }

    public static func decodePayload(from userInfo: [AnyHashable: Any]) throws -> ApnsNotificationPayload {
        let clean = sanitizeDict(userInfo)
        guard JSONSerialization.isValidJSONObject(clean), let data = try? JSONSerialization.data(withJSONObject: clean),
              let decoded = try? JSONDecoder().decode(ApnsNotificationPayload.self, from: data) else {
            throw ShionExtensionError.invalidNotificationPayload("Invalid APNs payload")
        }
        return decoded
    }

    public static func buildResolvePayload(for actionIdentifier: String, payload: ApnsNotificationPayload, userText: String? = nil, now: Date = Date()) -> CardResolvePayload? {
        if actionIdentifier.isEmpty || [ShionNotificationActionID.appleDefaultTap, ShionNotificationActionID.appleDismiss].contains(actionIdentifier) { return nil }
        let note = userText?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let q = payload.shion.quickActions.first(where: { $0.actionIdentifier == actionIdentifier }) {
            return CardResolvePayload(cardId: payload.shion.cardId, piUiRequestId: payload.shion.piUiRequestId, resolution: .selectOption, selectedOptionIds: [q.optionId], userNote: note)
        }
        return switch actionIdentifier {
        case ShionNotificationActionID.approve: CardResolvePayload(cardId: payload.shion.cardId, piUiRequestId: payload.shion.piUiRequestId, resolution: .approve, userNote: note)
        case ShionNotificationActionID.reject: CardResolvePayload(cardId: payload.shion.cardId, piUiRequestId: payload.shion.piUiRequestId, resolution: .reject, userNote: note, rememberPreference: note != nil ? true : nil)
        case ShionNotificationActionID.snooze1Hour: CardResolvePayload(cardId: payload.shion.cardId, piUiRequestId: payload.shion.piUiRequestId, resolution: .snooze, userNote: note, snoozeUntil: ShionTimestamp.string(from: now.addingTimeInterval(3600)))
        case ShionNotificationActionID.expandToThread: CardResolvePayload(cardId: payload.shion.cardId, piUiRequestId: payload.shion.piUiRequestId, resolution: .upgradeToThread, userNote: note)
        default: nil
        }
    }

    @discardableResult
    public static func handleBackgroundAction(actionIdentifier: String, userInfo: [AnyHashable: Any], userText: String? = nil, keychainStore: ShionKeychainStore, httpExecutor: any ShionHTTPExecuting = URLSessionHTTPExecutor(), now: Date = Date()) async throws -> CardResolvePayload? {
        let apns = try decodePayload(from: userInfo)
        guard let resolve = buildResolvePayload(for: actionIdentifier, payload: apns, userText: userText, now: now) else { return nil }
        guard let config = try keychainStore.loadEndpointConfig() else { throw ShionExtensionError.missingEndpointConfig }
        _ = try await ShionRESTClient(config: config, executor: httpExecutor).resolveCard(resolve)
        return resolve
    }

    #if canImport(UserNotifications)
    public static func defaultNotificationCategories(language: ShionLanguage? = nil) -> Set<UNNotificationCategory> { Set(defaultCategorySpecs(language: language).map(makeUNCategory)) }
    public static func dynamicNotificationCategory(for payload: ApnsNotificationPayload, language: ShionLanguage? = nil) -> (category: UNNotificationCategory, categoryIdentifier: String) {
        let spec = dynamicCategorySpec(for: payload, language: language)
        return (makeUNCategory(from: spec), spec.categoryIdentifier)
    }
    private static func makeUNCategory(from spec: ShionNotificationCategorySpec) -> UNNotificationCategory {
        let actions = spec.actions.map { item -> UNNotificationAction in
            var opts: UNNotificationActionOptions = []
            if item.opensForeground { opts.insert(.foreground) }
            if item.isDestructive { opts.insert(.destructive) }
            if item.requiresAuthentication { opts.insert(.authenticationRequired) }
            return UNNotificationAction(identifier: item.identifier, title: item.title, options: opts)
        }
        return UNNotificationCategory(identifier: spec.categoryIdentifier, actions: actions, intentIdentifiers: [], options: [.customDismissAction])
    }
    #endif

    private static func sanitizeDict(_ raw: [AnyHashable: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in raw {
            guard let key = k as? String else { continue }
            if let d = v as? [AnyHashable: Any] { out[key] = sanitizeDict(d) }
            else if let arr = v as? [Any] { out[key] = arr.compactMap { ($0 as? [AnyHashable: Any]).map(sanitizeDict) ?? ($0 is String || $0 is NSNumber || $0 is Bool ? $0 : nil) } }
            else if v is String || v is NSNumber || v is Bool || v is NSNull { out[key] = v }
        }
        return out
    }
}

public enum ShionSharedMediaKind: String, Codable, Sendable, Equatable, CaseIterable {
    case audio, pdf, image, webLink = "web_link", document, binary
}

public struct ShionClassifiedShareItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String, kind: ShionSharedMediaKind, fileURL: URL?, remoteURL: URL?, title: String?, textContent: String?
    public let suggestedFilename: String, mimeType: String, sizeBytes: Int, sourceHint: AttachmentRefSourceHint

    public init(id: String = "share-\(UUID().uuidString.lowercased())", kind: ShionSharedMediaKind, fileURL: URL? = nil, remoteURL: URL? = nil, title: String? = nil, textContent: String? = nil, suggestedFilename: String, mimeType: String, sizeBytes: Int, sourceHint: AttachmentRefSourceHint) {
        self.id = id; self.kind = kind; self.fileURL = fileURL; self.remoteURL = remoteURL; self.title = title
        self.textContent = textContent; self.suggestedFilename = suggestedFilename; self.mimeType = mimeType; self.sizeBytes = sizeBytes; self.sourceHint = sourceHint
    }

    public func materializeUploadFile(in directory: URL = FileManager.default.temporaryDirectory) throws -> (url: URL, isTemporary: Bool) {
        if let fileURL { return (fileURL, false) }
        let tempURL = directory.appendingPathComponent("\(id)-\(suggestedFilename)")
        if let remoteURL {
            var dict: [String: String] = ["url": remoteURL.absoluteString]
            if let t = title?.nilIfEmpty { dict["title"] = t }
            if let n = textContent?.nilIfEmpty { dict["notes"] = n }
            try JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]).write(to: tempURL, options: .atomic)
            return (tempURL, true)
        }
        if let textContent { try Data(textContent.utf8).write(to: tempURL, options: .atomic); return (tempURL, true) }
        throw ShionExtensionError.unsupportedShareContent("Empty share item")
    }
}

public enum ShionShareClassifier: Sendable {
    public static func classify(fileURL: URL, preferredSourceHint: AttachmentRefSourceHint? = nil) -> ShionClassifiedShareItem {
        let name = fileURL.lastPathComponent.nilIfEmpty ?? "shared-file.bin"
        let ext = fileURL.pathExtension.lowercased()
        let kind: ShionSharedMediaKind = ["m4a", "mp3", "wav", "aac", "caf", "flac", "ogg", "opus"].contains(ext) ? .audio
            : ext == "pdf" ? .pdf
            : ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif"].contains(ext) ? .image
            : ["txt", "md", "markdown", "json", "csv", "docx", "xlsx", "pptx"].contains(ext) ? .document : .binary
        let size = ((try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber)?.intValue ?? 0
        let l = name.lowercased()
        let isShot = ["screenshot", "screen shot", "スクリーンショット", "截屏", "截图"].contains { l.contains($0) }
        let hint = preferredSourceHint ?? (kind == .audio ? .voiceMemo : (kind == .image && isShot ? .screenshot : .shareSheet))
        return ShionClassifiedShareItem(kind: kind, fileURL: fileURL, title: fileURL.deletingPathExtension().lastPathComponent, suggestedFilename: name, mimeType: ShionRESTClient.inferMimeType(forFilename: name), sizeBytes: size, sourceHint: hint)
    }

    public static func classify(webURL: URL, title: String? = nil, notes: String? = nil, sourceHint: AttachmentRefSourceHint = .shareSheet) -> ShionClassifiedShareItem {
        let host = (webURL.host ?? "link").replacingOccurrences(of: "[^a-zA-Z0-9.-]", with: "-", options: .regularExpression)
        return ShionClassifiedShareItem(kind: .webLink, remoteURL: webURL, title: title ?? webURL.absoluteString, textContent: notes, suggestedFilename: "shared-link-\(host).json", mimeType: "application/json", sizeBytes: webURL.absoluteString.utf8.count, sourceHint: sourceHint)
    }

    public static func classify(text: String, title: String? = nil, sourceHint: AttachmentRefSourceHint = .shareSheet, language: ShionLanguage? = nil) -> ShionClassifiedShareItem {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains(where: \.isWhitespace), let url = URL(string: t), ["http", "https"].contains(url.scheme?.lowercased()) { return classify(webURL: url, title: title, sourceHint: sourceHint) }
        return ShionClassifiedShareItem(kind: .document, title: title ?? ShionL10n.string("share.default_note_title", language: language), textContent: text, suggestedFilename: "shared-note.txt", mimeType: "text/plain", sizeBytes: text.utf8.count, sourceHint: sourceHint)
    }
}

public enum ShionQueuedUploadState: Sendable, Equatable { case queued, uploading(fractionCompleted: Double), completed(AttachmentRef), failed(String) }
public struct ShionQueuedUploadItem: Identifiable, Sendable, Equatable {
    public var id: String { item.id }
    public let item: ShionClassifiedShareItem
    public var state: ShionQueuedUploadState
    public init(item: ShionClassifiedShareItem, state: ShionQueuedUploadState = .queued) { self.item = item; self.state = state }
}

public actor ShionShareUploadQueue {
    private var entries: [ShionQueuedUploadItem] = []
    public init() {}
    @discardableResult public func enqueue(_ item: ShionClassifiedShareItem) -> ShionQueuedUploadItem { let q = ShionQueuedUploadItem(item: item); entries.append(q); return q }
    public func items() -> [ShionQueuedUploadItem] { entries }

    public func processAll(using keychainStore: ShionKeychainStore, tusUploader: any ShionTUSUploading = TUSKitFileUploader(), onItemProgress: (@Sendable (String, UploadProgress) -> Void)? = nil) async throws -> [AttachmentRef] {
        guard let config = try keychainStore.loadEndpointConfig() else { throw ShionExtensionError.missingEndpointConfig }
        let client = ShionRESTClient(config: config, tusUploader: tusUploader)
        var out: [AttachmentRef] = []
        for idx in entries.indices {
            if case .completed(let ref) = entries[idx].state { out.append(ref); continue }
            let item = entries[idx].item; entries[idx].state = .uploading(fractionCompleted: 0)
            let mat = try item.materializeUploadFile()
            defer { if mat.isTemporary { try? FileManager.default.removeItem(at: mat.url) } }
            do {
                let ref = try await client.uploadFile(fileURL: mat.url, mimeType: item.mimeType, sourceHint: item.sourceHint) { onItemProgress?(item.id, $0) }
                entries[idx].state = .completed(ref); out.append(ref)
            } catch { entries[idx].state = .failed(error.localizedDescription); throw error }
        }
        return out
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
