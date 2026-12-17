import Foundation
import ShionProtocol
#if canImport(UserNotifications)
import UserNotifications
#endif

// MARK: - APNs Actionable Notification Support

/// Standard action identifiers registered on Shion's `UNNotificationCategory` definitions.
public enum ShionNotificationActionID: Sendable {
    public static let approve = "SHION_ACTION_APPROVE"
    public static let reject = "SHION_ACTION_REJECT"
    public static let snooze1Hour = "SHION_ACTION_SNOOZE_1H"
    public static let expandToThread = "SHION_ACTION_EXPAND_THREAD"

    public static let appleDefaultTap = "com.apple.UNNotificationDefaultActionIdentifier"
    public static let appleDismiss = "com.apple.UNNotificationDismissActionIdentifier"
}

/// Platform-neutral specification of a notification quick action button.
public struct ShionNotificationActionSpec: Identifiable, Sendable, Equatable {
    public var id: String { identifier }
    public let identifier: String
    public let title: String
    public let opensForeground: Bool
    public let isDestructive: Bool
    public let requiresAuthentication: Bool

    public init(
        identifier: String,
        title: String,
        opensForeground: Bool = false,
        isDestructive: Bool = false,
        requiresAuthentication: Bool = false
    ) {
        self.identifier = identifier
        self.title = title
        self.opensForeground = opensForeground
        self.isDestructive = isDestructive
        self.requiresAuthentication = requiresAuthentication
    }
}

/// Platform-neutral specification of a notification category and its ordered actions.
public struct ShionNotificationCategorySpec: Identifiable, Sendable, Equatable {
    public var id: String { categoryIdentifier }
    public let categoryIdentifier: String
    public let actions: [ShionNotificationActionSpec]

    public init(categoryIdentifier: String, actions: [ShionNotificationActionSpec]) {
        self.categoryIdentifier = categoryIdentifier
        self.actions = actions
    }
}

/// Errors emitted while handling APNs notification payloads or Share Extension items.
public enum ShionExtensionError: Error, Sendable, Equatable, LocalizedError {
    case missingEndpointConfig
    case invalidNotificationPayload(String)
    case unsupportedShareContent(String)

    public var errorDescription: String? {
        switch self {
        case .missingEndpointConfig:
            return ShionL10n.string("error.ext.missing_config")
        case .invalidNotificationPayload(let detail):
            return ShionL10n.format("error.ext.invalid_payload", detail)
        case .unsupportedShareContent(let detail):
            return ShionL10n.format("error.ext.unsupported_share", detail)
        }
    }
}

