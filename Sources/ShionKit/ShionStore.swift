import Foundation
import Observation
import ShionProtocol

public struct ShionBranchKey: Hashable, Codable, Sendable {
    public let threadId: String, branchId: String
    public init(threadId: String, branchId: String) { self.threadId = threadId; self.branchId = branchId }
}

public struct ShionToolActivity: Identifiable, Sendable, Equatable {
    public let id: String, toolName: String
    public var summary: String?, isRunning: Bool
    public init(id: String, toolName: String, summary: String? = nil, isRunning: Bool) {
        self.id = id; self.toolName = toolName; self.summary = summary; self.isRunning = isRunning
    }
}

public struct ShionModelStreamResponse: Identifiable, Sendable, Equatable {
    public var id: String { "\(turnId)::\(modelId.rawValue)" }
    public let turnId: String, modelId: ModelSlotId
    public var entryId: String?, text: String, thinkingText: String
    public var toolActivities: [ShionToolActivity], recalledFactsCount: Int?
    public var answerParts: [ThreadAnswerPart]?
    var trailingText = ""
    public var uiBlocks: [ShionUIBlock], mcpAppUi: McpAppResourceDescriptor?, isStreaming: Bool

    public init(turnId: String, entryId: String? = nil, modelId: ModelSlotId, text: String = "", thinkingText: String = "", toolActivities: [ShionToolActivity] = [], recalledFactsCount: Int? = nil, uiBlocks: [ShionUIBlock] = [], answerParts: [ThreadAnswerPart]? = nil, mcpAppUi: McpAppResourceDescriptor? = nil, isStreaming: Bool = true) {
        self.turnId = turnId; self.entryId = entryId; self.modelId = modelId; self.text = text; self.thinkingText = thinkingText
        self.toolActivities = toolActivities; self.recalledFactsCount = recalledFactsCount; self.uiBlocks = uiBlocks; self.answerParts = answerParts; self.mcpAppUi = mcpAppUi; self.isStreaming = isStreaming
    }
}

public struct ShionConversationTurn: Identifiable, Sendable, Equatable {
    public var id: String { turnId }
    public var turnId: String
    public let threadId: String, branchId: String
    public var userPrompt: String?, attachments: [AttachmentRef], contextAttachments: [ContextAttachment]
    public var requestedCompareModels: [ModelSlotId], modelOrder: [ModelSlotId]
    public var responsesByModel: [ModelSlotId: ShionModelStreamResponse], isComplete: Bool
    public var contextReceipts: [ContextReceipt] = []
    public let createdAt: String

    public init(turnId: String, threadId: String, branchId: String, userPrompt: String? = nil, attachments: [AttachmentRef] = [], contextAttachments: [ContextAttachment] = [], requestedCompareModels: [ModelSlotId] = [], modelOrder: [ModelSlotId] = [], responsesByModel: [ModelSlotId: ShionModelStreamResponse] = [:], isComplete: Bool = false, createdAt: String = ShionTimestamp.nowString()) {
        self.turnId = turnId; self.threadId = threadId; self.branchId = branchId; self.userPrompt = userPrompt
        self.attachments = attachments
        // Only the presentation details belong in a persistent turn on screen.
        self.contextAttachments = contextAttachments.map {
            ContextAttachment(sourceExtId: $0.sourceExtId, pillId: $0.pillId, label: $0.label, iconSymbol: $0.iconSymbol, untrusted: $0.untrusted)
        }
        self.requestedCompareModels = requestedCompareModels; self.modelOrder = modelOrder
        self.responsesByModel = responsesByModel; self.isComplete = isComplete; self.createdAt = createdAt
    }

    public var orderedResponses: [ShionModelStreamResponse] { modelOrder.compactMap { responsesByModel[$0] } }
    public var isMultiModelComparison: Bool { requestedCompareModels.count > 1 || responsesByModel.count > 1 }
}

public struct ShionCitationTarget: Identifiable, Sendable, Equatable {
    public let id: UUID, fileId: String, label: String, pageNumber: Int?, seekSeconds: Double?
    public init(id: UUID = UUID(), fileId: String, label: String, pageNumber: Int? = nil, seekSeconds: Double? = nil) {
        self.id = id; self.fileId = fileId; self.label = label; self.pageNumber = pageNumber; self.seekSeconds = seekSeconds
    }
}

/// Reactive `@MainActor @Observable` store managing the 3-view workspace and 4 Client Extension Contribution Slots.
@MainActor
@Observable
public final class ShionStore {
    public nonisolated static let conversationSectionId = "conversation"
    public nonisolated static let insightsSectionId = "insights"
    public nonisolated static let librarySectionId = "library"

    public internal(set) var connectionState: ShionConnectionState = .disconnected
    public private(set) var endpointConfig: ShionEndpointConfig?
    public private(set) var lastEventCursor: String?
    public private(set) var presence: ShionPresenceState = .idle
    public private(set) var presenceStatusLine: String?
    public private(set) var focusUntil: String?
    public private(set) var models: [ModelSlotStatus] = []
    public internal(set) var catalog: ModelCatalog?
    public internal(set) var refreshingModels = false
    public internal(set) var catalogFailed = false
    public private(set) var serverWelcomeSummary: ServerWelcomePayload?
    public private(set) var lastError: ServerErrorPayload?

    public private(set) var allThreads: [ThreadSummary] = []
    public var turnsByBranch: [ShionBranchKey: [ShionConversationTurn]] = [:]
    public private(set) var insights: [InsightItem] = []
    public private(set) var libraryFiles: [LibraryFileItem] = []
    public private(set) var audits: [SilentAuditEntry] = []
    public private(set) var cards: [ShionCard] = []
    public private(set) var watches: [LongHorizonWatch] = []
    public private(set) var referenceShelf: [ReferenceDocument] = []

    public private(set) var extensions: [LoadedExtensionCapability] = []
    public private(set) var extensionPanels: [String: ExtensionPanelStatePayload] = [:]
    public var activeConsentRequest: LocalConsentRequestPayload?
    public private(set) var pendingConsentQueue: [LocalConsentRequestPayload] = []
    public private(set) var availableContextPills: [ContextAttachment] = []
    public var activeContextPillIds: Set<String> = []

    public var activeWorkspaceSectionId: String = ShionStore.conversationSectionId
    public var selectedExtensionPanelId: String?
    public var selectedThreadId: String?
    public var composingNewDiscussion = false
    public var readingFileId: String?
    @ObservationIgnored public var readerSelection: (@MainActor () -> String?)?
    public var quickSourceId: String?
    public var readingHighlight: ShionReadingHighlight?
    public var previousQuickThreadId: String?
    public var composerFocusRequest = 0
    public var sidebarOpen = true
    public var quickPanelHandler: (@MainActor () -> Void)?
    public var pendingNewSource: ContextSource?
    public var sidebarSearchRequest = 0
    @ObservationIgnored var writeQueue: Task<Void, Never>?
    public var activeScratchThreadId: String?
    public internal(set) var startFreshQuickAsk = false
    public internal(set) var quickTarget: ThreadLocation?
    public internal(set) var quickDraft = ShionComposerDraft()
    public var routeQuestion: ShionRouteQuestion? { quickDraft.routeQuestion ?? composerDraft(for: selectedThread).routeQuestion }
    public var resolvingRoute: Bool { quickDraft.resolvingRoute || composerDraft(for: selectedThread).resolvingRoute }
    public var selectedInsightId: String?
    public var selectedLibraryFileId: String?
    public var activeCitationTarget: ShionCitationTarget?

    public private(set) var quickAskFocusTrigger: Int = 0
    public private(set) var settingsOpenTrigger: Int = 0
    public private(set) var hasPendingSettingsRequest = false
    public internal(set) var isDemoPreview = false
    public var requiresLiveConnection = false
    public private(set) var emittedEnvelopes: [ClientEnvelope] = []

    @ObservationIgnored public let keychainStore: ShionKeychainStore
    @ObservationIgnored public var scratchAutoHideInterval: TimeInterval
    @ObservationIgnored public var clock: @Sendable () -> Date
    @ObservationIgnored public var outboundInterceptor: (@MainActor (ClientEnvelope) async throws -> Void)?
    @ObservationIgnored public var extensionEventObserver: (@MainActor (ServerEnvelope) -> Void)?

    @ObservationIgnored private var clientMetadata: ShionClientMetadata
    @ObservationIgnored private let reconnectPolicy: ShionReconnectPolicy
    @ObservationIgnored private let webSocketTransport: any ShionWebSocketTransport
    @ObservationIgnored private let httpExecutor: any ShionHTTPExecuting
    @ObservationIgnored private let tusUploader: any ShionTUSUploading
    @ObservationIgnored private var webSocketClient: ShionWebSocketClient?
    @ObservationIgnored private var envelopeStreamTask: Task<Void, Never>?
    @ObservationIgnored private var stateStreamTask: Task<Void, Never>?
    @ObservationIgnored private var pendingPinnedThreadIds: [String] = []
    @ObservationIgnored private var pendingScratchThreadIds: [String] = []
    @ObservationIgnored private var pendingCreates: [String: String] = [:]
    @ObservationIgnored private var loadingHistoryBranches: Set<ShionBranchKey> = []
    @ObservationIgnored private var dirtyBranches: Set<ShionBranchKey> = []
    @ObservationIgnored private var connectGeneration: UInt64 = 0
    @ObservationIgnored private var pendingConnection: ShionWebSocketClient?
    @ObservationIgnored private var connectionAttempt: UInt64 = 0
    @ObservationIgnored private var retryConnectionTask: Task<Void, Never>?
    public private(set) var endpointGeneration: UInt64 = 0
    @ObservationIgnored private var drafts: [ShionBranchKey: ShionComposerDraft] = [:]

