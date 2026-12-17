import Foundation
import Observation
import ShionProtocol

/// Composite key identifying a specific `pi` branch within a conversation `Thread`.
public struct ShionBranchKey: Hashable, Codable, Sendable {
    public let threadId: String
    public let branchId: String

    public init(threadId: String, branchId: String) {
        self.threadId = threadId
        self.branchId = branchId
    }
}

/// Live tool invocation status streamed within a model turn response.
public struct ShionToolActivity: Identifiable, Sendable, Equatable {
    public let id: String
    public let toolName: String
    public var summary: String?
    public var isRunning: Bool

    public init(id: String, toolName: String, summary: String? = nil, isRunning: Bool) {
        self.id = id
        self.toolName = toolName
        self.summary = summary
        self.isRunning = isRunning
    }
}

/// Per-model streaming output within a turn. Supports single-model turns and parallel `compareModels` multi-model turns.
public struct ShionModelStreamResponse: Identifiable, Sendable, Equatable {
    public var id: String { "\(turnId)::\(modelId.rawValue)" }
    public let turnId: String
    public var entryId: String?
    public let modelId: ModelSlotId
    public var text: String
    public var thinkingText: String
    public var toolActivities: [ShionToolActivity]
    public var recalledFactsCount: Int?
    public var isStreaming: Bool

    public init(
        turnId: String,
        entryId: String? = nil,
        modelId: ModelSlotId,
        text: String = "",
        thinkingText: String = "",
        toolActivities: [ShionToolActivity] = [],
        recalledFactsCount: Int? = nil,
        isStreaming: Bool = true
    ) {
        self.turnId = turnId
        self.entryId = entryId
        self.modelId = modelId
        self.text = text
        self.thinkingText = thinkingText
        self.toolActivities = toolActivities
        self.recalledFactsCount = recalledFactsCount
        self.isStreaming = isStreaming
    }
}

/// Represents a user prompt and one or more model responses (for `compareModels` side-by-side synthesis) on a thread branch.
public struct ShionConversationTurn: Identifiable, Sendable, Equatable {
    public var id: String { turnId }
    public var turnId: String
    public let threadId: String
    public let branchId: String
    public var userPrompt: String?
    public var attachments: [AttachmentRef]
    public var requestedCompareModels: [ModelSlotId]
    public var modelOrder: [ModelSlotId]
    public var responsesByModel: [ModelSlotId: ShionModelStreamResponse]
    public var isComplete: Bool
    public let createdAt: String

    public init(
        turnId: String,
        threadId: String,
        branchId: String,
        userPrompt: String? = nil,
        attachments: [AttachmentRef] = [],
        requestedCompareModels: [ModelSlotId] = [],
        modelOrder: [ModelSlotId] = [],
        responsesByModel: [ModelSlotId: ShionModelStreamResponse] = [:],
        isComplete: Bool = false,
        createdAt: String = ShionTimestamp.nowString()
    ) {
        self.turnId = turnId
        self.threadId = threadId
        self.branchId = branchId
        self.userPrompt = userPrompt
        self.attachments = attachments
        self.requestedCompareModels = requestedCompareModels
        self.modelOrder = modelOrder
        self.responsesByModel = responsesByModel
        self.isComplete = isComplete
        self.createdAt = createdAt
    }

    /// Deterministically ordered model responses for single-column or side-by-side multi-model rendering.
    public var orderedResponses: [ShionModelStreamResponse] {
        modelOrder.compactMap { responsesByModel[$0] }
    }

    public var primaryResponse: ShionModelStreamResponse? {
        orderedResponses.first
    }

    public var isMultiModelComparison: Bool {
        requestedCompareModels.count > 1 || responsesByModel.count > 1
    }
}

/// Primary `@MainActor @Observable` reactive state store driving all macOS and iOS SwiftUI views.
/// Deterministically reduces every `ServerEnvelope` via `apply(_:)` and emits typed `ClientEnvelope` commands.
@MainActor
@Observable
public final class ShionStore {
    /// Default 12-hour (`43,200s`) inactivity threshold after which `scratch` threads auto-hide.
    public nonisolated static let defaultScratchAutoHideSeconds: TimeInterval = 12 * 60 * 60
    private nonisolated static let maxRecordedOutboundEnvelopes = 200

    // MARK: - Observable State

    public private(set) var connectionState: ShionConnectionState = .disconnected
    public private(set) var endpointConfig: ShionEndpointConfig?
    public private(set) var lastEventCursor: String?

    public private(set) var presence: ShionPresenceState = .idle
    public private(set) var presenceStatusLine: String?
    public private(set) var focusUntil: String?
    public private(set) var models: [ModelSlotStatus] = []
    public private(set) var serverWelcomeSummary: ServerWelcomePayload?
    public private(set) var lastError: ServerErrorPayload?

    /// Pending actionable cards sorted by priority (`timeSensitive` > `high` > `normal`) and creation time.
    public private(set) var pendingCards: [ShionCard] = []
    /// Recently resolved, snoozed, expired, or thread-upgraded cards.
    public private(set) var resolvedCards: [ShionCard] = []
    /// Tier-1 silent reversible audit log entries (newest first), supporting 1-click Undo.
    public private(set) var recentAudits: [SilentAuditEntry] = []

    /// Raw list of all known threads (both `pinned` and `scratch`). Use `threads` or `sidebarThreads` for filtered views.
    public private(set) var allThreads: [ThreadSummary] = []
    /// Active and historical long-horizon durable watches (`pi-durable` sagas).
    public private(set) var watches: [LongHorizonWatch] = []
    /// Explicitly uploaded Reference Shelf anchor documents (`Set-Diff Reconciler` inputs).
    public private(set) var referenceShelf: [ReferenceDocument] = []

    public nonisolated static let inboxCardsSectionId = "inbox_cards"
    public nonisolated static let threadsSectionId = "threads"
    public nonisolated static let watchesAndShelfSectionId = "watches_and_shelf"

    /// Currently active top-level workspace section (`"inbox_cards"`, `"threads"`, or `"watches_and_shelf"`),
    /// shared across `ShionRootWorkspaceView`, `MenuBarExtra`, `QuickAskPanelController`, and card/thread transitions.
    public var activeWorkspaceSectionId: String = "inbox_cards"
    /// Currently focused pending card in `InboxCardsListColumnView` / `ShionRootWorkspaceView`.
    public var selectedCardId: String?
    /// Currently focused thread in `ThreadsWorkspaceView` (publicly mutable for SwiftUI `$store.selectedThreadId` bindings).
    public var selectedThreadId: String?
    /// Active `scratch` thread backing the `Option+Space` floating quick-ask panel.
    public var activeScratchThreadId: String?

    /// Monotonic focus counter bumped whenever `QuickAskPanelController.showPanel()` requests text field focus.
    public private(set) var quickAskFocusTrigger: Int = 0
    /// Monotonic counter bumped when a disconnected/unconfigured surface requests opening `ConnectionSettingsView`.
    public private(set) var settingsOpenTrigger: Int = 0
    /// Latched request flag consumed by `ShionRootWorkspaceView` on mount so closed-window -> Settings handoffs open immediately.
    public private(set) var hasPendingSettingsRequest: Bool = false
    /// When `true` (live non-demo app instances), outbound commands require an active connected transport (or REST fallback)
    /// rather than succeeding silently offline.
    public var requiresLiveConnection: Bool = false

    /// Live streaming & completed turns indexed by `ShionBranchKey(threadId, branchId)`.
    public private(set) var turnsByBranch: [ShionBranchKey: [ShionConversationTurn]] = [:]
    /// Outbound `ClientEnvelope` log (capped to recent commands; also used for deterministic unit testing).
    public private(set) var emittedEnvelopes: [ClientEnvelope] = []

    // MARK: - Non-Observed Dependencies

    @ObservationIgnored public let keychainStore: ShionKeychainStore
    @ObservationIgnored public var scratchAutoHideInterval: TimeInterval
    @ObservationIgnored public var clock: @Sendable () -> Date
    @ObservationIgnored public var outboundInterceptor: (@MainActor (ClientEnvelope) async throws -> Void)?