/// Shared helpers for iOS/macOS Notification Service/Content Extensions and lock-screen action callbacks.
public enum ShionNotificationSupport: Sendable {
    /// Default specs for all four `ApnsNotificationPayloadApsCategory` categories (`SHION_MICRO_ASK`, `SHION_PROPOSAL`, `SHION_DISCUSSION`, `SHION_EXTENSION`).
    public static func defaultCategorySpecs(language: ShionLanguage? = nil) -> [ShionNotificationCategorySpec] {
        [
            ShionNotificationCategorySpec(
                categoryIdentifier: ApnsNotificationPayloadApsCategory.shionMicroAsk.rawValue,
                actions: [
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.snooze1Hour,
                        title: ShionL10n.string("notification.action.snooze_1h", language: language)
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.expandToThread,
                        title: ShionL10n.string("notification.action.discuss_in_shion", language: language),
                        opensForeground: true
                    )
                ]
            ),
            ShionNotificationCategorySpec(
                categoryIdentifier: ApnsNotificationPayloadApsCategory.shionProposal.rawValue,
                actions: [
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.approve,
                        title: ShionL10n.string("notification.action.approve", language: language)
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.reject,
                        title: ShionL10n.string("notification.action.reject", language: language),
                        isDestructive: true
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.expandToThread,
                        title: ShionL10n.string("notification.action.expand_to_thread", language: language),
                        opensForeground: true
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.snooze1Hour,
                        title: ShionL10n.string("notification.action.snooze_1h", language: language)
                    )
                ]
            ),
            ShionNotificationCategorySpec(
                categoryIdentifier: ApnsNotificationPayloadApsCategory.shionDiscussion.rawValue,
                actions: [
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.expandToThread,
                        title: ShionL10n.string("notification.action.expand_discussion", language: language),
                        opensForeground: true
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.snooze1Hour,
                        title: ShionL10n.string("notification.action.snooze_1h", language: language)
                    )
                ]
            ),
            ShionNotificationCategorySpec(
                categoryIdentifier: ApnsNotificationPayloadApsCategory.shionExtension.rawValue,
                actions: [
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.approve,
                        title: ShionL10n.string("notification.action.enable_extension", language: language),
                        requiresAuthentication: true
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.reject,
                        title: ShionL10n.string("notification.action.reject", language: language),
                        isDestructive: true
                    ),
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.expandToThread,
                        title: ShionL10n.string("notification.action.inspect_diff", language: language),
                        opensForeground: true
                    )
                ]
            )
        ]
    }

    /// Builds a per-card dynamic category spec incorporating up to 3 `quick_actions` from `ApnsNotificationPayload`.
    public static func dynamicCategorySpec(
        for payload: ApnsNotificationPayload,
        language: ShionLanguage? = nil
    ) -> ShionNotificationCategorySpec {
        let requiresAuth = payload.aps.category == .shionExtension
        var actions: [ShionNotificationActionSpec] = payload.shion.quickActions.prefix(3).map { item in
            ShionNotificationActionSpec(
                identifier: item.actionIdentifier,
                title: item.title,
                opensForeground: false,
                isDestructive: false,
                requiresAuthentication: requiresAuth
            )
        }

        switch payload.aps.category {
        case .shionMicroAsk:
            actions.append(
                ShionNotificationActionSpec(
                    identifier: ShionNotificationActionID.expandToThread,
                    title: ShionL10n.string("notification.action.discuss", language: language),
                    opensForeground: true
                )
            )
        case .shionProposal:
            if actions.isEmpty {
                actions.append(
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.approve,
                        title: ShionL10n.string("notification.action.approve", language: language)
                    )
                )
            }
            actions.append(
                ShionNotificationActionSpec(
                    identifier: ShionNotificationActionID.reject,
                    title: ShionL10n.string("notification.action.reject", language: language),
                    isDestructive: true
                )
            )
            actions.append(
                ShionNotificationActionSpec(
                    identifier: ShionNotificationActionID.expandToThread,
                    title: ShionL10n.string("notification.action.expand_to_thread", language: language),
                    opensForeground: true
                )
            )
        case .shionDiscussion:
            actions.append(
                ShionNotificationActionSpec(
                    identifier: ShionNotificationActionID.expandToThread,
                    title: ShionL10n.string("notification.action.expand_discussion", language: language),
                    opensForeground: true
                )
            )
        case .shionExtension:
            if actions.isEmpty {
                actions.append(
                    ShionNotificationActionSpec(
                        identifier: ShionNotificationActionID.approve,
                        title: ShionL10n.string("notification.action.enable_extension", language: language),
                        requiresAuthentication: true
                    )
                )
            }
            actions.append(
                ShionNotificationActionSpec(
                    identifier: ShionNotificationActionID.reject,
                    title: ShionL10n.string("notification.action.reject", language: language),
                    isDestructive: true
                )
            )
            actions.append(
                ShionNotificationActionSpec(
                    identifier: ShionNotificationActionID.expandToThread,
                    title: ShionL10n.string("notification.action.inspect_diff", language: language),
                    opensForeground: true
                )
            )
        }

        let categoryId: String
        if payload.shion.quickActions.isEmpty {
            categoryId = payload.aps.category.rawValue
        } else {
            categoryId = "\(payload.aps.category.rawValue)_\(payload.shion.cardId)"
        }
        return ShionNotificationCategorySpec(categoryIdentifier: categoryId, actions: actions)
    }

    /// Decodes an `ApnsNotificationPayload` from a `UNNotificationContent.userInfo` dictionary.
    public static func decodePayload(from userInfo: [AnyHashable: Any]) throws -> ApnsNotificationPayload {
        let sanitized = sanitizeJSONDictionary(userInfo)
        guard JSONSerialization.isValidJSONObject(sanitized) else {
            throw ShionExtensionError.invalidNotificationPayload("userInfo is not a valid JSON object")
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: sanitized, options: [])
            return try decodePayload(from: data)
        } catch {
            throw ShionExtensionError.invalidNotificationPayload(error.localizedDescription)
        }
    }

    /// Decodes an `ApnsNotificationPayload` from raw UTF-8 JSON bytes.
    public static func decodePayload(from data: Data) throws -> ApnsNotificationPayload {
        do {
            return try JSONDecoder().decode(ApnsNotificationPayload.self, from: data)
        } catch {
            throw ShionExtensionError.invalidNotificationPayload(error.localizedDescription)
        }
    }

    /// Maps an interactive notification `actionIdentifier` + `ApnsNotificationPayload` into a `CardResolvePayload`
    /// ready for background `POST /api/v1/cards/{card_id}/resolve`.
    /// Returns `nil` for passive banner dismissal or plain notification body tap.
    public static func buildResolvePayload(
        for actionIdentifier: String,
        payload: ApnsNotificationPayload,
        userText: String? = nil,
        now: Date = Date()
    ) -> CardResolvePayload? {
        if actionIdentifier == ShionNotificationActionID.appleDefaultTap
            || actionIdentifier == ShionNotificationActionID.appleDismiss
            || actionIdentifier.isEmpty {
            return nil
        }

        let cleanedNote: String? = {
            guard let trimmed = userText?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }()

        if let matchedQuickAction = payload.shion.quickActions.first(where: { $0.actionIdentifier == actionIdentifier }) {
            return CardResolvePayload(
                cardId: payload.shion.cardId,
                piUiRequestId: payload.shion.piUiRequestId,
                resolution: .selectOption,
                selectedOptionIds: [matchedQuickAction.optionId],
                userNote: cleanedNote
            )
        }

        switch actionIdentifier {
        case ShionNotificationActionID.approve:
            return CardResolvePayload(
                cardId: payload.shion.cardId,
                piUiRequestId: payload.shion.piUiRequestId,
                resolution: .approve,
                userNote: cleanedNote
            )

        case ShionNotificationActionID.reject:
            return CardResolvePayload(
                cardId: payload.shion.cardId,
                piUiRequestId: payload.shion.piUiRequestId,
                resolution: .reject,
                userNote: cleanedNote,
                rememberPreference: cleanedNote != nil ? true : nil
            )

        case ShionNotificationActionID.snooze1Hour:
            let snoozeTarget = ShionTimestamp.string(from: now.addingTimeInterval(3600))
            return CardResolvePayload(
                cardId: payload.shion.cardId,
                piUiRequestId: payload.shion.piUiRequestId,
                resolution: .snooze,
                userNote: cleanedNote,
                snoozeUntil: snoozeTarget
            )

        case ShionNotificationActionID.expandToThread:
            return CardResolvePayload(
                cardId: payload.shion.cardId,
                piUiRequestId: payload.shion.piUiRequestId,
                resolution: .upgradeToThread,
                userNote: cleanedNote
            )

        default:
            return nil
        }
    }

    /// Executes a full background APNs action callback using App Group Keychain credentials and `ShionRESTClient`.
    @discardableResult
    public static func handleBackgroundAction(
        actionIdentifier: String,
        userInfo: [AnyHashable: Any],
        userText: String? = nil,
        keychainStore: ShionKeychainStore,
        httpExecutor: any ShionHTTPExecuting = URLSessionHTTPExecutor(),
        now: Date = Date()
    ) async throws -> CardResolvePayload? {
        let apnsPayload = try decodePayload(from: userInfo)
        guard let resolvePayload = buildResolvePayload(
            for: actionIdentifier,
            payload: apnsPayload,
            userText: userText,
            now: now
        ) else {
            return nil
        }
        guard let config = try keychainStore.loadEndpointConfig() else {
            throw ShionExtensionError.missingEndpointConfig
        }
        let client = ShionRESTClient(config: config, executor: httpExecutor)
        _ = try await client.resolveCard(resolvePayload)
        return resolvePayload
    }

    #if canImport(UserNotifications)
    /// Converts `defaultCategorySpecs()` into `Set<UNNotificationCategory>` for registration at app launch.
    public static func defaultNotificationCategories(language: ShionLanguage? = nil) -> Set<UNNotificationCategory> {
        Set(defaultCategorySpecs(language: language).map(makeUNCategory))
    }

    /// Builds a dynamic `UNNotificationCategory` and its identifier from an incoming `ApnsNotificationPayload`
    /// inside `UNNotificationServiceExtension.didReceive(_:withContentHandler:)`.
    public static func dynamicNotificationCategory(
        for payload: ApnsNotificationPayload,
        language: ShionLanguage? = nil
    ) -> (category: UNNotificationCategory, categoryIdentifier: String) {
        let spec = dynamicCategorySpec(for: payload, language: language)
        return (makeUNCategory(from: spec), spec.categoryIdentifier)
    }

    private static func makeUNCategory(from spec: ShionNotificationCategorySpec) -> UNNotificationCategory {
        let unActions = spec.actions.map { actionSpec -> UNNotificationAction in
            var options: UNNotificationActionOptions = []
            if actionSpec.opensForeground {
                options.insert(.foreground)
            }
            if actionSpec.isDestructive {
                options.insert(.destructive)
            }
            if actionSpec.requiresAuthentication {
                options.insert(.authenticationRequired)
            }
            return UNNotificationAction(
                identifier: actionSpec.identifier,
                title: actionSpec.title,
                options: options
            )
        }
        return UNNotificationCategory(
            identifier: spec.categoryIdentifier,
            actions: unActions,
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
    }
    #endif

    private static func sanitizeJSONDictionary(_ raw: [AnyHashable: Any]) -> [String: Any] {
        var output: [String: Any] = [:]
        for (key, value) in raw {
            guard let stringKey = key as? String else { continue }
            if let nestedDict = value as? [AnyHashable: Any] {
                output[stringKey] = sanitizeJSONDictionary(nestedDict)
            } else if let array = value as? [Any] {
                output[stringKey] = sanitizeJSONArray(array)
            } else if value is String || value is NSNumber || value is Bool || value is Int || value is Double || value is NSNull {
                output[stringKey] = value
            }
        }
        return output
    }

    private static func sanitizeJSONArray(_ raw: [Any]) -> [Any] {
        raw.compactMap { element in
            if let nestedDict = element as? [AnyHashable: Any] {
                return sanitizeJSONDictionary(nestedDict)
            } else if let nestedArr = element as? [Any] {
                return sanitizeJSONArray(nestedArr)
            } else if element is String || element is NSNumber || element is Bool || element is Int || element is Double || element is NSNull {
                return element
            }
            return nil
        }
    }
}