    public init(endpointConfig: ShionEndpointConfig? = nil, keychainStore: ShionKeychainStore = ShionKeychainStore(), clientMetadata: ShionClientMetadata? = nil, reconnectPolicy: ShionReconnectPolicy = ShionReconnectPolicy(), webSocketTransport: any ShionWebSocketTransport = URLSessionWebSocketTransport(), httpExecutor: any ShionHTTPExecuting = URLSessionHTTPExecutor(), tusUploader: any ShionTUSUploading = TUSKitFileUploader(), scratchAutoHideInterval: TimeInterval = 12 * 3600, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.keychainStore = keychainStore; self.reconnectPolicy = reconnectPolicy; self.webSocketTransport = webSocketTransport
        self.httpExecutor = httpExecutor; self.tusUploader = tusUploader; self.scratchAutoHideInterval = scratchAutoHideInterval; self.clock = clock
        self.endpointConfig = endpointConfig ?? (try? keychainStore.loadEndpointConfig())
        self.lastEventCursor = try? keychainStore.loadLastEventCursor()
        self.clientMetadata = clientMetadata ?? ShionClientMetadata(
            deviceId: (try? keychainStore.loadOrCreateDeviceId()) ?? "shion-\(UUID().uuidString.lowercased())",
            platform: ShionClientMetadata.applicationPlatform(),
            apnsDeviceToken: try? keychainStore.loadApnsDeviceToken()
        )
    }