    @ObservationIgnored private var clientMetadata: ShionClientMetadata
    @ObservationIgnored private let reconnectPolicy: ShionReconnectPolicy
    @ObservationIgnored private let webSocketTransport: any ShionWebSocketTransport
    @ObservationIgnored private let httpExecutor: any ShionHTTPExecuting
    @ObservationIgnored private var webSocketClient: ShionWebSocketClient?
    @ObservationIgnored private var envelopeStreamTask: Task<Void, Never>?
    @ObservationIgnored private var stateStreamTask: Task<Void, Never>?
    @ObservationIgnored private var pendingScratchSeed: PendingScratchSeed?
    @ObservationIgnored private var pendingPinnedThreadIds: [String] = []

    private struct PendingScratchSeed: Sendable {
        let prompt: String
        let primaryModel: ModelSlotId
        let compareModels: [ModelSlotId]
        let attachments: [AttachmentRef]
    }

    // MARK: - Initialization

    public init(
        endpointConfig: ShionEndpointConfig? = nil,
        keychainStore: ShionKeychainStore = ShionKeychainStore(),
        clientMetadata: ShionClientMetadata? = nil,
        reconnectPolicy: ShionReconnectPolicy = ShionReconnectPolicy(),
        webSocketTransport: any ShionWebSocketTransport = URLSessionWebSocketTransport(),
        httpExecutor: any ShionHTTPExecuting = URLSessionHTTPExecutor(),
        scratchAutoHideInterval: TimeInterval = 12 * 60 * 60,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.keychainStore = keychainStore
        self.reconnectPolicy = reconnectPolicy
        self.webSocketTransport = webSocketTransport
        self.httpExecutor = httpExecutor
        self.scratchAutoHideInterval = scratchAutoHideInterval
        self.clock = clock

        let resolvedConfig = endpointConfig ?? (try? keychainStore.loadEndpointConfig())
        self.endpointConfig = resolvedConfig
        self.lastEventCursor = try? keychainStore.loadLastEventCursor()

        if let clientMetadata {
            self.clientMetadata = clientMetadata
        } else {
            let deviceId = (try? keychainStore.loadOrCreateDeviceId()) ?? "shion-\(UUID().uuidString.lowercased())"
            let apnsToken = try? keychainStore.loadApnsDeviceToken()
            self.clientMetadata = ShionClientMetadata(
                deviceId: deviceId,
                apnsDeviceToken: apnsToken
            )
        }
    }

    // MARK: - Derived Views & Computed Properties

    public var isConfigured: Bool {
        endpointConfig != nil
    }

    /// Count of pending cards (falls back to `serverWelcomeSummary.pendingCardCount` before initial card sync completes).
    public var pendingCardCount: Int {
        if !pendingCards.isEmpty {
            return pendingCards.count
        }
        return serverWelcomeSummary?.pendingCardCount ?? 0
    }

    /// High-priority `microAsk` cards (`high` or `timeSensitive`) surfaced inline at the top of `QuickAskFloatingView`.
    public var highPriorityMicroAsks: [ShionCard] {
        pendingCards.filter { card in
            card.kind == .microAsk && (card.priority == .high || card.priority == .timeSensitive)
        }
    }

    /// Pending `microAsk` cards prioritized for the floating quick-ask strip (urgent first, then normal).
    public var quickStripMicroAsks: [ShionCard] {
        pendingCards.filter { $0.kind == .microAsk }
    }

    /// Tier-1 silent audit entries currently eligible for 1-click Undo.
    public var undoableAudits: [SilentAuditEntry] {
        recentAudits.filter { $0.undoAvailable && $0.undoneAt == nil }
    }

    /// Threads excluding `scratch` threads inactive for more than 12 hours (or past `autoArchiveAt`).
    public var threads: [ThreadSummary] {
        let now = clock()
        return allThreads.filter { !isScratchThreadExpired($0, referenceDate: now) }
    }