// MARK: - Share Extension Classification & Upload Queue

/// High-level media category for items shared into Shion via macOS/iOS Share Sheet or drag-and-drop.
public enum ShionSharedMediaKind: String, Codable, Sendable, Equatable, CaseIterable {
    case audio = "audio"
    case pdf = "pdf"
    case image = "image"
    case webLink = "web_link"
    case document = "document"
    case binary = "binary"
}

/// Normalized descriptor of a shared file, voice recording, PDF, image, or web link ready for upload.
public struct ShionClassifiedShareItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let kind: ShionSharedMediaKind
    public let fileURL: URL?
    public let remoteURL: URL?
    public let title: String?
    public let textContent: String?
    public let suggestedFilename: String
    public let mimeType: String
    public let sizeBytes: Int
    public let sourceHint: AttachmentRefSourceHint

    public init(
        id: String = "share-\(UUID().uuidString.lowercased())",
        kind: ShionSharedMediaKind,
        fileURL: URL? = nil,
        remoteURL: URL? = nil,
        title: String? = nil,
        textContent: String? = nil,
        suggestedFilename: String,
        mimeType: String,
        sizeBytes: Int,
        sourceHint: AttachmentRefSourceHint
    ) {
        self.id = id
        self.kind = kind
        self.fileURL = fileURL
        self.remoteURL = remoteURL
        self.title = title
        self.textContent = textContent
        self.suggestedFilename = suggestedFilename
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.sourceHint = sourceHint
    }

    /// Converts this item into an `AttachmentRef` preview prior to or after upload.
    public func toAttachmentRef(
        attachmentId: String? = nil,
        sha256: String? = nil
    ) -> AttachmentRef {
        AttachmentRef(
            attachmentId: attachmentId ?? id,
            filename: suggestedFilename,
            mimeType: mimeType,
            sizeBytes: sizeBytes,
            sha256: sha256,
            sourceHint: sourceHint
        )
    }

    /// Materializes a shared web link or text snippet to a temporary local file if `fileURL` is nil,
    /// allowing uniform ingestion via `ShionRESTClient.uploadFileChunked`.
    public func materializeUploadFile(
        in directory: URL = FileManager.default.temporaryDirectory
    ) throws -> (url: URL, isTemporary: Bool) {
        if let fileURL {
            return (fileURL, false)
        }
        let payloadObject: [String: String]
        if let remoteURL {
            var dict: [String: String] = ["url": remoteURL.absoluteString]
            if let title, !title.isEmpty { dict["title"] = title }
            if let textContent, !textContent.isEmpty { dict["notes"] = textContent }
            payloadObject = dict
        } else if let textContent {
            let tempURL = directory.appendingPathComponent("\(id)-\(suggestedFilename)")
            guard let data = textContent.data(using: .utf8) else {
                throw ShionExtensionError.unsupportedShareContent("Text encoding failed")
            }
            try data.write(to: tempURL, options: .atomic)
            return (tempURL, true)
        } else {
            throw ShionExtensionError.unsupportedShareContent("Share item has neither fileURL nor remoteURL/textContent")
        }

        let data = try JSONSerialization.data(withJSONObject: payloadObject, options: [.sortedKeys])
        let tempURL = directory.appendingPathComponent("\(id)-\(suggestedFilename)")
        try data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }
}