    public var locale: Locale { ShionLocaleManager.shared.locale }
    public var isConfigured: Bool { endpointConfig != nil }
    public var clientPlatform: ClientPlatform { clientMetadata.platform }
    public var streamBuffers: [ShionBranchKey: [ShionConversationTurn]] { turnsByBranch }
    public var recentAudits: [SilentAuditEntry] { audits }
    public var undoableAudits: [SilentAuditEntry] { audits.filter { $0.undoAvailable && $0.undoneAt == nil } }
    public var pendingCards: [ShionCard] { cards.filter { $0.status == .pending } }
    public var pendingExtensionApprovalCards: [ShionCard] { pendingCards.filter { $0.kind == .extensionApproval } }
    public var activeWatches: [LongHorizonWatch] { watches.filter { [.watching, .actionNeeded, .paused].contains($0.status) } }
    public var panelExtensions: [LoadedExtensionCapability] { extensions.filter(\.hasPanel) }
    public var selectedContextAttachments: [ContextAttachment] { availableContextPills.filter { activeContextPillIds.contains($0.pillId) } }
    public var threads: [ThreadSummary] {
        let now = clock()
        return allThreads.filter { !($0.archived ?? false) && !isScratchThreadExpired($0, referenceDate: now) }
    }
    public var sidebarThreads: [ThreadSummary] {
        allThreads
            .filter { !($0.archived ?? false) && ($0.mode == .pinned || $0.inWorkspace == true || $0.originCardId != nil || $0.originInsightId != nil) }
            .sorted { $0.mode != $1.mode ? $0.mode == .pinned : $0.updatedAt > $1.updatedAt }
    }
    public var recentScratchThreads: [ThreadSummary] {
        let now = clock()
        return allThreads
            .filter { !($0.archived ?? false) && $0.mode == .scratch && $0.inWorkspace != true && $0.originCardId == nil && $0.originInsightId == nil && !isScratchThreadExpired($0, referenceDate: now) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    public var selectedThread: ThreadSummary? {
        guard !composingNewDiscussion else { return nil }
        return selectedThreadId.flatMap { id in allThreads.first { $0.threadId == id && !($0.archived ?? false) } } ?? sidebarThreads.first
    }
    public var activeScratchThread: ThreadSummary? {
        guard !startFreshQuickAsk else { return nil }
        let now = clock()
        if let id = activeScratchThreadId,
           let hit = allThreads.first(where: { $0.threadId == id && !($0.archived ?? false) }),
           !isScratchThreadExpired(hit, referenceDate: now) {
            return hit
        }
        // A routed client never assumes that the latest scratch topic is the intended one.
        return serverWelcomeSummary?.contextRouting == true ? nil : recentScratchThreads.first
    }
    public var activeScratchTurns: [ShionConversationTurn] { activeScratchThread.map { turns(for: $0.threadId, branchId: $0.activeBranchId) } ?? [] }

    public func isScratchThreadExpired(_ thread: ThreadSummary, referenceDate: Date? = nil) -> Bool {
        guard thread.mode == .scratch && thread.inWorkspace != true && thread.originCardId == nil && thread.originInsightId == nil else { return false }
        let now = referenceDate ?? clock()
        let deadline = thread.autoArchiveAt.flatMap(ShionTimestamp.date(from:))
        let updated = ShionTimestamp.date(from: thread.updatedAt)
        let due = deadline.map { $0 <= now } ?? false
        let inactive = updated.map { now.timeIntervalSince($0) >= scratchAutoHideInterval } ?? false
        guard due || inactive else { return false }
        if thread.returnTo != nil || thread.branches?.contains(where: { branch in
            branch.bindings?.contains(where: { $0.linkedBy != nil || $0.pinnedBy == .user }) == true
        }) == true { return false }
        if allThreads.contains(where: { other in
            other.returnTo?.threadId == thread.threadId || other.branches?.contains(where: { branch in
                branch.bindings?.contains { item in
                    item.source.kind == .thread && item.source.sourceId == thread.threadId &&
                    (item.linkedBy != nil || item.pinnedBy != nil)
                } == true
            }) == true
        }) { return false }
        return true
    }

    public func composerDraft(for thread: ThreadSummary?) -> ShionComposerDraft {
        let key = ShionBranchKey(threadId: thread?.threadId ?? "", branchId: thread?.activeBranchId ?? "main")
        if let draft = drafts[key] { return draft }
        let draft = ShionComposerDraft(primaryModel: thread?.primaryModel ?? .auto, thinking: thread?.thinkingLevel)
        drafts[key] = draft
        return draft
    }

    public func turns(for threadId: String, branchId: String? = nil) -> [ShionConversationTurn] {
        let b = branchId ?? allThreads.first(where: { $0.threadId == threadId })?.activeBranchId ?? "main"
        return turnsByBranch[ShionBranchKey(threadId: threadId, branchId: b)] ?? []
    }

    public func isThreadStreaming(_ threadId: String, branchId: String? = nil) -> Bool { turns(for: threadId, branchId: branchId).contains { !$0.isComplete } }
    public func branches(for threadId: String) -> [ThreadBranchInfo] {
        guard let t = allThreads.first(where: { $0.threadId == threadId }) else { return [] }
        return (t.branches?.isEmpty == false) ? t.branches! : [ThreadBranchInfo(branchId: t.activeBranchId, label: "main", headEntryId: "head")]
    }

    public func applyBootstrap(_ s: BootstrapSnapshotResponse) {
        if requiresLiveConnection {
            for incoming in s.threads {
                guard let old = allThreads.first(where: { $0.threadId == incoming.threadId }) else { continue }
                for branch in incoming.branches ?? [] {
                    let before = old.branches?.first { $0.branchId == branch.branchId }
                    let key = ShionBranchKey(threadId: incoming.threadId, branchId: branch.branchId)
                    if before?.headEntryId != branch.headEntryId, turnsByBranch[key] != nil {
                        requestHistoryRefresh(key)
                    }
                }
            }
        }
        serverWelcomeSummary = s.welcome; presence = s.welcome.presence; models = s.welcome.models; catalog = s.welcome.modelCatalog
        if let exts = s.welcome.extensions { extensions = exts }
        allThreads = s.threads.filter { !($0.archived ?? false) }.sorted { $0.updatedAt > $1.updatedAt }
        for thread in allThreads { syncModelIfIdle(thread) }
        insights = s.insights.sorted { ($0.pinned ?? false) != ($1.pinned ?? false) ? ($0.pinned ?? false) : $0.updatedAt > $1.updatedAt }
        libraryFiles = s.libraryFiles.sorted { $0.updatedAt > $1.updatedAt }
        audits = s.audits.sorted { $0.createdAt > $1.createdAt }
        cards = s.cards; watches = s.watches.sorted { $0.updatedAt > $1.updatedAt }; referenceShelf = s.documents ?? []
        for p in s.extensionPanels { extensionPanels[p.extId] = p }
        if let sel = selectedThreadId, !allThreads.contains(where: { $0.threadId == sel }) {
            selectedThreadId = sidebarThreads.max { $0.updatedAt < $1.updatedAt }?.threadId
        } else if selectedThreadId == nil && !composingNewDiscussion {
            selectedThreadId = sidebarThreads.max { $0.updatedAt < $1.updatedAt }?.threadId
        }
        if let scr = activeScratchThreadId, !allThreads.contains(where: { $0.threadId == scr }) {
            activeScratchThreadId = nil
        }
        if selectedInsightId == nil { selectedInsightId = insights.first?.insightId }
        if selectedLibraryFileId == nil { selectedLibraryFileId = libraryFiles.first?.fileId }
    }

    public func applyServerEnvelope(_ envelope: ServerEnvelope) {
        apply(envelope)
    }

    public func apply(_ envelope: ServerEnvelope) {
        let decodedStream: ThreadStreamPayload? = (envelope.type == .threadStream)
            ? (try? envelope.payload.decodeModel(ThreadStreamPayload.self))
            : nil
        if !envelope.cursor.isEmpty {
            lastEventCursor = envelope.cursor
            let isEphemeralDelta: Bool = {
                guard envelope.type == .threadStream else { return false }
                guard let stream = decodedStream else { return true }
                return stream.eventKind == .textDelta || stream.eventKind == .thinkingDelta ||
                       stream.eventKind == .contextUpdated || stream.eventKind == .turnFailed
            }()
            if !isEphemeralDelta {
                try? keychainStore.saveLastEventCursor(envelope.cursor)
            }
        }
        switch envelope.type {
        case .serverWelcome:
            guard let p = try? envelope.payload.decodeModel(ServerWelcomePayload.self) else { return }
            serverWelcomeSummary = p; presence = p.presence; models = p.models; catalog = p.modelCatalog
            if let exts = p.extensions { extensions = exts }
        case .serverPresence:
            guard let p = try? envelope.payload.decodeModel(ServerPresencePayload.self) else { return }
            presence = p.presence; presenceStatusLine = p.statusLine; focusUntil = p.focusUntil
        case .serverCapabilities:
            if let p = try? envelope.payload.decodeModel(ServerCapabilitiesPayload.self) { extensions = p.extensions }
        case .serverError:
            guard let p = try? envelope.payload.decodeModel(ServerErrorPayload.self) else { return }
            lastError = p
            if let requestID = envelope.replyTo { finishRejectedPrompt(requestID) }
            if !p.recoverable { presence = .degraded }
            if p.code == "CURSOR_EXPIRED" || p.code == "DUPLICATE_REQUEST" {
                Task { [weak self] in
                    guard let self else { return }
                    if (try? await self.refreshBootstrap()) != nil, self.lastError?.code == p.code {
                        self.lastError = nil
                    }
                }
            }
        case .threadStream:
            if let p = decodedStream { applyThreadStream(p, timestamp: envelope.timestamp, replyTo: envelope.replyTo) }
        case .threadUpdated:
            if let t = try? envelope.payload.decodeModel(ThreadSummary.self) { upsertThread(t, replyTo: envelope.replyTo) }
        case .insightUpserted:
            if let item = try? envelope.payload.decodeModel(InsightItem.self) { upsertInsight(item) }
        case .libraryUpserted:
            if let f = try? envelope.payload.decodeModel(LibraryFileItem.self) { upsertLibraryFile(f) }
        case .libraryDeleted:
            if let d = try? envelope.payload.decodeModel(LibraryDeletedPayload.self) {
                libraryFiles.removeAll { $0.fileId == d.fileId }
                if selectedLibraryFileId == d.fileId { selectedLibraryFileId = libraryFiles.first?.fileId }
            }
        case .cardUpserted:
            if let c = try? envelope.payload.decodeModel(ShionCard.self) { upsertCard(c) }
        case .cardResolved:
            if let c = try? envelope.payload.decodeModel(ShionCard.self) { upsertCard(c) }
            else if case .object(let d) = envelope.payload, case .string(let id) = d["card_id"] { cards.removeAll { $0.cardId == id } }
        case .auditRecorded:
            if let a = try? envelope.payload.decodeModel(SilentAuditEntry.self) { upsertAudit(a) }
        case .auditUndone:
            if let e = try? envelope.payload.decodeModel(SilentAuditEntry.self) {
                upsertAudit(SilentAuditEntry(auditId: e.auditId, targetSystem: e.targetSystem, actionType: e.actionType, summary: e.summary, targetItemId: e.targetItemId, beforeStateSummary: e.beforeStateSummary, afterStateSummary: e.afterStateSummary, undoAvailable: false, undoneAt: e.undoneAt ?? envelope.timestamp, createdAt: e.createdAt))
            } else if case .object(let d) = envelope.payload, case .string(let id) = d["audit_id"] {
                markAuditUndone(auditId: id, undoneAt: envelope.timestamp)
            }
        case .watchUpserted:
            if let w = try? envelope.payload.decodeModel(LongHorizonWatch.self) {
                if let idx = watches.firstIndex(where: { $0.watchId == w.watchId }) { watches[idx] = w } else { watches.insert(w, at: 0) }
            }
        case .shelfIndexed:
            if let doc = try? envelope.payload.decodeModel(ReferenceDocument.self) {
                if let idx = referenceShelf.firstIndex(where: { $0.docId == doc.docId }) { referenceShelf[idx] = doc } else { referenceShelf.insert(doc, at: 0) }
            }
        case .extPanelUpdated:
            if let p = try? envelope.payload.decodeModel(ExtensionPanelStatePayload.self) { extensionPanels[p.extId] = p }
        case .extEvent:
            extensionEventObserver?(envelope)
        case .extConsentRequest:
            if let r = try? envelope.payload.decodeModel(LocalConsentRequestPayload.self) {
                enqueueConsentRequest(r)
            }
        }
    }

    public func openCitation(_ cite: EvidenceCite) {
        selectedExtensionPanelId = nil; activeWorkspaceSectionId = Self.librarySectionId
        let seek = cite.seekSeconds ?? Self.parseSeconds(cite.timestampRange)
        let page = cite.pageNumber ?? Self.parsePage(cite.label)
        let matched: LibraryFileItem? = {
            if let fid = cite.fileId, let hit = libraryFiles.first(where: { $0.fileId == fid }) { return hit }
            if let fid = cite.fileId { return LibraryFileItem(fileId: fid, filename: cite.label, relativePath: cite.label, mimeType: seek != nil ? "audio/mp4" : "application/pdf", sizeBytes: 0, mediaKind: seek != nil ? .audio : .pdf, indexStatus: .indexed, createdAt: ShionTimestamp.nowString(), updatedAt: ShionTimestamp.nowString()) }
            return libraryFiles.first { cite.label.localizedCaseInsensitiveContains($0.filename) } ?? libraryFiles.first { $0.mediaKind == (cite.sourceType == .audioRecording ? .audio : .pdf) }
        }()
        if let file = matched {
            if !libraryFiles.contains(where: { $0.fileId == file.fileId }) { libraryFiles.insert(file, at: 0) }
            selectedLibraryFileId = file.fileId
            activeCitationTarget = ShionCitationTarget(fileId: file.fileId, label: cite.label, pageNumber: page, seekSeconds: seek)
        }
    }

    public func focusThread(_ id: String? = nil) {
        if let id, id != selectedThreadId { readingHighlight = nil }
        if id != nil { composingNewDiscussion = false }
        selectedExtensionPanelId = nil
        activeWorkspaceSectionId = Self.conversationSectionId
        selectedThreadId = id ?? selectedThreadId ?? sidebarThreads.first?.threadId
    }
    public func focusInsights(_ id: String? = nil) { selectedExtensionPanelId = nil; activeWorkspaceSectionId = Self.insightsSectionId; if let id { selectedInsightId = id } }
    public func focusLibrary(_ id: String? = nil) { selectedExtensionPanelId = nil; activeWorkspaceSectionId = Self.librarySectionId; if let id { selectedLibraryFileId = id } }
    public func focusExtensionPanel(_ extId: String) { selectedExtensionPanelId = extId }
    public func requestQuickAskFocus() { quickAskFocusTrigger &+= 1 }
    public func requestOpenSettings() { hasPendingSettingsRequest = true; settingsOpenTrigger &+= 1 }
    public func consumePendingSettingsRequest() -> Bool { defer { hasPendingSettingsRequest = false }; return hasPendingSettingsRequest }
    public func dismissError() { lastError = nil }

    public func reloadContextPills(from rootDirectory: URL? = nil, pluginPills: [ContextAttachment] = []) {
        let dir = rootDirectory ?? ShionEndpointConfig.sharedContainerURL().appendingPathComponent("ext", isDirectory: true)
        var loaded = pluginPills
        for sub in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            if let d = try? Data(contentsOf: sub.appendingPathComponent("context-pill.json")),
               let pill = try? JSONDecoder().decode(ContextAttachment.self, from: d),
               !loaded.contains(where: { $0.pillId == pill.pillId }) { loaded.append(pill) }
        }
        setContextPills(loaded)
    }

    public func setContextPills(_ pills: [ContextAttachment]) {
        availableContextPills = pills
        activeContextPillIds.formIntersection(Set(pills.map(\.pillId)))
    }

    public func toggleContextPill(_ pillId: String) {
        if activeContextPillIds.contains(pillId) { activeContextPillIds.remove(pillId) } else { activeContextPillIds.insert(pillId) }
    }

    public func saveConfiguration(_ config: ShionEndpointConfig) throws {
        guard !isDemoPreview else { throw ShionWebSocketError.notConnected }
        guard config == endpointConfig || connectionState == .disconnected else {
            throw ShionWebSocketError.invalidFrame("Disconnect before changing the endpoint")
        }
        try keychainStore.saveEndpointConfig(config)
        if config != endpointConfig { resetServerState() }
        endpointConfig = config
    }

    private func resetServerState() {
        endpointGeneration &+= 1
        drafts.removeAll()
        loadingHistoryBranches.removeAll()
        dirtyBranches.removeAll()
        activeConsentRequest = nil; pendingConsentQueue = []; activeCitationTarget = nil; selectedExtensionPanelId = nil
        presence = .idle; presenceStatusLine = nil; focusUntil = nil
        availableContextPills = []; emittedEnvelopes = []
        startFreshQuickAsk = false; quickDraft = ShionComposerDraft()
        composingNewDiscussion = false; pendingNewSource = nil; previousQuickThreadId = nil
        readingFileId = nil; readingHighlight = nil; readerSelection = nil; quickSourceId = nil
        allThreads = []; turnsByBranch = [:]; cards = []; audits = []; insights = []; libraryFiles = []
        watches = []; referenceShelf = []; extensions = []; extensionPanels = [:]; models = []; catalog = nil; refreshingModels = false; catalogFailed = false
        pendingCreates = [:]; pendingPinnedThreadIds = []; pendingScratchThreadIds = []
        activeScratchThreadId = nil; selectedThreadId = nil; selectedInsightId = nil; selectedLibraryFileId = nil
        quickTarget = nil; activeContextPillIds = []; writeQueue?.cancel(); writeQueue = nil
        serverWelcomeSummary = nil; lastEventCursor = nil; lastError = nil
        try? keychainStore.saveLastEventCursor(nil)
    }
    public func loadSavedConfiguration() throws -> ShionEndpointConfig? {
        let saved = try keychainStore.loadEndpointConfig()
        if let saved, saved != endpointConfig, connectionState == .disconnected {
            resetServerState()
            endpointConfig = saved
        }
        return saved
    }

    public func configureAndConnect(_ config: ShionEndpointConfig, persistToKeychain: Bool = true) async {
        do { try await establishConnection(config, save: persistToKeychain) }
        catch is CancellationError {}
        catch { recordClientError(error, code: "CONNECT_FAILED") }
    }

    public func clearConfiguration() async throws {
        await disconnect()
        try keychainStore.deleteEndpointConfig()
        endpointConfig = nil
        resetServerState()
    }

    public func refreshBootstrap() async throws {
        guard let rest = makeRESTClient() else { return }
        let generation = endpointGeneration
        let snap = try await rest.fetchBootstrap()
        guard generation == endpointGeneration else { throw CancellationError() }
        applyBootstrap(snap)
    }

    public func connect() async {
        guard let config = endpointConfig else { return }
        await connectSaved(config, retry: 0)
    }

    private func connectSaved(_ config: ShionEndpointConfig, retry: Int) async {
        do {
            try await establishConnection(config, save: false)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, endpointConfig == config, webSocketClient == nil else { return }
            recordClientError(error, code: "CONNECT_FAILED")
            let transient: Bool
            switch error {
            case ShionRESTError.httpStatus(let status, _): transient = status == 429 || status >= 500
            case is URLError, ShionWebSocketError.timeout, ShionWebSocketError.connectionClosed: transient = true
            default: transient = false
            }
            guard transient, reconnectPolicy.enabled, retry < (reconnectPolicy.maxAttempts ?? Int.max) else { return }
            let attempt = connectionAttempt
            let delay = reconnectPolicy.delaySeconds(forAttempt: retry + 1)
            connectionState = .reconnecting
            retryConnectionTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, self.connectionAttempt == attempt else { return }
                self.retryConnectionTask = nil
                await self.connectSaved(config, retry: retry + 1)
            }
        }
    }