    /// Strictly formal workspace sidebar threads: `pinned` threads and threads upgraded from a `ShionCard` (`originCardId != nil`),
    /// ensuring zero clutter from ephemeral `scratch` quick-asks.
    public var sidebarThreads: [ThreadSummary] {
        allThreads
            .filter { $0.mode == .pinned || $0.originCardId != nil }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Formal sidebar threads grouped by `DomainTag` for `ThreadsWorkspaceView`.
    public var sidebarThreadsByDomain: [DomainTag: [ThreadSummary]] {
        Dictionary(grouping: sidebarThreads, by: \.domain)
    }

    /// Non-expired `scratch` threads (< 12h old).
    public var recentScratchThreads: [ThreadSummary] {
        let now = clock()
        return allThreads
            .filter { $0.mode == .scratch && $0.originCardId == nil && !isScratchThreadExpired($0, referenceDate: now) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Currently selected thread in `ThreadsWorkspaceView`.
    public var selectedThread: ThreadSummary? {
        guard let selectedThreadId else { return sidebarThreads.first }
        return allThreads.first(where: { $0.threadId == selectedThreadId })
    }

    /// Currently active non-expired `scratch` thread for `QuickAskFloatingView`.
    public var activeScratchThread: ThreadSummary? {
        let now = clock()
        if let activeScratchThreadId,
           let match = allThreads.first(where: { $0.threadId == activeScratchThreadId }),
           !isScratchThreadExpired(match, referenceDate: now) {
            return match
        }
        return recentScratchThreads.first
    }

    /// Conversation turns for the active `scratch` thread in `QuickAskFloatingView`.
    public var activeScratchTurns: [ShionConversationTurn] {
        guard let scratch = activeScratchThread else { return [] }
        return turns(for: scratch.threadId, branchId: scratch.activeBranchId)
    }

    /// Active long-horizon watches (`watching`, `actionNeeded`, or `paused`).
    public var activeWatches: [LongHorizonWatch] {
        watches.filter {
            $0.status == .watching || $0.status == .actionNeeded || $0.status == .paused
        }
    }

    /// Evaluates whether a `scratch` thread has exceeded the 12-hour inactivity window or its explicit `autoArchiveAt`.
    public func isScratchThreadExpired(_ thread: ThreadSummary, referenceDate: Date? = nil) -> Bool {
        guard thread.mode == .scratch && thread.originCardId == nil else {
            return false
        }
        let now = referenceDate ?? clock()
        if let autoArchiveAt = thread.autoArchiveAt,
           let archiveDate = ShionTimestamp.date(from: autoArchiveAt),
           archiveDate <= now {
            return true
        }
        if let updatedDate = ShionTimestamp.date(from: thread.updatedAt),
           now.timeIntervalSince(updatedDate) >= scratchAutoHideInterval {
            return true
        }
        return false
    }

    /// Returns ordered conversation turns for a specific `threadId` and optional `branchId` (defaulting to the thread's `activeBranchId`).
    public func turns(for threadId: String, branchId: String? = nil) -> [ShionConversationTurn] {
        let resolvedBranch = branchId
            ?? allThreads.first(where: { $0.threadId == threadId })?.activeBranchId
            ?? "main"
        return turnsByBranch[ShionBranchKey(threadId: threadId, branchId: resolvedBranch)] ?? []
    }

    /// Returns `true` when any turn on the thread branch is actively streaming tokens or tool calls.
    public func isThreadStreaming(_ threadId: String, branchId: String? = nil) -> Bool {
        turns(for: threadId, branchId: branchId).contains(where: { !$0.isComplete })
    }

    /// Returns available `ThreadBranchInfo` entries for `pi` fork switching.
    public func branches(for threadId: String) -> [ThreadBranchInfo] {
        guard let thread = allThreads.first(where: { $0.threadId == threadId }) else {
            return []
        }
        if let branches = thread.branches, !branches.isEmpty {
            return branches
        }
        return [
            ThreadBranchInfo(
                branchId: thread.activeBranchId,
                label: "main",
                headEntryId: "head"
            )
        ]
    }

    // MARK: - Deterministic ServerEnvelope Reducer

    /// Applies an inbound `ServerEnvelope` deterministically to observable store state.
    public func apply(_ envelope: ServerEnvelope) {
        if !envelope.cursor.isEmpty {
            lastEventCursor = envelope.cursor
            try? keychainStore.saveLastEventCursor(envelope.cursor)
        }

        switch envelope.type {
        case .serverWelcome:
            guard let payload = try? envelope.payload.decodeModel(ServerWelcomePayload.self) else { return }
            serverWelcomeSummary = payload
            presence = payload.presence
            models = payload.models

        case .serverPresence:
            guard let payload = try? envelope.payload.decodeModel(ServerPresencePayload.self) else { return }
            presence = payload.presence
            presenceStatusLine = payload.statusLine
            focusUntil = payload.focusUntil

        case .serverError:
            guard let payload = try? envelope.payload.decodeModel(ServerErrorPayload.self) else { return }
            lastError = payload
            if !payload.recoverable {
                presence = .degraded
            }

        case .threadStream:
            guard let payload = try? envelope.payload.decodeModel(ThreadStreamPayload.self) else { return }
            applyThreadStream(payload, timestamp: envelope.timestamp)

        case .threadUpdated:
            guard let summary = try? envelope.payload.decodeModel(ThreadSummary.self) else { return }
            upsertThread(summary)

        case .cardUpserted:
            guard let card = try? envelope.payload.decodeModel(ShionCard.self) else { return }
            upsertCard(card)

        case .cardResolved:
            if let card = try? envelope.payload.decodeModel(ShionCard.self) {
                let effectiveStatus: ShionCardStatus = (card.status == .pending) ? .resolved : card.status
                let normalized = ShionCard(
                    cardId: card.cardId,
                    piUiRequestId: card.piUiRequestId,
                    kind: card.kind,
                    domain: card.domain,
                    priority: card.priority,
                    status: effectiveStatus,
                    title: card.title,
                    summary: card.summary,
                    whyNow: card.whyNow,
                    options: card.options,
                    evidence: card.evidence,
                    markdownDetail: card.markdownDetail,
                    extensionManifest: card.extensionManifest,
                    extensionTestPassed: card.extensionTestPassed,
                    spawnedThreadId: card.spawnedThreadId,
                    dueBy: card.dueBy,
                    createdAt: card.createdAt
                )
                upsertCard(normalized)
            } else if case .object(let dict) = envelope.payload,
                      case .string(let cardId) = dict["card_id"] {
                let statusRaw: String? = {
                    if case .string(let s) = dict["status"] { return s }
                    return nil
                }()
                let spawnedThreadId: String? = {
                    if case .string(let s) = dict["spawned_thread_id"] { return s }
                    return nil
                }()
                let status = statusRaw.flatMap(ShionCardStatus.init(rawValue:)) ?? .resolved
                transitionLocalCardStatus(cardId: cardId, status: status, spawnedThreadId: spawnedThreadId)
            }

        case .auditRecorded:
            guard let entry = try? envelope.payload.decodeModel(SilentAuditEntry.self) else { return }
            upsertAudit(entry)

        case .auditUndone:
            if let entry = try? envelope.payload.decodeModel(SilentAuditEntry.self) {
                let normalized = SilentAuditEntry(
                    auditId: entry.auditId,
                    targetSystem: entry.targetSystem,
                    actionType: entry.actionType,
                    summary: entry.summary,
                    targetItemId: entry.targetItemId,
                    beforeStateSummary: entry.beforeStateSummary,
                    afterStateSummary: entry.afterStateSummary,
                    undoAvailable: false,
                    undoneAt: entry.undoneAt ?? envelope.timestamp,
                    createdAt: entry.createdAt
                )
                upsertAudit(normalized)
            } else if case .object(let dict) = envelope.payload,
                      case .string(let auditId) = dict["audit_id"] {
                markLocalAuditUndone(auditId: auditId, undoneAt: envelope.timestamp)
            }

        case .watchUpserted:
            guard let watch = try? envelope.payload.decodeModel(LongHorizonWatch.self) else { return }
            upsertWatch(watch)

        case .shelfIndexed:
            guard let doc = try? envelope.payload.decodeModel(ReferenceDocument.self) else { return }
            upsertReferenceDocument(doc)
        }
    }

    // MARK: - Connection & Configuration Lifecycle

    public func saveConfiguration(_ config: ShionEndpointConfig) throws {
        try keychainStore.saveEndpointConfig(config)
        self.endpointConfig = config
    }

    public func loadSavedConfiguration() throws -> ShionEndpointConfig? {
        let loaded = try keychainStore.loadEndpointConfig()
        if let loaded {
            self.endpointConfig = loaded
        }
        return loaded
    }

    public func configureAndConnect(
        _ config: ShionEndpointConfig,
        persistToKeychain: Bool = true
    ) async {
        if persistToKeychain {
            try? keychainStore.saveEndpointConfig(config)
        }
        self.endpointConfig = config
        await disconnect()
        await connect()
    }

    public func clearConfiguration() async throws {
        await disconnect()
        try keychainStore.deleteEndpointConfig()
        self.endpointConfig = nil
    }

    public func connect() async {
        guard let config = endpointConfig else { return }
        envelopeStreamTask?.cancel()
        stateStreamTask?.cancel()

        let client = ShionWebSocketClient(
            config: config,
            metadata: clientMetadata,
            initialCursor: lastEventCursor,
            keychainStore: keychainStore,
            reconnectPolicy: reconnectPolicy,
            transport: webSocketTransport
        )
        self.webSocketClient = client

        let states = await client.connectionStates()
        stateStreamTask = Task { [weak self] in
            for await state in states {
                guard let strongSelf = self else { return }
                strongSelf.connectionState = state
                if state == .connected,
                   let code = strongSelf.lastError?.code,
                   (code == "NOT_CONNECTED" || code == "NOT_CONFIGURED") {
                    strongSelf.lastError = nil
                }
            }
        }

        let envelopes = await client.envelopes()
        envelopeStreamTask = Task { [weak self] in
            for await envelope in envelopes {
                guard let strongSelf = self else { return }
                strongSelf.apply(envelope)
            }
        }

        await client.start()
    }

    public func disconnect() async {
        envelopeStreamTask?.cancel()
        envelopeStreamTask = nil
        stateStreamTask?.cancel()
        stateStreamTask = nil
        if let client = webSocketClient {
            await client.disconnect()
        }
        webSocketClient = nil
        connectionState = .disconnected
    }

    public func registerApnsDeviceToken(
        _ hexToken: String,
        environment: ClientHelloPayloadApnsEnvironment = .production
    ) async {
        clientMetadata.apnsDeviceToken = hexToken
        clientMetadata.apnsEnvironment = environment
        try? keychainStore.saveApnsDeviceToken(hexToken)
        if let client = webSocketClient {
            await client.updateApnsToken(hexToken, environment: environment)
        }
    }

    public func dismissError() {
        lastError = nil
    }

    // MARK: - Cross-Surface Navigation & UI Coordination

    /// Switches the workspace to `Inbox Cards` and optionally focuses a specific pending `cardId`.
    public func focusInboxCard(_ cardId: String? = nil) {
        activeWorkspaceSectionId = Self.inboxCardsSectionId
        if let cardId {
            selectedCardId = cardId
        } else if selectedCardId == nil {
            selectedCardId = pendingCards.first?.cardId
        }
    }

    /// Switches the workspace to `Threads` and optionally selects `threadId`.
    public func focusThread(_ threadId: String? = nil) {
        activeWorkspaceSectionId = Self.threadsSectionId
        if let threadId {
            selectedThreadId = threadId
        } else if selectedThreadId == nil {
            selectedThreadId = sidebarThreads.first?.threadId
        }
    }

    /// Switches the workspace to `Watches & Shelf`.
    public func focusWatchesAndShelf() {
        activeWorkspaceSectionId = Self.watchesAndShelfSectionId
    }

    /// Signals `QuickAskFloatingView` to focus its prompt `TextField`.
    public func requestQuickAskFocus() {
        quickAskFocusTrigger &+= 1
    }

    /// Signals the active workspace scene to present `ConnectionSettingsView`.
    public func requestOpenSettings() {
        hasPendingSettingsRequest = true
        settingsOpenTrigger &+= 1
    }

    /// Consumes and clears any pending request to present `ConnectionSettingsView`.
    public func consumePendingSettingsRequest() -> Bool {
        guard hasPendingSettingsRequest else { return false }
        hasPendingSettingsRequest = false
        return true
    }

    /// Surfaces a client-side transport or action error in `lastError` with localized user feedback.
    @discardableResult
    public func recordClientError(
        _ error: any Error,
        code: String? = nil,
        recoverable: Bool = true
    ) -> String {
        let resolvedCode: String
        let message: String

        if let wsError = error as? ShionWebSocketError {
            switch wsError {
            case .notConnected, .connectionClosed:
                if !isConfigured {
                    resolvedCode = code ?? "NOT_CONFIGURED"
                    message = ShionL10n.string("error.client.not_configured")
                } else {
                    resolvedCode = code ?? "NOT_CONNECTED"
                    message = ShionL10n.string("error.client.not_connected")
                }
            case .serverError(let payload):
                lastError = payload
                return payload.message
            default:
                resolvedCode = code ?? "TRANSPORT_ERROR"
                message = wsError.localizedDescription
            }
        } else if let extError = error as? ShionExtensionError, extError == .missingEndpointConfig {
            resolvedCode = code ?? "NOT_CONFIGURED"
            message = ShionL10n.string("error.client.not_configured")
        } else {
            resolvedCode = code ?? "ACTION_ERROR"
            message = error.localizedDescription
        }

        lastError = ServerErrorPayload(
            code: resolvedCode,
            message: message,
            recoverable: recoverable
        )
        return message
    }

    // MARK: - Outbound Card Resolution Actions

    public func resolveCard(_ payload: CardResolvePayload) async throws {
        let previousPendingCard = pendingCards.first(where: { $0.cardId == payload.cardId })
        let previousSelectedCardId = selectedCardId

        switch payload.resolution {
        case .upgradeToThread:
            transitionLocalCardStatus(cardId: payload.cardId, status: .upgradedToThread, spawnedThreadId: nil)
        case .snooze:
            transitionLocalCardStatus(cardId: payload.cardId, status: .snoozed, spawnedThreadId: nil)
        case .approve, .reject, .selectOption:
            transitionLocalCardStatus(cardId: payload.cardId, status: .resolved, spawnedThreadId: nil)
        }

        if selectedCardId == payload.cardId {
            selectedCardId = pendingCards.first?.cardId
        }

        do {
            try await emit(type: .cardResolve, payload: payload)
        } catch {
            if let rest = makeRESTClient() {
                do {
                    if let updatedCard = try await rest.resolveCard(payload) {
                        upsertCard(updatedCard)
                    }
                } catch let restError {
                    if let previousPendingCard {
                        upsertCard(previousPendingCard)
                        selectedCardId = previousSelectedCardId
                    }
                    throw restError
                }
            } else {
                if let previousPendingCard {
                    upsertCard(previousPendingCard)
                    selectedCardId = previousSelectedCardId
                }
                throw error
            }
        }
    }

    public func selectCardOption(
        card: ShionCard,
        optionId: String,
        note: String? = nil,
        rememberPreference: Bool? = nil
    ) async throws {
        let payload = CardResolvePayload(
            cardId: card.cardId,
            piUiRequestId: card.piUiRequestId,
            resolution: .selectOption,
            selectedOptionIds: [optionId],
            userNote: note,
            rememberPreference: rememberPreference
        )
        try await resolveCard(payload)
    }

    public func approveCard(
        _ card: ShionCard,
        optionIds: [String]? = nil,
        note: String? = nil,
        rememberPreference: Bool? = nil
    ) async throws {
        let payload = CardResolvePayload(
            cardId: card.cardId,
            piUiRequestId: card.piUiRequestId,
            resolution: .approve,
            selectedOptionIds: optionIds,
            userNote: note,
            rememberPreference: rememberPreference
        )
        try await resolveCard(payload)
    }

    public func rejectCard(
        _ card: ShionCard,
        reason: String? = nil,
        rememberPreference: Bool? = true
    ) async throws {
        let payload = CardResolvePayload(
            cardId: card.cardId,
            piUiRequestId: card.piUiRequestId,
            resolution: .reject,
            userNote: reason,
            rememberPreference: rememberPreference
        )
        try await resolveCard(payload)
    }

    public func snoozeCard(
        _ card: ShionCard,
        until snoozeDate: Date
    ) async throws {
        let payload = CardResolvePayload(
            cardId: card.cardId,
            piUiRequestId: card.piUiRequestId,
            resolution: .snooze,
            snoozeUntil: ShionTimestamp.string(from: snoozeDate)
        )
        try await resolveCard(payload)
    }

    public func upgradeCardToThread(
        _ card: ShionCard,
        note: String? = nil
    ) async throws {
        let previousSection = activeWorkspaceSectionId
        let previousSelectedThread = selectedThreadId

        let existingThread = allThreads.first(where: {
            $0.originCardId == card.cardId || (card.spawnedThreadId != nil && $0.threadId == card.spawnedThreadId)
        })
        let placeholderId = existingThread?.threadId ?? card.spawnedThreadId ?? "pending-card-thread-\(card.cardId)"
        let insertedPlaceholder = (existingThread == nil)

        if insertedPlaceholder {
            let nowStr = ShionTimestamp.string(from: clock())
            let placeholder = ThreadSummary(
                threadId: placeholderId,
                mode: .pinned,
                title: card.title,
                domain: card.domain,
                pinnedConsensusSummary: card.summary,
                originCardId: card.cardId,
                activeBranchId: "main",
                updatedAt: nowStr
            )
            allThreads.insert(placeholder, at: 0)
        }
        focusThread(placeholderId)

        let payload = CardResolvePayload(
            cardId: card.cardId,
            piUiRequestId: card.piUiRequestId,
            resolution: .upgradeToThread,
            userNote: note
        )
        do {
            try await resolveCard(payload)
        } catch {
            if insertedPlaceholder {
                allThreads.removeAll(where: { $0.threadId == placeholderId })
            }
            activeWorkspaceSectionId = previousSection
            selectedThreadId = previousSelectedThread
            throw error
        }
    }

    // MARK: - Outbound Silent Audit Undo

    public func undoAudit(_ entry: SilentAuditEntry, reason: String? = nil) async throws {
        try await undoAudit(auditId: entry.auditId, reason: reason)
    }

    public func undoAudit(auditId: String, reason: String? = nil) async throws {
        let previousAudit = recentAudits.first(where: { $0.auditId == auditId })
        let payload = AuditUndoPayload(auditId: auditId, reason: reason)
        markLocalAuditUndone(auditId: auditId, undoneAt: ShionTimestamp.string(from: clock()))

        do {
            try await emit(type: .auditUndo, payload: payload)
        } catch {
            if let rest = makeRESTClient() {
                do {
                    if let updated = try await rest.undoSilentAction(payload) {
                        upsertAudit(updated)
                    }
                } catch let restError {
                    if let previousAudit {
                        upsertAudit(previousAudit)
                    }
                    throw restError
                }
            } else {
                if let previousAudit {
                    upsertAudit(previousAudit)
                }
                throw error
            }
        }
    }

    // MARK: - Outbound Thread, Branching & Quick-Ask Actions

    @discardableResult
    public func createThread(
        mode: ThreadCreatePayloadMode,
        title: String? = nil,
        domain: DomainTag? = .general,
        primaryModel: ModelSlotId? = .auto,
        initialPrompt: String? = nil,
        attachments: [AttachmentRef]? = nil
    ) async throws -> String {
        let payload = ThreadCreatePayload(
            mode: mode,
            title: title,
            domain: domain,
            primaryModel: primaryModel,
            initialPrompt: initialPrompt,
            attachments: attachments
        )

        var optimisticPinnedId: String?
        let previousSection = activeWorkspaceSectionId
        let previousSelectedThread = selectedThreadId

        if mode == .pinned {
            let localId = "pending-pinned-\(UUID().uuidString.lowercased())"
            let nowStr = ShionTimestamp.string(from: clock())
            let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let effectiveTitle = trimmedTitle.isEmpty ? ShionL10n.string("threads.new_topic") : trimmedTitle
            let effectiveDomain = domain ?? .general

            let optimisticSummary = ThreadSummary(
                threadId: localId,
                mode: .pinned,
                title: effectiveTitle,
                domain: effectiveDomain,
                activeBranchId: "main",
                updatedAt: nowStr
            )
            allThreads.insert(optimisticSummary, at: 0)
            pendingPinnedThreadIds.append(localId)
            optimisticPinnedId = localId

            let trimmedPrompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmedPrompt.isEmpty || (attachments?.isEmpty == false) {
                let key = ShionBranchKey(threadId: localId, branchId: "main")
                turnsByBranch[key] = [
                    ShionConversationTurn(
                        turnId: "local-turn-\(UUID().uuidString.lowercased())",
                        threadId: localId,
                        branchId: "main",
                        userPrompt: trimmedPrompt.isEmpty ? nil : trimmedPrompt,
                        attachments: attachments ?? [],
                        isComplete: false,
                        createdAt: nowStr
                    )
                ]
            }

            focusThread(localId)
        }

        do {
            return try await emit(type: .threadCreate, payload: payload)
        } catch {
            if let optimisticPinnedId {
                allThreads.removeAll(where: { $0.threadId == optimisticPinnedId })
                pendingPinnedThreadIds.removeAll(where: { $0 == optimisticPinnedId })
                turnsByBranch.removeValue(forKey: ShionBranchKey(threadId: optimisticPinnedId, branchId: "main"))
                activeWorkspaceSectionId = previousSection
                selectedThreadId = previousSelectedThread
            }
            throw error
        }
    }

    /// Sends a prompt in the floating `Option+Space` quick-ask panel: reuses the active non-expired `scratch` thread
    /// or creates a fresh `scratch` thread on demand.
    public func sendQuickAsk(
        prompt: String,
        primaryModel: ModelSlotId = .auto,
        compareModels: [ModelSlotId]? = nil,
        attachments: [AttachmentRef]? = nil
    ) async throws {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || (attachments?.isEmpty == false) else { return }

        if let scratch = activeScratchThread {
            try await sendPrompt(
                threadId: scratch.threadId,
                content: trimmed,
                branchId: scratch.activeBranchId,
                modelOverride: primaryModel,
                compareModels: compareModels,
                attachments: attachments
            )
        } else {
            let compareList = compareModels ?? []
            pendingScratchSeed = PendingScratchSeed(
                prompt: trimmed,
                primaryModel: primaryModel,
                compareModels: compareList,
                attachments: attachments ?? []
            )
            do {
                _ = try await createThread(
                    mode: .scratch,
                    title: nil,
                    domain: .general,
                    primaryModel: primaryModel,
                    initialPrompt: compareList.count > 1 ? nil : trimmed,
                    attachments: compareList.count > 1 ? nil : attachments
                )
            } catch {
                pendingScratchSeed = nil
                throw error
            }
        }
    }

    /// Clears the active `scratch` thread pointer in the floating quick-ask panel without deleting server history.
    public func resetScratchThread() {
        activeScratchThreadId = nil
        pendingScratchSeed = nil
    }

    public func sendPrompt(
        threadId: String,
        content: String,
        branchId: String? = nil,
        modelOverride: ModelSlotId? = nil,
        compareModels: [ModelSlotId]? = nil,
        attachments: [AttachmentRef]? = nil
    ) async throws {
        let effectiveBranch = branchId
            ?? allThreads.first(where: { $0.threadId == threadId })?.activeBranchId
            ?? "main"
        let cleanedCompare = (compareModels?.isEmpty == true) ? nil : compareModels

        let optimisticTurn = ShionConversationTurn(
            turnId: "local-turn-\(UUID().uuidString.lowercased())",
            threadId: threadId,
            branchId: effectiveBranch,
            userPrompt: content,
            attachments: attachments ?? [],
            requestedCompareModels: cleanedCompare ?? [],
            modelOrder: cleanedCompare ?? [],
            isComplete: false,
            createdAt: ShionTimestamp.string(from: clock())
        )
        let key = ShionBranchKey(threadId: threadId, branchId: effectiveBranch)
        var branchTurns = turnsByBranch[key] ?? []
        branchTurns.append(optimisticTurn)
        turnsByBranch[key] = branchTurns

        let payload = ThreadPromptPayload(
            threadId: threadId,
            branchId: effectiveBranch,
            content: content,
            modelOverride: modelOverride,
            compareModels: cleanedCompare,
            attachments: attachments
        )
        do {
            try await emit(type: .threadPrompt, payload: payload)
        } catch {
            var remaining = turnsByBranch[key] ?? []
            remaining.removeAll(where: { $0.turnId == optimisticTurn.turnId })
            if remaining.isEmpty {
                turnsByBranch.removeValue(forKey: key)
            } else {
                turnsByBranch[key] = remaining
            }
            throw error
        }
    }

    public func steerThread(threadId: String, instruction: String) async throws {
        let payload = ThreadSteerPayload(threadId: threadId, instruction: instruction)
        try await emit(type: .threadSteer, payload: payload)
    }

    public func abortThread(threadId: String) async throws {
        markActiveTurnsComplete(threadId: threadId)
        let payload = ThreadAbortPayload(threadId: threadId)
        try await emit(type: .threadAbort, payload: payload)
    }

    public func forkThread(
        threadId: String,
        fromEntryId: String,
        branchLabel: String? = nil
    ) async throws {
        let payload = ThreadForkPayload(
            threadId: threadId,
            fromEntryId: fromEntryId,
            branchLabel: branchLabel
        )
        try await emit(type: .threadFork, payload: payload)
    }

    /// Switches the locally viewed `activeBranchId` on a `ThreadSummary`.
    public func selectBranch(threadId: String, branchId: String) {
        guard let index = allThreads.firstIndex(where: { $0.threadId == threadId }) else { return }
        let current = allThreads[index]
        allThreads[index] = ThreadSummary(
            threadId: current.threadId,
            mode: current.mode,
            title: current.title,
            domain: current.domain,
            pinnedConsensusSummary: current.pinnedConsensusSummary,
            originCardId: current.originCardId,
            activeBranchId: branchId,
            branches: current.branches,
            autoArchiveAt: current.autoArchiveAt,
            updatedAt: current.updatedAt
        )
    }

    /// Pins a `scratch` thread into a persistent sidebar topic (`📌 Pin as Topic`) or unpins it.
    public func pinThread(
        threadId: String,
        pinned: Bool = true,
        title: String? = nil,
        domain: DomainTag? = nil
    ) async throws {
        let previousIndex = allThreads.firstIndex(where: { $0.threadId == threadId })
        let previousSummary = previousIndex.map { allThreads[$0] }
        let previousSelected = selectedThreadId
        let previousSection = activeWorkspaceSectionId

        if let index = previousIndex, let current = previousSummary {
            allThreads[index] = ThreadSummary(
                threadId: current.threadId,
                mode: pinned ? .pinned : .scratch,
                title: title ?? current.title,
                domain: domain ?? current.domain,
                pinnedConsensusSummary: current.pinnedConsensusSummary,
                originCardId: current.originCardId,
                activeBranchId: current.activeBranchId,
                branches: current.branches,
                autoArchiveAt: pinned ? nil : current.autoArchiveAt,
                updatedAt: ShionTimestamp.string(from: clock())
            )
            if pinned {
                focusThread(threadId)
            }
        }

        let payload = ThreadPinPayload(
            threadId: threadId,
            pinned: pinned,
            title: title,
            domain: domain
        )
        do {
            try await emit(type: .threadPin, payload: payload)
        } catch {
            if let previousSummary, let idx = allThreads.firstIndex(where: { $0.threadId == threadId }) {
                allThreads[idx] = previousSummary
            }
            selectedThreadId = previousSelected
            activeWorkspaceSectionId = previousSection
            throw error
        }
    }

    public func archiveThread(threadId: String) async throws {
        let removedThreads = allThreads.filter { $0.threadId == threadId }
        let previousSelected = selectedThreadId
        let previousScratch = activeScratchThreadId

        allThreads.removeAll(where: { $0.threadId == threadId })
        if selectedThreadId == threadId {
            selectedThreadId = sidebarThreads.first?.threadId
        }
        if activeScratchThreadId == threadId {
            activeScratchThreadId = nil
        }

        let payload = ThreadArchivePayload(threadId: threadId)
        do {
            try await emit(type: .threadArchive, payload: payload)
        } catch {
            for restored in removedThreads {
                allThreads.append(restored)
            }
            allThreads.sort { $0.updatedAt > $1.updatedAt }
            selectedThreadId = previousSelected
            activeScratchThreadId = previousScratch
            throw error
        }
    }

    /// Updates a thread's rolling `pinnedConsensusSummary` inline and syncs the updated consensus directive to the server.
    public func updateConsensusSummary(threadId: String, summary: String) async throws {
        let previousSummary = allThreads.first(where: { $0.threadId == threadId })
        if let index = allThreads.firstIndex(where: { $0.threadId == threadId }) {
            let current = allThreads[index]
            allThreads[index] = ThreadSummary(
                threadId: current.threadId,
                mode: current.mode,
                title: current.title,
                domain: current.domain,
                pinnedConsensusSummary: summary,
                originCardId: current.originCardId,
                activeBranchId: current.activeBranchId,
                branches: current.branches,
                autoArchiveAt: current.autoArchiveAt,
                updatedAt: ShionTimestamp.string(from: clock())
            )
        }

        let payload = ThreadSteerPayload(
            threadId: threadId,
            instruction: "[consensus_summary_update] \(summary)"
        )
        do {
            try await emit(type: .threadSteer, payload: payload)
        } catch {
            if let previousSummary, let idx = allThreads.firstIndex(where: { $0.threadId == threadId }) {
                allThreads[idx] = previousSummary
            }
            throw error
        }
    }

    // MARK: - Outbound Watches & Reference Shelf Actions

    public func controlWatch(
        watchId: String,
        operation: WatchControlPayloadOperation,
        targetStageId: String? = nil
    ) async throws {
        let previousWatch = watches.first(where: { $0.watchId == watchId })
        if let index = watches.firstIndex(where: { $0.watchId == watchId }) {
            let current = watches[index]
            let updatedStatus: LongHorizonWatchStatus = {
                switch operation {
                case .pause: return .paused
                case .resume: return .watching
                case .cancel: return .cancelled
                case .checkNow, .advanceStage: return current.status
                }
            }()
            watches[index] = LongHorizonWatch(
                watchId: current.watchId,
                domain: current.domain,
                title: current.title,
                status: updatedStatus,
                stages: current.stages,
                wakeConditions: current.wakeConditions,
                linkedOmnifocusTaskId: current.linkedOmnifocusTaskId,
                lastCheckedAt: operation == .checkNow ? ShionTimestamp.string(from: clock()) : current.lastCheckedAt,
                nextFallbackCheckAt: current.nextFallbackCheckAt,
                updatedAt: ShionTimestamp.string(from: clock())
            )
        }

        let payload = WatchControlPayload(
            watchId: watchId,
            operation: operation,
            targetStageId: targetStageId
        )
        do {
            try await emit(type: .watchControl, payload: payload)
        } catch {
            if let previousWatch, let idx = watches.firstIndex(where: { $0.watchId == watchId }) {
                watches[idx] = previousWatch
            }
            throw error
        }
    }

    /// Uploads a local attachment (audio, PDF, image, document) in `16 MB` chunks with SHA-256 verification.
    public func uploadAttachment(
        fileURL: URL,
        mimeType: String? = nil,
        sourceHint: AttachmentRefSourceHint = .dragDrop,
        onProgress: (@Sendable (UploadProgress) -> Void)? = nil
    ) async throws -> AttachmentRef {
        guard let rest = makeRESTClient() else {
            throw ShionWebSocketError.notConnected
        }
        return try await rest.uploadFileChunked(
            fileURL: fileURL,
            mimeType: mimeType,
            sourceHint: sourceHint,
            onProgress: onProgress
        )
    }

    /// Uploads a Reference Shelf anchor document in `16 MB` chunks and emits `shelf.register`.
    public func uploadAndRegisterShelfDocument(
        fileURL: URL,
        title: String,
        category: ShelfRegisterPayloadCategory,
        validFrom: String? = nil,
        validUntil: String? = nil,
        notes: String? = nil,
        onProgress: (@Sendable (UploadProgress) -> Void)? = nil
    ) async throws -> AttachmentRef {
        let attachment = try await uploadAttachment(
            fileURL: fileURL,
            sourceHint: .referenceShelf,
            onProgress: onProgress
        )
        let registerPayload = ShelfRegisterPayload(
            attachmentId: attachment.attachmentId,
            title: title,
            category: category,
            validFrom: validFrom,
            validUntil: validUntil,
            notes: notes
        )
        try await registerShelfDocument(registerPayload)
        return attachment
    }

    public func registerShelfDocument(_ payload: ShelfRegisterPayload) async throws {
        try await emit(type: .shelfRegister, payload: payload)
    }

    public func makeRESTClient() -> ShionRESTClient? {
        guard let config = endpointConfig else { return nil }
        return ShionRESTClient(config: config, executor: httpExecutor)
    }

    // MARK: - Internal State Reducers

    @discardableResult
    private func emit<P: Encodable & Sendable>(
        type: ClientEnvelopeType,
        payload: P
    ) async throws -> String {
        let requestId = "req-\(UUID().uuidString.lowercased())"
        let encoded = try ShionJSONValue.encodeModel(payload)
        let envelope = ClientEnvelope(
            v: ShionWebSocketClient.protocolVersion,
            id: requestId,
            timestamp: ShionTimestamp.string(from: clock()),
            type: type,
            payload: encoded
        )

        emittedEnvelopes.append(envelope)
        if emittedEnvelopes.count > Self.maxRecordedOutboundEnvelopes {
            emittedEnvelopes.removeFirst(emittedEnvelopes.count - Self.maxRecordedOutboundEnvelopes)
        }

        if let outboundInterceptor {
            try await outboundInterceptor(envelope)
            return requestId
        }

        if let client = webSocketClient {
            try await client.send(envelope)
            return requestId
        }

        if requiresLiveConnection {
            throw ShionWebSocketError.notConnected
        }
        return requestId
    }

    private func upsertCard(_ card: ShionCard) {
        if card.status == .pending {
            resolvedCards.removeAll(where: { $0.cardId == card.cardId })
            if let existingIdx = pendingCards.firstIndex(where: { $0.cardId == card.cardId }) {
                pendingCards[existingIdx] = card
            } else {
                pendingCards.append(card)
            }
            sortPendingCards()
        } else {
            pendingCards.removeAll(where: { $0.cardId == card.cardId })
            if let existingIdx = resolvedCards.firstIndex(where: { $0.cardId == card.cardId }) {
                resolvedCards[existingIdx] = card
            } else {
                resolvedCards.insert(card, at: 0)
            }
            if card.status == .upgradedToThread, let spawnedId = card.spawnedThreadId {
                selectedThreadId = spawnedId
            }
        }
    }

    private func transitionLocalCardStatus(
        cardId: String,
        status: ShionCardStatus,
        spawnedThreadId: String?
    ) {
        if let pendingIdx = pendingCards.firstIndex(where: { $0.cardId == cardId }) {
            let existing = pendingCards.remove(at: pendingIdx)
            let updated = ShionCard(
                cardId: existing.cardId,
                piUiRequestId: existing.piUiRequestId,
                kind: existing.kind,
                domain: existing.domain,
                priority: existing.priority,
                status: status,
                title: existing.title,
                summary: existing.summary,
                whyNow: existing.whyNow,
                options: existing.options,
                evidence: existing.evidence,
                markdownDetail: existing.markdownDetail,
                extensionManifest: existing.extensionManifest,
                extensionTestPassed: existing.extensionTestPassed,
                spawnedThreadId: spawnedThreadId ?? existing.spawnedThreadId,
                dueBy: existing.dueBy,
                createdAt: existing.createdAt
            )
            upsertCard(updated)
        } else if let resolvedIdx = resolvedCards.firstIndex(where: { $0.cardId == cardId }) {
            let existing = resolvedCards[resolvedIdx]
            let updated = ShionCard(
                cardId: existing.cardId,
                piUiRequestId: existing.piUiRequestId,
                kind: existing.kind,
                domain: existing.domain,
                priority: existing.priority,
                status: status,
                title: existing.title,
                summary: existing.summary,
                whyNow: existing.whyNow,
                options: existing.options,
                evidence: existing.evidence,
                markdownDetail: existing.markdownDetail,
                extensionManifest: existing.extensionManifest,
                extensionTestPassed: existing.extensionTestPassed,
                spawnedThreadId: spawnedThreadId ?? existing.spawnedThreadId,
                dueBy: existing.dueBy,
                createdAt: existing.createdAt
            )
            resolvedCards[resolvedIdx] = updated
            if status == .upgradedToThread, let spawnedId = updated.spawnedThreadId {
                selectedThreadId = spawnedId
            }
        }
    }

    private func sortPendingCards() {
        pendingCards.sort { lhs, rhs in
            let leftRank = priorityRank(lhs.priority)
            let rightRank = priorityRank(rhs.priority)
            if leftRank != rightRank {
                return leftRank > rightRank
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private func priorityRank(_ priority: ShionCardPriority?) -> Int {
        switch priority {
        case .timeSensitive: return 3
        case .high: return 2
        case .normal, nil: return 1
        }
    }

    private func upsertAudit(_ entry: SilentAuditEntry) {
        if let idx = recentAudits.firstIndex(where: { $0.auditId == entry.auditId }) {
            recentAudits[idx] = entry
        } else {
            recentAudits.insert(entry, at: 0)
        }
        recentAudits.sort { $0.createdAt > $1.createdAt }
    }

    private func markLocalAuditUndone(auditId: String, undoneAt: String) {
        guard let idx = recentAudits.firstIndex(where: { $0.auditId == auditId }) else { return }
        let existing = recentAudits[idx]
        recentAudits[idx] = SilentAuditEntry(
            auditId: existing.auditId,
            targetSystem: existing.targetSystem,
            actionType: existing.actionType,
            summary: existing.summary,
            targetItemId: existing.targetItemId,
            beforeStateSummary: existing.beforeStateSummary,
            afterStateSummary: existing.afterStateSummary,
            undoAvailable: false,
            undoneAt: existing.undoneAt ?? undoneAt,
            createdAt: existing.createdAt
        )
    }

    private func migrateOptimisticTurns(
        fromPlaceholderId placeholderId: String,
        toCanonicalId canonicalId: String,
        canonicalBranch: String
    ) {
        let placeholderKey = ShionBranchKey(threadId: placeholderId, branchId: "main")
        guard let placeholderTurns = turnsByBranch.removeValue(forKey: placeholderKey),
              !placeholderTurns.isEmpty else {
            return
        }
        let targetKey = ShionBranchKey(threadId: canonicalId, branchId: canonicalBranch)
        if (turnsByBranch[targetKey] ?? []).isEmpty {
            turnsByBranch[targetKey] = placeholderTurns.map { turn in
                ShionConversationTurn(
                    turnId: turn.turnId,
                    threadId: canonicalId,
                    branchId: canonicalBranch,
                    userPrompt: turn.userPrompt,
                    attachments: turn.attachments,
                    requestedCompareModels: turn.requestedCompareModels,
                    modelOrder: turn.modelOrder,
                    responsesByModel: turn.responsesByModel,
                    isComplete: turn.isComplete,
                    createdAt: turn.createdAt
                )
            }
        }
    }

    private func upsertThread(_ summary: ThreadSummary) {
        let isBrandNewServerThread = !allThreads.contains(where: { $0.threadId == summary.threadId })
        var replacedSelectedPlaceholder = false

        if let originCardId = summary.originCardId {
            let cardPlaceholderId = "pending-card-thread-\(originCardId)"
            if summary.threadId != cardPlaceholderId,
               allThreads.contains(where: { $0.threadId == cardPlaceholderId }) {
                if selectedThreadId == cardPlaceholderId {
                    replacedSelectedPlaceholder = true
                }
                allThreads.removeAll(where: { $0.threadId == cardPlaceholderId })
                migrateOptimisticTurns(
                    fromPlaceholderId: cardPlaceholderId,
                    toCanonicalId: summary.threadId,
                    canonicalBranch: summary.activeBranchId
                )
            }
        } else if isBrandNewServerThread && summary.mode == .pinned && !pendingPinnedThreadIds.isEmpty {
            let placeholderId = pendingPinnedThreadIds.removeFirst()
            if placeholderId != summary.threadId {
                if selectedThreadId == placeholderId {
                    replacedSelectedPlaceholder = true
                }
                allThreads.removeAll(where: { $0.threadId == placeholderId })
                migrateOptimisticTurns(
                    fromPlaceholderId: placeholderId,
                    toCanonicalId: summary.threadId,
                    canonicalBranch: summary.activeBranchId
                )
            }
        }

        if let idx = allThreads.firstIndex(where: { $0.threadId == summary.threadId }) {
            allThreads[idx] = summary
        } else {
            allThreads.insert(summary, at: 0)
        }
        allThreads.sort { $0.updatedAt > $1.updatedAt }

        if summary.mode == .scratch && summary.originCardId == nil {
            activeScratchThreadId = summary.threadId
            if let seed = pendingScratchSeed {
                pendingScratchSeed = nil
                let key = ShionBranchKey(threadId: summary.threadId, branchId: summary.activeBranchId)
                if (turnsByBranch[key] ?? []).isEmpty {
                    if seed.compareModels.count > 1 {
                        Task { [weak self] in
                            guard let strongSelf = self else { return }
                            do {
                                try await strongSelf.sendPrompt(
                                    threadId: summary.threadId,
                                    content: seed.prompt,
                                    branchId: summary.activeBranchId,
                                    modelOverride: seed.primaryModel,
                                    compareModels: seed.compareModels,
                                    attachments: seed.attachments.isEmpty ? nil : seed.attachments
                                )
                            } catch {
                                strongSelf.recordClientError(error)
                            }
                        }
                    } else {
                        turnsByBranch[key] = [
                            ShionConversationTurn(
                                turnId: "local-turn-\(UUID().uuidString.lowercased())",
                                threadId: summary.threadId,
                                branchId: summary.activeBranchId,
                                userPrompt: seed.prompt,
                                attachments: seed.attachments,
                                requestedCompareModels: seed.compareModels,
                                modelOrder: seed.compareModels,
                                isComplete: false,
                                createdAt: summary.updatedAt
                            )
                        ]
                    }
                }
            }
        }

        if let originCardId = summary.originCardId {
            transitionLocalCardStatus(
                cardId: originCardId,
                status: .upgradedToThread,
                spawnedThreadId: summary.threadId
            )
            selectedThreadId = summary.threadId
        } else if replacedSelectedPlaceholder || (selectedThreadId == nil && summary.mode == .pinned) {
            selectedThreadId = summary.threadId
        }
    }

    private func applyThreadStream(_ payload: ThreadStreamPayload, timestamp: String) {
        if payload.eventKind == .compactionUpdated {
            if let summaryText = payload.delta,
               let threadIdx = allThreads.firstIndex(where: { $0.threadId == payload.threadId }) {
                let current = allThreads[threadIdx]
                allThreads[threadIdx] = ThreadSummary(
                    threadId: current.threadId,
                    mode: current.mode,
                    title: current.title,
                    domain: current.domain,
                    pinnedConsensusSummary: summaryText,
                    originCardId: current.originCardId,
                    activeBranchId: current.activeBranchId,
                    branches: current.branches,
                    autoArchiveAt: current.autoArchiveAt,
                    updatedAt: timestamp
                )
            }
            return
        }

        let key = ShionBranchKey(threadId: payload.threadId, branchId: payload.branchId)
        var branchTurns = turnsByBranch[key] ?? []

        let turnIndex: Int
        if let existingIdx = branchTurns.firstIndex(where: { $0.turnId == payload.turnId }) {
            turnIndex = existingIdx
        } else if let optimisticIdx = branchTurns.lastIndex(where: {
            $0.turnId.hasPrefix("local-turn-") && $0.responsesByModel.isEmpty && !$0.isComplete
        }) {
            branchTurns[optimisticIdx].turnId = payload.turnId
            turnIndex = optimisticIdx
        } else {
            let newTurn = ShionConversationTurn(
                turnId: payload.turnId,
                threadId: payload.threadId,
                branchId: payload.branchId,
                isComplete: false,
                createdAt: timestamp
            )
            branchTurns.append(newTurn)
            turnIndex = branchTurns.count - 1
        }

        var turn = branchTurns[turnIndex]
        if !turn.modelOrder.contains(payload.modelId) {
            turn.modelOrder.append(payload.modelId)
        }

        var modelResponse = turn.responsesByModel[payload.modelId] ?? ShionModelStreamResponse(
            turnId: payload.turnId,
            entryId: payload.entryId,
            modelId: payload.modelId,
            isStreaming: true
        )
        if let entryId = payload.entryId {
            modelResponse.entryId = entryId
        }

        switch payload.eventKind {
        case .textDelta:
            if let delta = payload.delta {
                modelResponse.text.append(delta)
            }

        case .thinkingDelta:
            if let delta = payload.delta {
                modelResponse.thinkingText.append(delta)
            }

        case .toolCallStart:
            let toolName = payload.toolName ?? "tool"
            let activityId = "\(payload.turnId)::\(payload.modelId.rawValue)::\(toolName)::\(modelResponse.toolActivities.count)"
            modelResponse.toolActivities.append(
                ShionToolActivity(
                    id: activityId,
                    toolName: toolName,
                    summary: payload.toolSummary,
                    isRunning: true
                )
            )

        case .toolCallEnd:
            let toolName = payload.toolName ?? "tool"
            if let runningIdx = modelResponse.toolActivities.lastIndex(where: { $0.toolName == toolName && $0.isRunning }) {
                modelResponse.toolActivities[runningIdx].isRunning = false
                if let summary = payload.toolSummary {
                    modelResponse.toolActivities[runningIdx].summary = summary
                }
            } else {
                let activityId = "\(payload.turnId)::\(payload.modelId.rawValue)::\(toolName)::done"
                modelResponse.toolActivities.append(
                    ShionToolActivity(
                        id: activityId,
                        toolName: toolName,
                        summary: payload.toolSummary,
                        isRunning: false
                    )
                )
            }

        case .memoryRecalled:
            modelResponse.recalledFactsCount = payload.recalledFactsCount

        case .compactionUpdated:
            return

        case .turnComplete:
            modelResponse.isStreaming = false
        }

        turn.responsesByModel[payload.modelId] = modelResponse

        let expectedModels = Set(turn.requestedCompareModels).union(turn.responsesByModel.keys)
        if !expectedModels.isEmpty {
            let allFinished = expectedModels.allSatisfy { slot in
                guard let resp = turn.responsesByModel[slot] else { return false }
                return !resp.isStreaming
            }
            turn.isComplete = allFinished
        }

        branchTurns[turnIndex] = turn
        turnsByBranch[key] = branchTurns
    }

    private func markActiveTurnsComplete(threadId: String) {
        for (key, var turns) in turnsByBranch where key.threadId == threadId {
            var changed = false
            for idx in turns.indices where !turns[idx].isComplete {
                turns[idx].isComplete = true
                for (modelId, var resp) in turns[idx].responsesByModel where resp.isStreaming {
                    resp.isStreaming = false
                    turns[idx].responsesByModel[modelId] = resp
                }
                changed = true
            }
            if changed {
                turnsByBranch[key] = turns
            }
        }
    }

    private func upsertWatch(_ watch: LongHorizonWatch) {
        if let idx = watches.firstIndex(where: { $0.watchId == watch.watchId }) {
            watches[idx] = watch
        } else {
            watches.insert(watch, at: 0)
        }
        watches.sort { $0.updatedAt > $1.updatedAt }
    }

    private func upsertReferenceDocument(_ doc: ReferenceDocument) {
        if let idx = referenceShelf.firstIndex(where: { $0.docId == doc.docId }) {
            referenceShelf[idx] = doc
        } else {
            referenceShelf.insert(doc, at: 0)
        }
        referenceShelf.sort { $0.indexedAt > $1.indexedAt }
    }

    // MARK: - Generic Public Sample Store for SwiftUI Previews

    /// Populates an in-memory `ShionStore` with 100% generic sample data (in `en`, `zh-Hans`, or `ja`)
    /// for SwiftUI `#Preview` canvases, Simulator demo mode, and CI UI snapshots.
    public static func previewStore(language: ShionLanguage = .en) -> ShionStore {
        let now = "2026-12-16T09:30:00Z"
        let fixedClockDate = ShionTimestamp.date(from: now) ?? Date(timeIntervalSince1970: 1_797_413_400)
        let previewEndpoint = URL(string: "https://shion-gateway.example.org")!
        let store = ShionStore(
            endpointConfig: ShionEndpointConfig(
                baseURL: previewEndpoint,
                deviceBearerToken: "preview-session-token"
            ),
            keychainStore: .inMemory(),
            clock: { fixedClockDate }
        )
        store.connectionState = .connected

        let sample = ShionLocalizedPreviewData.build(for: language, now: now)

        let welcome = ServerWelcomePayload(
            presence: .awaitingDecision,
            pendingCardCount: sample.cards.count,
            activeWatchCount: sample.watches.count,
            recentUndoableCount: 1,
            models: [
                ModelSlotStatus(slotId: .auto, displayName: "Shion Auto", provider: .openaiAcp, available: true),
                ModelSlotStatus(slotId: .gptCodex, displayName: "GPT Codex", provider: .openaiAcp, available: true),
                ModelSlotStatus(slotId: .gpt63Astra, displayName: "GPT-6.3 Astra", provider: .openaiAcp, available: true),
                ModelSlotStatus(slotId: .claudeOpus, displayName: "Claude Opus", provider: .anthropicAcp, available: true),
                ModelSlotStatus(slotId: .geminiNeon, displayName: "Gemini Neon", provider: .googleAcp, available: true)
            ]
        )
        if let payload = try? ShionJSONValue.encodeModel(welcome) {
            store.apply(ServerEnvelope(v: "1.0", cursor: "cur_1", timestamp: now, type: .serverWelcome, payload: payload))
        }

        let presence = ServerPresencePayload(
            presence: .awaitingDecision,
            statusLine: sample.presenceStatusLine
        )
        if let payload = try? ShionJSONValue.encodeModel(presence) {
            store.apply(ServerEnvelope(v: "1.0", cursor: "cur_1b", timestamp: now, type: .serverPresence, payload: payload))
        }

        if let payload = try? ShionJSONValue.encodeModel(sample.sampleAudit) {
            store.apply(ServerEnvelope(v: "1.0", cursor: "cur_2", timestamp: now, type: .auditRecorded, payload: payload))
        }

        for (index, card) in sample.cards.enumerated() {
            if let payload = try? ShionJSONValue.encodeModel(card) {
                store.apply(ServerEnvelope(v: "1.0", cursor: "cur_card_\(index)", timestamp: now, type: .cardUpserted, payload: payload))
            }
        }

        for (index, thread) in sample.formalThreads.enumerated() {
            if let payload = try? ShionJSONValue.encodeModel(thread) {
                store.apply(ServerEnvelope(v: "1.0", cursor: "cur_thr_\(index)", timestamp: thread.updatedAt, type: .threadUpdated, payload: payload))
            }
        }

        let compareTurnKey = ShionBranchKey(
            threadId: sample.multiModelTurn.threadId,
            branchId: sample.multiModelTurn.branchId
        )
        store.turnsByBranch[compareTurnKey] = [sample.multiModelTurn]

        if let payload = try? ShionJSONValue.encodeModel(sample.scratchThread) {
            store.apply(
                ServerEnvelope(
                    v: "1.0",
                    cursor: "cur_scratch_1",
                    timestamp: sample.scratchThread.updatedAt,
                    type: .threadUpdated,
                    payload: payload
                )
            )
        }
        let scratchKey = ShionBranchKey(
            threadId: sample.scratchTurn.threadId,
            branchId: sample.scratchTurn.branchId
        )
        store.turnsByBranch[scratchKey] = [sample.scratchTurn]

        store.selectedThreadId = sample.formalThreads.first?.threadId ?? "thr-preview-1"

        for (index, watch) in sample.watches.enumerated() {
            if let payload = try? ShionJSONValue.encodeModel(watch) {
                store.apply(ServerEnvelope(v: "1.0", cursor: "cur_watch_\(index)", timestamp: watch.updatedAt, type: .watchUpserted, payload: payload))
            }
        }

        for (index, doc) in sample.referenceDocs.enumerated() {
            if let payload = try? ShionJSONValue.encodeModel(doc) {
                store.apply(ServerEnvelope(v: "1.0", cursor: "cur_doc_\(index)", timestamp: doc.indexedAt, type: .shelfIndexed, payload: payload))
            }
        }

        return store
    }
}