/// Pure classifier mapping shared files, recordings, PDFs, screenshots, and web URLs into `ShionClassifiedShareItem`.
public enum ShionShareClassifier: Sendable {
    public static func classify(
        fileURL: URL,
        preferredSourceHint: AttachmentRefSourceHint? = nil
    ) -> ShionClassifiedShareItem {
        let filename = fileURL.lastPathComponent.isEmpty ? "shared-file.bin" : fileURL.lastPathComponent
        let ext = fileURL.pathExtension.lowercased()
        let (kind, mimeType) = mediaKindAndMime(forExtension: ext)

        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let sizeBytes = (attributes?[.size] as? NSNumber)?.intValue ?? (attributes?[.size] as? Int) ?? 0

        let resolvedHint: AttachmentRefSourceHint
        if let preferredSourceHint {
            resolvedHint = preferredSourceHint
        } else if kind == .audio {
            resolvedHint = .voiceMemo
        } else if kind == .image && isLikelyScreenshot(filename: filename) {
            resolvedHint = .screenshot
        } else {
            resolvedHint = .shareSheet
        }

        return ShionClassifiedShareItem(
            kind: kind,
            fileURL: fileURL,
            title: fileURL.deletingPathExtension().lastPathComponent,
            suggestedFilename: filename,
            mimeType: mimeType,
            sizeBytes: sizeBytes,
            sourceHint: resolvedHint
        )
    }