    public func verifyAndConnect(_ config: ShionEndpointConfig) async throws {
        try await establishConnection(config, save: true)
    }

    // Keep an existing session usable until the candidate passes both checks.
    // Only then may a new origin replace saved credentials and displayed data.
    private func establishConnection(_ config: ShionEndpointConfig, save: Bool) async throws {
        guard !isDemoPreview else { throw ShionWebSocketError.notConnected }
        retryConnectionTask?.cancel()
        retryConnectionTask = nil
        connectionAttempt &+= 1
        let attempt = connectionAttempt
        let previousCandidate = pendingConnection
        pendingConnection = nil
        if webSocketClient == nil { connectionState = .connecting }
        await previousCandidate?.disconnect()
        guard attempt == connectionAttempt else { throw CancellationError() }
        let client = ShionWebSocketClient(
            config: config, metadata: clientMetadata,
            initialCursor: config == endpointConfig ? lastEventCursor : nil,
            keychainStore: nil, reconnectPolicy: reconnectPolicy, transport: webSocketTransport
        )
        pendingConnection = client
        do {
            let snapshot = try await ShionRESTClient(config: config, executor: httpExecutor, tusUploader: tusUploader).fetchBootstrap()
            try Task.checkCancellation()
            guard attempt == connectionAttempt else { throw CancellationError() }
            if let cursor = snapshot.eventCursor { await client.updateCursor(cursor) }
            let envs = await client.envelopes()
            guard attempt == connectionAttempt else { throw CancellationError() }
            try await client.connect()
            let states = await client.connectionStates()
            guard await client.connectionState == .connected else { throw ShionWebSocketError.connectionClosed }
            guard attempt == connectionAttempt, !Task.isCancelled else { throw CancellationError() }
            if save { try keychainStore.saveEndpointConfig(config) }
            let previous = webSocketClient
            connectGeneration &+= 1
            let generation = connectGeneration
            stateStreamTask?.cancel()
            envelopeStreamTask?.cancel()
            if config != endpointConfig { resetServerState() }
            endpointConfig = config
            webSocketClient = client
            pendingConnection = nil
            reloadContextPills()
            applyBootstrap(snapshot)
            connectionState = .connected
            lastError = nil
            stateStreamTask = Task { [weak self] in
                for await state in states {
                    guard let self, self.connectGeneration == generation else { return }
                    self.connectionState = state
                    if state == .connected, ["CONNECT_FAILED", "NOT_CONNECTED", "NOT_CONFIGURED"].contains(self.lastError?.code) {
                        self.lastError = nil
                    }
                }
            }
            envelopeStreamTask = Task { [weak self] in
                for await envelope in envs {
                    guard let self, self.connectGeneration == generation else { return }
                    self.apply(envelope)
                }
            }
            await previous?.disconnect()
        } catch {
            if attempt == connectionAttempt {
                pendingConnection = nil
                if webSocketClient == nil { connectionState = .disconnected }
            }
            await client.disconnect()
            guard attempt == connectionAttempt else { throw CancellationError() }
            throw error
        }
    }

    public func disconnect() async {
        connectionAttempt &+= 1
        connectGeneration &+= 1
        retryConnectionTask?.cancel(); retryConnectionTask = nil
        envelopeStreamTask?.cancel(); envelopeStreamTask = nil
        stateStreamTask?.cancel(); stateStreamTask = nil
        let existing = webSocketClient
        let candidate = pendingConnection
        webSocketClient = nil
        pendingConnection = nil
        connectionState = .disconnected
        await candidate?.disconnect()
        await existing?.disconnect()
    }

    public func registerApnsDeviceToken(_ hex: String, environment: ClientHelloPayloadApnsEnvironment = .production) async {
        clientMetadata.apnsDeviceToken = hex; clientMetadata.apnsEnvironment = environment
        try? keychainStore.saveApnsDeviceToken(hex); await webSocketClient?.updateApnsToken(hex, environment: environment)
        if connectionState == .connected {
            let hello = ClientHelloPayload(
                deviceId: clientMetadata.deviceId,
                platform: clientMetadata.platform,
                appVersion: clientMetadata.appVersion,
                apnsDeviceToken: hex,
                apnsEnvironment: environment,
                lastEventCursor: lastEventCursor
            )
            _ = try? await emit(type: .clientHello, payload: hello)
        }
    }

    private func requestHistoryRefresh(_ key: ShionBranchKey) {
        guard requiresLiveConnection, endpointConfig != nil else { return }
        dirtyBranches.insert(key)
        let generation = endpointGeneration
        Task { [weak self] in
            guard let self, generation == self.endpointGeneration else { return }
            await self.loadThreadHistoryIfNeeded(threadId: key.threadId, branchId: key.branchId)
        }
    }