    public static func classify(
        webURL: URL,
        title: String? = nil,
        notes: String? = nil,
        sourceHint: AttachmentRefSourceHint = .shareSheet
    ) -> ShionClassifiedShareItem {
        let host = webURL.host ?? "link"
        let sanitizedHost = host.replacingOccurrences(of: "[^a-zA-Z0-9.-]", with: "-", options: .regularExpression)
        let filename = "shared-link-\(sanitizedHost).json"
        var payloadDict: [String: String] = ["url": webURL.absoluteString]
        if let title, !title.isEmpty { payloadDict["title"] = title }
        if let notes, !notes.isEmpty { payloadDict["notes"] = notes }
        let estimatedBytes = (try? JSONSerialization.data(withJSONObject: payloadDict).count) ?? webURL.absoluteString.utf8.count

        return ShionClassifiedShareItem(
            kind: .webLink,
            remoteURL: webURL,
            title: title ?? webURL.absoluteString,
            textContent: notes,
            suggestedFilename: filename,
            mimeType: "application/json",
            sizeBytes: estimatedBytes,
            sourceHint: sourceHint
        )
    }

    public static func classify(
        text: String,
        title: String? = nil,
        sourceHint: AttachmentRefSourceHint = .shareSheet,
        language: ShionLanguage? = nil
    ) -> ShionClassifiedShareItem {
        if let detectedURL = detectStandaloneURL(in: text) {
            return classify(webURL: detectedURL, title: title, sourceHint: sourceHint)
        }
        let filename = "shared-note.txt"
        return ShionClassifiedShareItem(
            kind: .document,
            title: title ?? ShionL10n.string("share.default_note_title", language: language),
            textContent: text,
            suggestedFilename: filename,
            mimeType: "text/plain",
            sizeBytes: text.utf8.count,
            sourceHint: sourceHint
        )
    }

    public static func mediaKindAndMime(forExtension ext: String) -> (kind: ShionSharedMediaKind, mimeType: String) {
        switch ext.lowercased() {
        case "m4a":
            return (.audio, "audio/mp4")
        case "mp3":
            return (.audio, "audio/mpeg")
        case "wav":
            return (.audio, "audio/wav")
        case "aac":
            return (.audio, "audio/aac")
        case "caf":
            return (.audio, "audio/x-caf")
        case "flac":
            return (.audio, "audio/flac")
        case "ogg", "opus":
            return (.audio, "audio/ogg")
        case "pdf":
            return (.pdf, "application/pdf")
        case "png":
            return (.image, "image/png")
        case "jpg", "jpeg":
            return (.image, "image/jpeg")
        case "heic", "heif":
            return (.image, "image/heic")
        case "webp":
            return (.image, "image/webp")
        case "gif":
            return (.image, "image/gif")
        case "txt":
            return (.document, "text/plain")
        case "md", "markdown":
            return (.document, "text/markdown")
        case "json":
            return (.document, "application/json")
        case "csv":
            return (.document, "text/csv")
        case "ics":
            return (.document, "text/calendar")
        case "docx":
            return (.document, "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
        case "xlsx":
            return (.document, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        case "pptx":
            return (.document, "application/vnd.openxmlformats-officedocument.presentationml.presentation")
        default:
            return (.binary, "application/octet-stream")
        }
    }

    private static func isLikelyScreenshot(filename: String) -> Bool {
        let lower = filename.lowercased()
        return lower.contains("screenshot")
            || lower.contains("screen shot")
            || lower.contains("スクリーンショット")
            || lower.contains("截屏")
            || lower.contains("截图")
    }

    private static func detectStandaloneURL(in raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: { $0.isWhitespace }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }
}

/// Lifecycle state of an item inside `ShionShareUploadQueue`.
public enum ShionQueuedUploadState: Sendable, Equatable {
    case queued
    case uploading(fractionCompleted: Double)
    case completed(AttachmentRef)
    case failed(String)
}

/// Observable snapshot of an item managed by `ShionShareUploadQueue`.
public struct ShionQueuedUploadItem: Identifiable, Sendable, Equatable {
    public var id: String { item.id }
    public let item: ShionClassifiedShareItem
    public var state: ShionQueuedUploadState

    public init(item: ShionClassifiedShareItem, state: ShionQueuedUploadState = .queued) {
        self.item = item
        self.state = state
    }
}

/// Actor-isolated upload queue used by iOS/macOS Share Extension to stream shared audio recordings, PDFs,
/// images, and web links in `16 MB` chunks using shared App Group Keychain credentials.
public actor ShionShareUploadQueue {
    private var entries: [ShionQueuedUploadItem] = []
    private let chunkSize: Int

    public init(chunkSize: Int = ShionRESTClient.defaultChunkSize) {
        self.chunkSize = chunkSize
    }

    @discardableResult
    public func enqueue(_ item: ShionClassifiedShareItem) -> ShionQueuedUploadItem {
        let queued = ShionQueuedUploadItem(item: item, state: .queued)
        entries.append(queued)
        return queued
    }

    @discardableResult
    public func enqueue(
        fileURL: URL,
        preferredSourceHint: AttachmentRefSourceHint? = nil
    ) -> ShionQueuedUploadItem {
        let classified = ShionShareClassifier.classify(fileURL: fileURL, preferredSourceHint: preferredSourceHint)
        return enqueue(classified)
    }

    @discardableResult
    public func enqueue(
        webURL: URL,
        title: String? = nil,
        notes: String? = nil
    ) -> ShionQueuedUploadItem {
        let classified = ShionShareClassifier.classify(webURL: webURL, title: title, notes: notes)
        return enqueue(classified)
    }

    public func items() -> [ShionQueuedUploadItem] {
        entries
    }

    public func clearCompleted() {
        entries.removeAll {
            if case .completed = $0.state { return true }
            return false
        }
    }

    /// Uploads all queued items sequentially using credentials read from the shared App Group `ShionKeychainStore`.
    public func processAll(
        using keychainStore: ShionKeychainStore,
        httpExecutor: any ShionHTTPExecuting = URLSessionHTTPExecutor(),
        onItemProgress: (@Sendable (String, UploadProgress) -> Void)? = nil
    ) async throws -> [AttachmentRef] {
        guard let config = try keychainStore.loadEndpointConfig() else {
            throw ShionExtensionError.missingEndpointConfig
        }
        return try await processAll(
            config: config,
            httpExecutor: httpExecutor,
            onItemProgress: onItemProgress
        )
    }

    /// Uploads all queued items sequentially via `ShionRESTClient.uploadFileChunked`.
    public func processAll(
        config: ShionEndpointConfig,
        httpExecutor: any ShionHTTPExecuting = URLSessionHTTPExecutor(),
        onItemProgress: (@Sendable (String, UploadProgress) -> Void)? = nil
    ) async throws -> [AttachmentRef] {
        let restClient = ShionRESTClient(config: config, executor: httpExecutor)
        var uploaded: [AttachmentRef] = []

        for index in entries.indices {
            if case .completed(let existing) = entries[index].state {
                uploaded.append(existing)
                continue
            }

            let shareItem = entries[index].item
            entries[index].state = .uploading(fractionCompleted: 0.0)

            let materialized: (url: URL, isTemporary: Bool)
            do {
                materialized = try shareItem.materializeUploadFile()
            } catch {
                entries[index].state = .failed(error.localizedDescription)
                throw error
            }
            defer {
                if materialized.isTemporary {
                    try? FileManager.default.removeItem(at: materialized.url)
                }
            }

            let itemId = shareItem.id
            do {
                let attachment = try await restClient.uploadFileChunked(
                    fileURL: materialized.url,
                    mimeType: shareItem.mimeType,
                    sourceHint: shareItem.sourceHint,
                    chunkSize: chunkSize
                ) { [weak self] progress in
                    onItemProgress?(itemId, progress)
                    guard let strongSelf = self else { return }
                    Task {
                        await strongSelf.recordProgress(itemId: itemId, fraction: progress.fractionCompleted)
                    }
                }
                entries[index].state = .completed(attachment)
                uploaded.append(attachment)
            } catch {
                entries[index].state = .failed(error.localizedDescription)
                throw error
            }
        }

        return uploaded
    }

    private func recordProgress(itemId: String, fraction: Double) {
        guard let idx = entries.firstIndex(where: { $0.item.id == itemId }) else { return }
        if case .completed = entries[idx].state { return }
        entries[idx].state = .uploading(fractionCompleted: fraction)
    }
}