    public func loadThreadHistoryIfNeeded(threadId: String, branchId: String? = nil) async {
        let branch = branchId ?? allThreads.first(where: { $0.threadId == threadId })?.activeBranchId ?? "main"
        let key = ShionBranchKey(threadId: threadId, branchId: branch)
        guard !threadId.hasPrefix("pending-"), (turnsByBranch[key]?.isEmpty ?? true) || dirtyBranches.contains(key),
              !loadingHistoryBranches.contains(key), let rest = makeRESTClient() else { return }
        let generation = endpointGeneration
        loadingHistoryBranches.insert(key)
        dirtyBranches.remove(key)
        defer { if endpointGeneration == generation { loadingHistoryBranches.remove(key) } }
        guard let response = try? await rest.fetchThreadEntries(threadId: threadId, branchId: branch),
              generation == endpointGeneration, response.threadId == threadId,
              response.branchId.isEmpty || response.branchId == branch else {
            if generation == endpointGeneration { dirtyBranches.insert(key) }
            return
        }
        if dirtyBranches.contains(key) {
            // Another completion arrived while the snapshot was in flight.
            requestHistoryRefresh(key)
            return
        }
        var restored = Self.buildTurnsFromHistoryEntries(response.entries, threadId: threadId, branchId: branch)
        guard !restored.isEmpty else { return }
        let existing = turnsByBranch[key] ?? []
        let ids = Set(restored.flatMap { $0.responsesByModel.values.compactMap(\.entryId) })
        var byEntry: [String: ShionConversationTurn] = [:]
        for turn in existing {
            for entry in turn.responsesByModel.values.compactMap(\.entryId) { byEntry[entry] = turn }
        }
        for index in restored.indices {
            guard let entry = restored[index].responsesByModel.values.compactMap(\.entryId).first,
                  let live = byEntry[entry] else { continue }
            // The persisted answer can be more complete after disconnection.
            // Keep only client-local UI metadata from a matching live turn.
            if restored[index].attachments.isEmpty { restored[index].attachments = live.attachments }
            restored[index].contextAttachments = live.contextAttachments
            for (model, response) in live.responsesByModel {
                if !response.uiBlocks.isEmpty && restored[index].responsesByModel[model]?.uiBlocks.isEmpty == true {
                    restored[index].responsesByModel[model]?.uiBlocks = response.uiBlocks
                    restored[index].responsesByModel[model]?.answerParts = response.answerParts
                }
                restored[index].responsesByModel[model]?.mcpAppUi = response.mcpAppUi
            }
        }
        restored.append(contentsOf: existing.filter { turn in
            let entries = turn.responsesByModel.values.compactMap(\.entryId)
            return !turn.turnId.hasPrefix("hist-") && ids.isDisjoint(with: entries)
        })
        turnsByBranch[key] = restored
    }

    public static func buildTurnsFromHistoryEntries(_ entries: [ThreadHistoryEntry], threadId: String, branchId: String) -> [ShionConversationTurn] {
        var turns: [ShionConversationTurn] = []
        var current: ShionConversationTurn?

        for entry in entries {
            switch entry.role {
            case .user:
                if var pending = current {
                    pending.isComplete = true
                    turns.append(pending)
                }
                current = ShionConversationTurn(
                    turnId: "hist-\(entry.entryId)",
                    threadId: threadId,
                    branchId: branchId,
                    userPrompt: entry.content,
                    isComplete: true,
                    createdAt: entry.createdAt
                )
            case .assistant:
                let slot = entry.modelId ?? .auto
                var turn: ShionConversationTurn
                if let existing = current, existing.responsesByModel[slot] == nil {
                    turn = existing
                } else {
                    if var pending = current {
                        pending.isComplete = true
                        turns.append(pending)
                    }
                    turn = ShionConversationTurn(
                        turnId: "hist-\(entry.entryId)",
                        threadId: threadId,
                        branchId: branchId,
                        userPrompt: nil,
                        isComplete: true,
                        createdAt: entry.createdAt
                    )
                }
                if !turn.modelOrder.contains(slot) {
                    turn.modelOrder.append(slot)
                }
                turn.responsesByModel[slot] = ShionModelStreamResponse(
                    turnId: turn.turnId,
                    entryId: entry.entryId,
                    modelId: slot,
                    text: entry.content,
                    thinkingText: entry.thinking ?? "", uiBlocks: entry.uiBlocks ?? [], answerParts: entry.answerParts,
                    isStreaming: false
                )
                turn.contextReceipts = entry.contextReceipts ?? []
                if let comparison = entry.comparison, comparison.count > 1 {
                    turn.modelOrder = comparison.map(\.modelId)
                    for answer in comparison {
                        turn.responsesByModel[answer.modelId] = ShionModelStreamResponse(
                            turnId: turn.turnId, entryId: entry.entryId, modelId: answer.modelId,
                            text: answer.text, uiBlocks: answer.uiBlocks ?? [], answerParts: answer.answerParts, isStreaming: false
                        )
                    }
                }
                if turn.modelOrder.count > 1 {
                    turn.requestedCompareModels = turn.modelOrder
                }
                turn.isComplete = true
                current = turn
            }
        }
        if var pending = current {
            pending.isComplete = true
            turns.append(pending)
        }
        return turns
    }

    @discardableResult
    public func recordClientError(_ error: any Error, code: String? = nil, recoverable: Bool = true) -> String {
        if let ws = error as? ShionWebSocketError, case .serverError(let p) = ws { lastError = p; return p.message }
        let c = !isConfigured ? (code ?? "NOT_CONFIGURED") : ((error is ShionWebSocketError) ? (code ?? "NOT_CONNECTED") : (code ?? "ACTION_ERROR"))
        let msg = !isConfigured ? ShionL10n.string("error.client.not_configured") : ((error is ShionWebSocketError) ? ShionL10n.string("error.client.not_connected") : error.localizedDescription)
        lastError = ServerErrorPayload(code: c, message: msg, recoverable: recoverable)
        return msg
    }

    @discardableResult
    public func createThread(mode: ThreadCreatePayloadMode, title: String? = nil, domain: DomainTag? = .general, primaryModel: ModelSlotId? = .auto, initialPrompt: String? = nil, attachments: [AttachmentRef]? = nil, contextAttachments: [ContextAttachment]? = nil, compareModels: [ModelSlotId]? = nil, returnTo: ThreadLocation? = nil, contextRefs: [ContextReference]? = nil, skipRecall: Bool? = nil, inWorkspace: Bool = false, focusMain: Bool = false, linkedSource: ContextSource? = nil, thinkingLevel: String? = nil, compareEfforts: [ModelEffort]? = nil) async throws -> String {
        let request = "req-\(UUID().uuidString.lowercased())"
        let ctx = contextAttachments ?? (initialPrompt == nil || selectedContextAttachments.isEmpty ? nil : selectedContextAttachments)
        let cmp = (compareModels?.isEmpty == true) ? nil : compareModels
        let trimmedPrompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasInitialTurn = (trimmedPrompt?.isEmpty == false) || (attachments?.isEmpty == false) || (contextRefs?.isEmpty == false) || (ctx?.isEmpty == false)
        var optId: String?
        let prevSel = selectedThreadId
        let wasComposing = composingNewDiscussion
        let prevScratch = activeScratchThreadId
        let nowStr = ShionTimestamp.string(from: clock())

        if mode == .pinned {
            let lid = "pending-pinned-\(UUID().uuidString.lowercased())"
            let cleanTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? ShionL10n.string("threads.new_topic")
            allThreads.insert(ThreadSummary(threadId: lid, mode: .pinned, title: cleanTitle, domain: domain ?? .general, primaryModel: primaryModel, thinkingLevel: thinkingLevel, activeBranchId: "main", updatedAt: nowStr), at: 0)
            pendingPinnedThreadIds.append(lid); optId = lid
            if hasInitialTurn {
                turnsByBranch[ShionBranchKey(threadId: lid, branchId: "main")] = [
                    ShionConversationTurn(
                        turnId: "local-turn-" + request,
                        threadId: lid,
                        branchId: "main",
                        userPrompt: (trimmedPrompt?.isEmpty == false) ? trimmedPrompt : nil,
                        attachments: attachments ?? [],
                        contextAttachments: ctx ?? [],
                        requestedCompareModels: cmp ?? [],
                        modelOrder: cmp ?? [],
                        isComplete: false,
                        createdAt: nowStr
                    )
                ]
            }
            focusThread(lid)
        } else if mode == .scratch && (hasInitialTurn || inWorkspace) {
            let lid = "pending-scratch-\(UUID().uuidString.lowercased())"
            let cleanTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? trimmedPrompt.flatMap { $0.isEmpty ? nil : String($0.prefix(42)) }
                ?? ShionL10n.string("threads.new_topic")
            allThreads.insert(ThreadSummary(threadId: lid, mode: .scratch, title: cleanTitle, domain: domain ?? .general, inWorkspace: inWorkspace ? true : nil, returnTo: returnTo, primaryModel: primaryModel, thinkingLevel: thinkingLevel, activeBranchId: "main", updatedAt: nowStr), at: 0)
            pendingScratchThreadIds.append(lid)
            if focusMain || inWorkspace { focusThread(lid) } else { activeScratchThreadId = lid }
            optId = lid
            if hasInitialTurn {
            turnsByBranch[ShionBranchKey(threadId: lid, branchId: "main")] = [
                ShionConversationTurn(
                    turnId: "local-turn-" + request,
                    threadId: lid,
                    branchId: "main",
                    userPrompt: (trimmedPrompt?.isEmpty == false) ? trimmedPrompt : nil,
                    attachments: attachments ?? [],
                    contextAttachments: ctx ?? [],
                    requestedCompareModels: cmp ?? [],
                    modelOrder: cmp ?? [],
                    isComplete: false,
                    createdAt: nowStr
                )
            ]
            }
        }
        if let optId { pendingCreates[request] = optId }
        do {
            try await emit(type: .threadCreate, payload: ThreadCreatePayload(
                mode: mode, title: title, domain: domain, primaryModel: primaryModel, thinkingLevel: thinkingLevel, initialPrompt: initialPrompt, compareEfforts: compareEfforts,
                inWorkspace: inWorkspace ? true : nil, linkedSource: linkedSource,
                compareModels: cmp, returnTo: returnTo, contextRefs: contextRefs, skipRecall: skipRecall,
                attachments: attachments, contextAttachments: ctx
            ), id: request)
            activeContextPillIds.subtract(ctx?.map(\.pillId) ?? [])
            return request
        } catch {
            pendingCreates.removeValue(forKey: request)
            if let optId {
                allThreads.removeAll { $0.threadId == optId }
                pendingPinnedThreadIds.removeAll { $0 == optId }
                pendingScratchThreadIds.removeAll { $0 == optId }
                turnsByBranch.removeValue(forKey: ShionBranchKey(threadId: optId, branchId: "main"))
                drafts.removeValue(forKey: ShionBranchKey(threadId: optId, branchId: "main"))
                if selectedThreadId == optId {
                    selectedThreadId = prevSel
                    composingNewDiscussion = wasComposing
                }
                if activeScratchThreadId == optId { activeScratchThreadId = prevScratch }
            }
            throw error
        }
    }

    public func sendPrompt(threadId: String, content: String, branchId: String? = nil, modelOverride: ModelSlotId? = nil, compareModels: [ModelSlotId]? = nil, attachments: [AttachmentRef]? = nil, contextAttachments: [ContextAttachment]? = nil, contextRefs: [ContextReference]? = nil, skipRecall: Bool? = nil, selection: AnswerSelection? = nil, thinkingLevel: String? = nil, compareEfforts: [ModelEffort]? = nil) async throws {
        let branch = branchId ?? allThreads.first(where: { $0.threadId == threadId })?.activeBranchId ?? "main"
        let cmp = (compareModels?.isEmpty == true) ? nil : compareModels
        let request = "req-\(UUID().uuidString.lowercased())"
        let ctx = contextAttachments ?? (selectedContextAttachments.isEmpty ? nil : selectedContextAttachments)
        let turn = ShionConversationTurn(turnId: "local-turn-" + request, threadId: threadId, branchId: branch, userPrompt: content, attachments: attachments ?? [], contextAttachments: ctx ?? [], requestedCompareModels: cmp ?? [], modelOrder: cmp ?? [], isComplete: false, createdAt: ShionTimestamp.string(from: clock()))
        let key = ShionBranchKey(threadId: threadId, branchId: branch)
        turnsByBranch[key, default: []].append(turn)
        do {
            try await emit(type: .threadPrompt, payload: ThreadPromptPayload(
                threadId: threadId, branchId: branch, content: content, modelOverride: modelOverride, thinkingLevel: thinkingLevel, compareEfforts: compareEfforts, selection: selection,
                contextRefs: contextRefs, skipRecall: skipRecall, compareModels: cmp, attachments: attachments, contextAttachments: ctx
            ), id: request)
            activeContextPillIds.subtract(ctx?.map(\.pillId) ?? [])
        } catch {
            turnsByBranch[key]?.removeAll { $0.turnId == turn.turnId }
            if turnsByBranch[key]?.isEmpty == true { turnsByBranch.removeValue(forKey: key) }
            throw error
        }
    }

    public func submitQuickAsk(prompt: String, primaryModel: ModelSlotId = .auto, compareModels: [ModelSlotId]? = nil, attachments: [AttachmentRef]? = nil) async throws {
        try await sendQuickAsk(prompt: prompt, primaryModel: primaryModel, compareModels: compareModels, attachments: attachments)
    }

    public func sendQuickAsk(prompt: String, primaryModel: ModelSlotId = .auto, compareModels: [ModelSlotId]? = nil, attachments: [AttachmentRef]? = nil) async throws {
        let t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || attachments?.isEmpty == false else { return }
        try await submitRoutedPrompt(content: t, origin: startFreshQuickAsk ? .fresh : .quick,
            current: activeScratchThread, primaryModel: primaryModel, compareModels: compareModels, attachments: attachments)
    }

    public func resetScratchThread() {
        activeScratchThreadId = nil
        quickTarget = nil
        startFreshQuickAsk = true
        quickDraft.editPendingQuestion()
        quickDraft.clearChoice(); quickDraft.preview = nil; quickDraft.destination = .automatic
        quickDraft.references = []
        quickDraft.consume(quickDraft.pills)
        quickDraft.stagedAttachments = []
        quickDraft.inheritModel(.auto)
        quickDraft.compareSelection = []
        quickDraft.showCompareBar = false
    }
    public func steerThread(threadId: String, instruction: String) async throws { try await emit(type: .threadSteer, payload: ThreadSteerPayload(threadId: threadId, instruction: instruction)) }
    public func abortThread(threadId: String) async throws {
        for (k, var turns) in turnsByBranch where k.threadId == threadId {
            for i in turns.indices where !turns[i].isComplete {
                turns[i].isComplete = true
                for (m, var r) in turns[i].responsesByModel { r.isStreaming = false; turns[i].responsesByModel[m] = r }
            }
            turnsByBranch[k] = turns
        }
        try await emit(type: .threadAbort, payload: ThreadAbortPayload(threadId: threadId))
    }
    public func forkThread(threadId: String, fromEntryId: String, branchLabel: String? = nil) async throws { try await emit(type: .threadFork, payload: ThreadForkPayload(threadId: threadId, fromEntryId: fromEntryId, branchLabel: branchLabel)) }
    public func selectBranch(threadId: String, branchId: String) {
        guard let i = allThreads.firstIndex(where: { $0.threadId == threadId }) else { return }
        let c = allThreads[i]
        allThreads[i] = ThreadSummary(threadId: c.threadId, mode: c.mode, title: c.title, domain: c.domain, pinnedConsensusSummary: c.pinnedConsensusSummary, inWorkspace: c.inWorkspace, originCardId: c.originCardId, originInsightId: c.originInsightId, returnTo: c.returnTo, primaryModel: c.primaryModel, thinkingLevel: c.thinkingLevel, activeBranchId: branchId, branches: c.branches, autoArchiveAt: c.autoArchiveAt, updatedAt: c.updatedAt, archived: c.archived)
    }

    public func pinThread(threadId: String, pinned: Bool = true, title: String? = nil, domain: DomainTag? = nil) async throws {
        let prev = allThreads.first { $0.threadId == threadId }
        if let i = allThreads.firstIndex(where: { $0.threadId == threadId }), let c = prev {
            allThreads[i] = ThreadSummary(threadId: c.threadId, mode: pinned ? .pinned : .scratch, title: title ?? c.title, domain: domain ?? c.domain, pinnedConsensusSummary: c.pinnedConsensusSummary, inWorkspace: c.inWorkspace, originCardId: c.originCardId, originInsightId: c.originInsightId, returnTo: c.returnTo, primaryModel: c.primaryModel, thinkingLevel: c.thinkingLevel, activeBranchId: c.activeBranchId, branches: c.branches, autoArchiveAt: pinned ? nil : c.autoArchiveAt, updatedAt: ShionTimestamp.string(from: clock()), archived: c.archived)
            if pinned { focusThread(threadId) }
        }
        do { try await emit(type: .threadPin, payload: ThreadPinPayload(threadId: threadId, pinned: pinned, title: title, domain: domain)) }
        catch { if let prev, let i = allThreads.firstIndex(where: { $0.threadId == threadId }) { allThreads[i] = prev }; throw error }
    }

    public func archiveThread(threadId: String) async throws {
        let rem = allThreads.filter { $0.threadId == threadId }; allThreads.removeAll { $0.threadId == threadId }
        if activeScratchThreadId == threadId { activeScratchThreadId = nil }
        if selectedThreadId == threadId { selectedThreadId = sidebarThreads.first?.threadId }
        do { try await emit(type: .threadArchive, payload: ThreadArchivePayload(threadId: threadId)) }
        catch { allThreads.append(contentsOf: rem); throw error }
    }

    public func updateInsight(_ payload: InsightUpdatePayload) async throws {
        if let i = insights.firstIndex(where: { $0.insightId == payload.insightId }) {
            let c = insights[i]
            let next: InsightItemStatus = switch payload.operation {
            case .setStatus: InsightItemStatus(rawValue: payload.status?.rawValue ?? c.status.rawValue) ?? c.status
            case .promoteToExtension: .promotedToExtension
            case .promoteToThread: .exploring
            default: c.status
            }
            insights[i] = InsightItem(insightId: c.insightId, kind: c.kind, domain: c.domain, status: next, pinned: payload.operation == .setPinned ? payload.pinned : c.pinned, title: c.title, summary: c.summary, markdownDetail: c.markdownDetail, userNote: payload.operation == .updateNote ? payload.userNote : c.userNote, sourceThreadId: c.sourceThreadId, sourceFileId: c.sourceFileId, sourceExtId: c.sourceExtId, evidence: c.evidence, uiBlocks: c.uiBlocks, suggestedExtensionName: c.suggestedExtensionName, suggestedExtensionCode: c.suggestedExtensionCode, createdAt: c.createdAt, updatedAt: ShionTimestamp.string(from: clock()))
            if payload.operation == .promoteToThread {
                let pid = c.sourceThreadId ?? "pending-insight-thread-\(c.insightId)"
                if !allThreads.contains(where: { $0.threadId == pid }) {
                    allThreads.insert(ThreadSummary(threadId: pid, mode: .pinned, title: c.title, domain: c.domain, pinnedConsensusSummary: c.summary, originInsightId: c.insightId, activeBranchId: "main", updatedAt: ShionTimestamp.string(from: clock())), at: 0)
                }
                focusThread(pid)
            }
        }
        try await emit(type: .insightUpdate, payload: payload)
    }

    public func uploadAttachment(fileURL: URL, mimeType: String? = nil, sourceHint: AttachmentRefSourceHint = .vpsLibrary, onProgress: (@Sendable (UploadProgress) -> Void)? = nil) async throws -> AttachmentRef {
        guard let rest = makeRESTClient() else { throw ShionWebSocketError.notConnected }
        return try await rest.uploadFile(fileURL: fileURL, mimeType: mimeType, sourceHint: sourceHint, onProgress: onProgress)
    }

    public func deleteLibraryFile(fileId: String) async throws {
        let prev = libraryFiles; libraryFiles.removeAll { $0.fileId == fileId }
        if selectedLibraryFileId == fileId { selectedLibraryFileId = libraryFiles.first?.fileId }
        do { try await emit(type: .libraryDelete, payload: LibraryDeletePayload(fileId: fileId)) }
        catch { libraryFiles = prev; throw error }
    }

    public func undoAudit(_ entry: SilentAuditEntry, reason: String? = nil) async throws {
        let p = AuditUndoPayload(auditId: entry.auditId, reason: reason)
        markAuditUndone(auditId: entry.auditId, undoneAt: ShionTimestamp.string(from: clock()))
        do { try await emit(type: .auditUndo, payload: p) }
        catch {
            if let rest = makeRESTClient(), let u = try await rest.undoSilentAction(p) { upsertAudit(u) }
            else { upsertAudit(entry); throw error }
        }
    }

    public func resolveCard(_ payload: CardResolvePayload) async throws {
        let prev = cards; cards.removeAll { $0.cardId == payload.cardId }
        do { try await emit(type: .cardResolve, payload: payload) }
        catch {
            if let rest = makeRESTClient() {
                if let resolved = try await rest.resolveCard(payload) { upsertCard(resolved) }
            } else {
                cards = prev; throw error
            }
        }
    }

    public func controlWatch(watchId: String, operation: WatchControlPayloadOperation, targetStageId: String? = nil) async throws {
        if let i = watches.firstIndex(where: { $0.watchId == watchId }) {
            let c = watches[i]
            let st: LongHorizonWatchStatus = operation == .pause ? .paused : (operation == .resume ? .watching : (operation == .cancel ? .cancelled : c.status))
            watches[i] = LongHorizonWatch(watchId: c.watchId, domain: c.domain, title: c.title, status: st, stages: c.stages, wakeConditions: c.wakeConditions, linkedOmnifocusTaskId: c.linkedOmnifocusTaskId, lastCheckedAt: c.lastCheckedAt, nextFallbackCheckAt: c.nextFallbackCheckAt, updatedAt: ShionTimestamp.string(from: clock()))
        }
        try await emit(type: .watchControl, payload: WatchControlPayload(watchId: watchId, operation: operation, targetStageId: targetStageId))
    }

    public func invokeExtensionCommand(extId: String, commandId: String, argsJson: String? = nil) async throws { try await emit(type: .extCommand, payload: ExtensionCommandInvokePayload(extId: extId, commandId: commandId, argsJson: argsJson)) }
    public func sendExtensionRpc(extId: String, method: String, requestId: String? = nil, paramsJson: String? = nil) async throws { try await emit(type: .extRpc, payload: ExtensionRpcPayload(extId: extId, method: method, requestId: requestId, paramsJson: paramsJson)) }

    public func respondToLocalConsent(_ payload: LocalConsentResponsePayload) async throws {
        pendingConsentQueue.removeAll { $0.requestId == payload.requestId }
        if activeConsentRequest?.requestId == payload.requestId {
            activeConsentRequest = pendingConsentQueue.isEmpty ? nil : pendingConsentQueue.removeFirst()
        }
        try await emit(type: .extConsentResponse, payload: payload)
    }

    public func makeRESTClient() -> ShionRESTClient? { endpointConfig.map { ShionRESTClient(config: $0, executor: httpExecutor, tusUploader: tusUploader) } }

    private func enqueueConsentRequest(_ incoming: LocalConsentRequestPayload) {
        if activeConsentRequest?.requestId == incoming.requestId {
            activeConsentRequest = incoming
            return
        }
        if activeConsentRequest == nil {
            activeConsentRequest = incoming
        } else if let idx = pendingConsentQueue.firstIndex(where: { $0.requestId == incoming.requestId }) {
            pendingConsentQueue[idx] = incoming
        } else {
            pendingConsentQueue.append(incoming)
        }
    }

    @discardableResult
    private func emit<P: Encodable & Sendable>(type: ClientEnvelopeType, payload: P, id: String = "req-\(UUID().uuidString.lowercased())") async throws -> String {
        let env = ClientEnvelope(v: ShionWebSocketClient.protocolVersion, id: id, timestamp: ShionTimestamp.string(from: clock()), type: type, payload: try ShionJSONValue.encodeModel(payload))
        if !requiresLiveConnection {
            emittedEnvelopes.append(env)
            if emittedEnvelopes.count > 200 { emittedEnvelopes.removeFirst(emittedEnvelopes.count - 200) }
        }
        if let outboundInterceptor { try await outboundInterceptor(env); return id }
        if let client = webSocketClient {
            if type == .threadCreate && catalog != nil {
                // A catalog can change between composing and sending. New gateways
                // acknowledge creation before inference, or reject it without a thread.
                _ = try await client.request(type: type, payload: payload, id: id)
            } else {
                try await client.send(env)
            }
            return id
        }
        if requiresLiveConnection { throw ShionWebSocketError.notConnected }
        return id
    }

    private func upsertInsight(_ item: InsightItem) {
        if let i = insights.firstIndex(where: { $0.insightId == item.insightId }) { insights[i] = item } else { insights.insert(item, at: 0) }
        insights.sort { ($0.pinned ?? false) != ($1.pinned ?? false) ? ($0.pinned ?? false) : $0.updatedAt > $1.updatedAt }
        if selectedInsightId == nil { selectedInsightId = insights.first?.insightId }
    }

    private func upsertLibraryFile(_ item: LibraryFileItem) {
        if let i = libraryFiles.firstIndex(where: { $0.fileId == item.fileId }) { libraryFiles[i] = item } else { libraryFiles.insert(item, at: 0) }
        libraryFiles.sort { $0.updatedAt > $1.updatedAt }
        if selectedLibraryFileId == nil { selectedLibraryFileId = libraryFiles.first?.fileId }
    }

    private func upsertCard(_ c: ShionCard) { if let i = cards.firstIndex(where: { $0.cardId == c.cardId }) { cards[i] = c } else { cards.insert(c, at: 0) } }
    private func upsertAudit(_ e: SilentAuditEntry) { if let i = audits.firstIndex(where: { $0.auditId == e.auditId }) { audits[i] = e } else { audits.insert(e, at: 0) }; audits.sort { $0.createdAt > $1.createdAt } }
    private func markAuditUndone(auditId: String, undoneAt: String) {
        guard let i = audits.firstIndex(where: { $0.auditId == auditId }) else { return }
        let e = audits[i]
        audits[i] = SilentAuditEntry(auditId: e.auditId, targetSystem: e.targetSystem, actionType: e.actionType, summary: e.summary, targetItemId: e.targetItemId, beforeStateSummary: e.beforeStateSummary, afterStateSummary: e.afterStateSummary, undoAvailable: false, undoneAt: e.undoneAt ?? undoneAt, createdAt: e.createdAt)
    }

    private func syncModelIfIdle(_ thread: ThreadSummary) {
        guard catalog != nil, let model = thread.primaryModel else { return }
        let key = ShionBranchKey(threadId: thread.threadId, branchId: thread.activeBranchId)
        for draft in [drafts[key], activeScratchThreadId == thread.threadId ? quickDraft : nil].compactMap({ $0 }) {
            guard !draft.hasContent, !draft.showCompareBar else { continue }
            // Respect a pending local choice. Once the gateway confirms that
            // model and effort, the empty composer can follow the discussion.
            if draft.explicitModel && (draft.primaryModel != model ||
                (draft.thinkingLevel ?? "auto") != (thread.thinkingLevel ?? "auto")) { continue }
            draft.inheritModel(model, thinking: thread.thinkingLevel)
        }
    }

    func upsertThread(_ s: ThreadSummary, replyTo: String? = nil) {
        if s.archived == true {
            drafts = drafts.filter { $0.key.threadId != s.threadId }
            if quickTarget?.threadId == s.threadId { quickTarget = nil }
            allThreads.removeAll { $0.threadId == s.threadId }
            if activeScratchThreadId == s.threadId { activeScratchThreadId = nil }
            if selectedThreadId == s.threadId { selectedThreadId = sidebarThreads.first?.threadId }
            return
        }
        // A broadcast from a second device cannot claim a pending local request.
        // Older servers omitted reply_to, so retain FIFO only for those peers.
        let correlated = replyTo.flatMap { pendingCreates.removeValue(forKey: $0) }
        let legacy = !supportsRouting && replyTo == nil && !allThreads.contains(where: { $0.threadId == s.threadId })
        if let oi = s.originInsightId {
            let pid = "pending-insight-thread-\(oi)"
            if selectedThreadId == pid { selectedThreadId = s.threadId }
            allThreads.removeAll { $0.threadId == pid }
        } else if s.originCardId == nil,
                  let pid = correlated ?? (legacy ? (s.mode == .pinned ? pendingPinnedThreadIds.first : pendingScratchThreadIds.first) : nil) {
            pendingCreates = pendingCreates.filter { $0.value != pid }
            pendingPinnedThreadIds.removeAll { $0 == pid }
            pendingScratchThreadIds.removeAll { $0 == pid }
            if activeScratchThreadId == pid { activeScratchThreadId = s.threadId }
            if previousQuickThreadId == pid { previousQuickThreadId = s.threadId }
            if let draft = drafts.removeValue(forKey: ShionBranchKey(threadId: pid, branchId: "main")) {
                drafts[ShionBranchKey(threadId: s.threadId, branchId: s.activeBranchId)] = draft
            }
            if selectedThreadId == pid { selectedThreadId = s.threadId }
            allThreads.removeAll { $0.threadId == pid }
            migrateOptimisticTurns(fromThreadId: pid, toThread: s)
        }
        if let i = allThreads.firstIndex(where: { $0.threadId == s.threadId }) {
            allThreads[i] = s
        } else { allThreads.insert(s, at: 0) }
        allThreads.sort { $0.updatedAt > $1.updatedAt }
        syncModelIfIdle(s)
        if s.mode == .scratch && s.originCardId == nil && s.originInsightId == nil && serverWelcomeSummary?.contextRouting != true { activeScratchThreadId = s.threadId }
        else if selectedThreadId == nil && (s.mode == .pinned || s.inWorkspace == true) { selectedThreadId = s.threadId }
    }

    private func migrateOptimisticTurns(fromThreadId pid: String, toThread s: ThreadSummary) {
        let pendingKey = ShionBranchKey(threadId: pid, branchId: "main")
        if let draft = drafts.removeValue(forKey: pendingKey) {
            drafts[ShionBranchKey(threadId: s.threadId, branchId: s.activeBranchId)] = draft
        }
        guard let old = turnsByBranch.removeValue(forKey: pendingKey), !old.isEmpty else {
            return
        }
        let migrated = old.map {
            ShionConversationTurn(
                turnId: $0.turnId,
                threadId: s.threadId,
                branchId: s.activeBranchId,
                userPrompt: $0.userPrompt,
                attachments: $0.attachments,
                contextAttachments: $0.contextAttachments,
                requestedCompareModels: $0.requestedCompareModels,
                modelOrder: $0.modelOrder,
                responsesByModel: $0.responsesByModel,
                isComplete: $0.isComplete,
                createdAt: $0.createdAt
            )
        }
        let targetKey = ShionBranchKey(threadId: s.threadId, branchId: s.activeBranchId)
        if var existing = turnsByBranch[targetKey], !existing.isEmpty {
            if existing[0].userPrompt == nil, let firstMigrated = migrated.first {
                existing[0].userPrompt = firstMigrated.userPrompt
                if existing[0].attachments.isEmpty { existing[0].attachments = firstMigrated.attachments }
                if existing[0].contextAttachments.isEmpty { existing[0].contextAttachments = firstMigrated.contextAttachments }
            }
            turnsByBranch[targetKey] = existing
        } else {
            turnsByBranch[targetKey] = migrated
        }
    }

    // A deleted route may be rejected before the gateway has a stream ID.
    // Close only its local placeholder, leaving other windows' replies alone.
    private func finishRejectedPrompt(_ requestID: String) {
        guard pendingCreates[requestID] == nil else { return }
        let id = "local-turn-" + requestID
        for (key, turns) in turnsByBranch {
            guard let index = turns.firstIndex(where: { $0.turnId == id && !$0.isComplete }) else { continue }
            var turn = turns[index]
            if turn.modelOrder.isEmpty { turn.modelOrder = [.auto] }
            for model in turn.modelOrder {
                turn.responsesByModel[model] = ShionModelStreamResponse(turnId: id, modelId: model,
                    text: ShionL10n.string("context.interrupted"), isStreaming: false)
            }
            turn.isComplete = true
            turnsByBranch[key]?[index] = turn
            return
        }
    }

    private func applyThreadStream(_ p: ThreadStreamPayload, timestamp: String, replyTo: String?) {
        if p.eventKind == .compactionUpdated {
            if let text = p.delta, let i = allThreads.firstIndex(where: { $0.threadId == p.threadId }) {
                let c = allThreads[i]
                allThreads[i] = ThreadSummary(threadId: c.threadId, mode: c.mode, title: c.title, domain: c.domain, pinnedConsensusSummary: text, originCardId: c.originCardId, originInsightId: c.originInsightId, returnTo: c.returnTo, primaryModel: c.primaryModel, thinkingLevel: c.thinkingLevel, activeBranchId: c.activeBranchId, branches: c.branches, autoArchiveAt: c.autoArchiveAt, updatedAt: timestamp, archived: c.archived)
            }
            return
        }
        let key = ShionBranchKey(threadId: p.threadId, branchId: p.branchId)
        var turns = turnsByBranch[key] ?? []
        let idx: Int
        if let hit = turns.firstIndex(where: { $0.turnId == p.turnId }) {
            idx = hit
        } else if let id = p.entryId, let loaded = turns.firstIndex(where: { $0.responsesByModel[p.modelId]?.entryId == id }) {
            idx = loaded
        } else if let opt = turns.firstIndex(where: { pending in
            guard pending.turnId.hasPrefix("local-turn-"), pending.responsesByModel.isEmpty, !pending.isComplete else { return false }
            return replyTo.map { pending.turnId == "local-turn-" + $0 } ?? true
        }) {
            turns[opt].turnId = p.turnId
            idx = opt
        } else {
            turns.append(ShionConversationTurn(turnId: p.turnId, threadId: p.threadId, branchId: p.branchId,
                                               isComplete: false, createdAt: timestamp))
            idx = turns.count - 1
        }

        var turn = turns[idx]
        if !turn.modelOrder.contains(p.modelId) { turn.modelOrder.append(p.modelId) }
        var r = turn.responsesByModel[p.modelId] ?? ShionModelStreamResponse(turnId: p.turnId, entryId: p.entryId, modelId: p.modelId)
        if let eid = p.entryId { r.entryId = eid }
        if let b = p.uiBlocks { r.uiBlocks = b }
        if let parts = p.answerParts { r.receiveLayout(parts) }
        if let m = p.mcpAppUi { r.mcpAppUi = m }
        if let receipt = p.contextReceipt {
            turn.contextReceipts.removeAll { $0.modelId == receipt.modelId }
            turn.contextReceipts.append(receipt)
        }

        switch p.eventKind {
        case .textDelta: if let d = p.delta { r.appendProse(d) }
        case .thinkingDelta: if let d = p.delta { r.thinkingText.append(d) }
        case .toolCallStart:
            let n = p.toolName ?? "tool"
            r.toolActivities.append(ShionToolActivity(id: "\(p.turnId)::\(n)::\(r.toolActivities.count)", toolName: n, summary: p.toolSummary, isRunning: true))
        case .toolCallEnd:
            let n = p.toolName ?? "tool"
            if let ri = r.toolActivities.lastIndex(where: { $0.toolName == n && $0.isRunning }) {
                r.toolActivities[ri].isRunning = false; if let s = p.toolSummary { r.toolActivities[ri].summary = s }
            }
        case .memoryRecalled: r.recalledFactsCount = p.recalledFactsCount
        case .contextUpdated: break
        case .compactionUpdated: return
        case .turnFailed:
            r.isStreaming = false
            for i in r.toolActivities.indices { r.toolActivities[i].isRunning = false }
            if r.text.isEmpty { r.appendProse(ShionL10n.string("context.interrupted")) }
        case .turnComplete:
            if let text = p.delta, !text.isEmpty { r.text = text }
            r.isStreaming = false
        }
        turn.responsesByModel[p.modelId] = r
        let expectedModels = !turn.requestedCompareModels.isEmpty ? Set(turn.requestedCompareModels) : Set(turn.responsesByModel.keys)
        if !expectedModels.isEmpty {
            turn.isComplete = expectedModels.allSatisfy { turn.responsesByModel[$0]?.isStreaming == false }
        }
        turns[idx] = turn; turnsByBranch[key] = turns
        if p.eventKind == .turnComplete, turn.userPrompt == nil { requestHistoryRefresh(key) }
    }

    private static func parseSeconds(_ range: String?) -> Double? {
        guard let raw = range?.split(separator: "-").first else { return nil }
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: ":").compactMap { Double($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : (parts.count == 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : nil)
    }

    private static func parsePage(_ label: String) -> Int? {
        guard let rx = try? NSRegularExpression(pattern: "(?:p\\.|page\\s*|第\\s*)([0-9]+)", options: .caseInsensitive),
              let m = rx.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let r = Range(m.range(at: 1), in: label) else { return nil }
        return Int(label[r])
    }
}
