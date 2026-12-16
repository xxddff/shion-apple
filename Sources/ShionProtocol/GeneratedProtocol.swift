// AUTO-GENERATED FROM protocol/shion-protocol.schema.json — DO NOT EDIT MANUALLY
// Run `python3 scripts/codegen_swift.py` to regenerate.

import Foundation

/// Arbitrary JSON value container used for polymorphic envelope payloads.
public enum ShionJSONValue: Codable, Sendable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case object([String: ShionJSONValue])
    case array([ShionJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let obj = try? container.decode([String: ShionJSONValue].self) {
            self = .object(obj)
        } else if let arr = try? container.decode([ShionJSONValue].self) {
            self = .array(arr)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .object(let o): try container.encode(o)
        case .array(let a): try container.encode(a)
        case .null: try container.encodeNil()
        }
    }

    public static func encodeModel<T: Encodable>(_ value: T, encoder: JSONEncoder = JSONEncoder()) throws -> ShionJSONValue {
        let data = try encoder.encode(value)
        return try JSONDecoder().decode(ShionJSONValue.self, from: data)
    }

    public func decodeModel<T: Decodable>(_ type: T.Type, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try decoder.decode(T.self, from: data)
    }
}

public enum ClientPlatform: String, Codable, Sendable, Equatable, CaseIterable {
    case macos = "macos"
    case ios = "ios"
    case ipados = "ipados"
}

public enum DomainTag: String, Codable, Sendable, Equatable, CaseIterable {
    case research = "research"
    case academicAdmin = "academic_admin"
    case points = "points"
    case tooling = "tooling"
    case general = "general"
}

/// Logical model slot routed via ACP subscription harnesses or Azure API.
public enum ModelSlotId: String, Codable, Sendable, Equatable, CaseIterable {
    case auto = "auto"
    case gptCodex = "gpt-codex"
    case gpt63Astra = "gpt-6.3-astra"
    case claudeOpus = "claude-opus"
    case claudeSonnet = "claude-sonnet"
    case geminiNeon = "gemini-neon"
    case geminiCarbon = "gemini-carbon"
    case geminiHydrogen = "gemini-hydrogen"
    case azureTriage = "azure-triage"
}

/// 4-tier autonomy classification for incoming events.
public enum AutonomyTier: String, Codable, Sendable, Equatable, CaseIterable {
    case tier1SilentReversible = "tier1_silent_reversible"
    case tier2MicroAsk = "tier2_micro_ask"
    case tier3PrebakedProposal = "tier3_prebaked_proposal"
    case tier4DiscussionInvite = "tier4_discussion_invite"
}

/// Drives macOS MenuBar icon indicator and iOS status badge.
public enum ShionPresenceState: String, Codable, Sendable, Equatable, CaseIterable {
    case idle = "idle"
    case working = "working"
    case awaitingDecision = "awaiting_decision"
    case focusDnd = "focus_dnd"
    case degraded = "degraded"
}

public enum ClientEnvelopeType: String, Codable, Sendable, Equatable, CaseIterable {
    case clientHello = "client.hello"
    case threadCreate = "thread.create"
    case threadPrompt = "thread.prompt"
    case threadSteer = "thread.steer"
    case threadAbort = "thread.abort"
    case threadFork = "thread.fork"
    case threadPin = "thread.pin"
    case threadArchive = "thread.archive"
    case cardResolve = "card.resolve"
    case auditUndo = "audit.undo"
    case watchControl = "watch.control"
    case shelfRegister = "shelf.register"
}

/// Frames sent from Apple native client to Shion Server over WebSocket (or REST fallback for background APNs actions).
public struct ClientEnvelope: Codable, Sendable, Equatable {
    public let v: String
    /// Client-generated UUID for request correlation and idempotency.
    public let id: String
    public let timestamp: String
    public let type: ClientEnvelopeType
    public let payload: ShionJSONValue

    public init(v: String, id: String, timestamp: String, type: ClientEnvelopeType, payload: ShionJSONValue) {
        self.v = v
        self.id = id
        self.timestamp = timestamp
        self.type = type
        self.payload = payload
    }

    public enum CodingKeys: String, CodingKey {
        case v = "v"
        case id = "id"
        case timestamp = "timestamp"
        case type = "type"
        case payload = "payload"
    }
}

public enum ClientHelloPayloadApnsEnvironment: String, Codable, Sendable, Equatable, CaseIterable {
    case development = "development"
    case production = "production"
}

public struct ClientHelloPayload: Codable, Sendable, Equatable {
    public let deviceId: String
    public let platform: ClientPlatform
    public let appVersion: String
    /// Hex-encoded APNs token for actionable push notifications.
    public let apnsDeviceToken: String?
    public let apnsEnvironment: ClientHelloPayloadApnsEnvironment?
    /// Monotonic server event cursor for catch-up replay after reconnect.
    public let lastEventCursor: String?

    public init(deviceId: String, platform: ClientPlatform, appVersion: String, apnsDeviceToken: String? = nil, apnsEnvironment: ClientHelloPayloadApnsEnvironment? = nil, lastEventCursor: String? = nil) {
        self.deviceId = deviceId
        self.platform = platform
        self.appVersion = appVersion
        self.apnsDeviceToken = apnsDeviceToken
        self.apnsEnvironment = apnsEnvironment
        self.lastEventCursor = lastEventCursor
    }

    public enum CodingKeys: String, CodingKey {
        case deviceId = "device_id"
        case platform = "platform"
        case appVersion = "app_version"
        case apnsDeviceToken = "apns_device_token"
        case apnsEnvironment = "apns_environment"
        case lastEventCursor = "last_event_cursor"
    }
}

public enum AttachmentRefSourceHint: String, Codable, Sendable, Equatable, CaseIterable {
    case shareSheet = "share_sheet"
    case dragDrop = "drag_drop"
    case voiceMemo = "voice_memo"
    case screenshot = "screenshot"
    case referenceShelf = "reference_shelf"
}

public struct AttachmentRef: Codable, Sendable, Equatable {
    public let attachmentId: String
    public let filename: String
    public let mimeType: String
    public let sizeBytes: Int
    public let sha256: String?
    public let sourceHint: AttachmentRefSourceHint?

    public init(attachmentId: String, filename: String, mimeType: String, sizeBytes: Int, sha256: String? = nil, sourceHint: AttachmentRefSourceHint? = nil) {
        self.attachmentId = attachmentId
        self.filename = filename
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
        self.sourceHint = sourceHint
    }

    public enum CodingKeys: String, CodingKey {
        case attachmentId = "attachment_id"
        case filename = "filename"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case sha256 = "sha256"
        case sourceHint = "source_hint"
    }
}

/// scratch threads auto-hide after 12h of inactivity while still distilling conclusions to Hindsight; pinned threads persist in sidebar.
public enum ThreadCreatePayloadMode: String, Codable, Sendable, Equatable, CaseIterable {
    case scratch = "scratch"
    case pinned = "pinned"
}

public struct ThreadCreatePayload: Codable, Sendable, Equatable {
    /// scratch threads auto-hide after 12h of inactivity while still distilling conclusions to Hindsight; pinned threads persist in sidebar.
    public let mode: ThreadCreatePayloadMode
    public let title: String?
    public let domain: DomainTag?
    public let primaryModel: ModelSlotId?
    public let initialPrompt: String?
    public let attachments: [AttachmentRef]?

    public init(mode: ThreadCreatePayloadMode, title: String? = nil, domain: DomainTag? = nil, primaryModel: ModelSlotId? = nil, initialPrompt: String? = nil, attachments: [AttachmentRef]? = nil) {
        self.mode = mode
        self.title = title
        self.domain = domain
        self.primaryModel = primaryModel
        self.initialPrompt = initialPrompt
        self.attachments = attachments
    }

    public enum CodingKeys: String, CodingKey {
        case mode = "mode"
        case title = "title"
        case domain = "domain"
        case primaryModel = "primary_model"
        case initialPrompt = "initial_prompt"
        case attachments = "attachments"
    }
}

public struct ThreadPromptPayload: Codable, Sendable, Equatable {
    public let threadId: String
    /// Targets a specific fork branch in Pi's JSONL session tree; defaults to active head.
    public let branchId: String?
    public let content: String
    public let modelOverride: ModelSlotId?
    /// When non-empty (e.g. ['claude-opus', 'gpt-codex', 'gemini-neon']), runs parallel perspectives and synthesizes agreement/divergence.
    public let compareModels: [ModelSlotId]?
    public let attachments: [AttachmentRef]?

    public init(threadId: String, branchId: String? = nil, content: String, modelOverride: ModelSlotId? = nil, compareModels: [ModelSlotId]? = nil, attachments: [AttachmentRef]? = nil) {
        self.threadId = threadId
        self.branchId = branchId
        self.content = content
        self.modelOverride = modelOverride
        self.compareModels = compareModels
        self.attachments = attachments
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case branchId = "branch_id"
        case content = "content"
        case modelOverride = "model_override"
        case compareModels = "compare_models"
        case attachments = "attachments"
    }
}

public struct ThreadSteerPayload: Codable, Sendable, Equatable {
    public let threadId: String
    /// Mid-turn steering injected into Pi AgentSession queue.
    public let instruction: String

    public init(threadId: String, instruction: String) {
        self.threadId = threadId
        self.instruction = instruction
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case instruction = "instruction"
    }
}

public struct ThreadAbortPayload: Codable, Sendable, Equatable {
    public let threadId: String

    public init(threadId: String) {
        self.threadId = threadId
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
    }
}

public struct ThreadForkPayload: Codable, Sendable, Equatable {
    public let threadId: String
    public let fromEntryId: String
    public let branchLabel: String?

    public init(threadId: String, fromEntryId: String, branchLabel: String? = nil) {
        self.threadId = threadId
        self.fromEntryId = fromEntryId
        self.branchLabel = branchLabel
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case fromEntryId = "from_entry_id"
        case branchLabel = "branch_label"
    }
}

public struct ThreadPinPayload: Codable, Sendable, Equatable {
    public let threadId: String
    public let pinned: Bool
    public let title: String?
    public let domain: DomainTag?

    public init(threadId: String, pinned: Bool, title: String? = nil, domain: DomainTag? = nil) {
        self.threadId = threadId
        self.pinned = pinned
        self.title = title
        self.domain = domain
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case pinned = "pinned"
        case title = "title"
        case domain = "domain"
    }
}

public struct ThreadArchivePayload: Codable, Sendable, Equatable {
    public let threadId: String

    public init(threadId: String) {
        self.threadId = threadId
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
    }
}

public enum CardResolvePayloadResolution: String, Codable, Sendable, Equatable, CaseIterable {
    case selectOption = "select_option"
    case approve = "approve"
    case reject = "reject"
    case snooze = "snooze"
    case upgradeToThread = "upgrade_to_thread"
}

/// Identical payload used over WebSocket and over background REST POST /api/v1/cards/{card_id}/resolve from iOS/macOS APNs lock-screen actions.
public struct CardResolvePayload: Codable, Sendable, Equatable {
    public let cardId: String
    /// Optional correlation ID when resolving a suspended Pi ctx.ui extension_ui_request.
    public let piUiRequestId: String?
    public let resolution: CardResolvePayloadResolution
    public let selectedOptionIds: [String]?
    public let userNote: String?
    /// When true (or on rejection with reason), triggers Hindsight Retain + Reflect to update Mental Models.
    public let rememberPreference: Bool?
    public let snoozeUntil: String?

    public init(cardId: String, piUiRequestId: String? = nil, resolution: CardResolvePayloadResolution, selectedOptionIds: [String]? = nil, userNote: String? = nil, rememberPreference: Bool? = nil, snoozeUntil: String? = nil) {
        self.cardId = cardId
        self.piUiRequestId = piUiRequestId
        self.resolution = resolution
        self.selectedOptionIds = selectedOptionIds
        self.userNote = userNote
        self.rememberPreference = rememberPreference
        self.snoozeUntil = snoozeUntil
    }

    public enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case piUiRequestId = "pi_ui_request_id"
        case resolution = "resolution"
        case selectedOptionIds = "selected_option_ids"
        case userNote = "user_note"
        case rememberPreference = "remember_preference"
        case snoozeUntil = "snooze_until"
    }
}

public struct AuditUndoPayload: Codable, Sendable, Equatable {
    public let auditId: String
    /// Optional feedback fed into Hindsight Mental Models so Shion avoids repeating the mistake.
    public let reason: String?

    public init(auditId: String, reason: String? = nil) {
        self.auditId = auditId
        self.reason = reason
    }

    public enum CodingKeys: String, CodingKey {
        case auditId = "audit_id"
        case reason = "reason"
    }
}

public enum WatchControlPayloadOperation: String, Codable, Sendable, Equatable, CaseIterable {
    case pause = "pause"
    case resume = "resume"
    case cancel = "cancel"
    case checkNow = "check_now"
    case advanceStage = "advance_stage"
}

public struct WatchControlPayload: Codable, Sendable, Equatable {
    public let watchId: String
    public let operation: WatchControlPayloadOperation
    public let targetStageId: String?

    public init(watchId: String, operation: WatchControlPayloadOperation, targetStageId: String? = nil) {
        self.watchId = watchId
        self.operation = operation
        self.targetStageId = targetStageId
    }

    public enum CodingKeys: String, CodingKey {
        case watchId = "watch_id"
        case operation = "operation"
        case targetStageId = "target_stage_id"
    }
}

public enum ShelfRegisterPayloadCategory: String, Codable, Sendable, Equatable, CaseIterable {
    case universityHandbook = "university_handbook"
    case courseTimetable = "course_timetable"
    case societyTemplate = "society_template"
    case pointCardProfile = "point_card_profile"
    case otherAnchor = "other_anchor"
}

public struct ShelfRegisterPayload: Codable, Sendable, Equatable {
    public let attachmentId: String
    public let title: String
    public let category: ShelfRegisterPayloadCategory
    public let validFrom: String?
    public let validUntil: String?
    public let notes: String?

    public init(attachmentId: String, title: String, category: ShelfRegisterPayloadCategory, validFrom: String? = nil, validUntil: String? = nil, notes: String? = nil) {
        self.attachmentId = attachmentId
        self.title = title
        self.category = category
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.notes = notes
    }

    public enum CodingKeys: String, CodingKey {
        case attachmentId = "attachment_id"
        case title = "title"
        case category = "category"
        case validFrom = "valid_from"
        case validUntil = "valid_until"
        case notes = "notes"
    }
}

public enum ServerEnvelopeType: String, Codable, Sendable, Equatable, CaseIterable {
    case serverWelcome = "server.welcome"
    case serverPresence = "server.presence"
    case serverError = "server.error"
    case threadStream = "thread.stream"
    case threadUpdated = "thread.updated"
    case cardUpserted = "card.upserted"
    case cardResolved = "card.resolved"
    case auditRecorded = "audit.recorded"
    case auditUndone = "audit.undone"
    case watchUpserted = "watch.upserted"
    case shelfIndexed = "shelf.indexed"
}

/// Frames pushed from Shion Server to Apple native client over WebSocket.
public struct ServerEnvelope: Codable, Sendable, Equatable {
    public let v: String
    /// Monotonic server event sequence cursor.
    public let cursor: String
    /// Matches ClientEnvelope.id when responding directly to a client request.
    public let replyTo: String?
    public let timestamp: String
    public let type: ServerEnvelopeType
    public let payload: ShionJSONValue

    public init(v: String, cursor: String, replyTo: String? = nil, timestamp: String, type: ServerEnvelopeType, payload: ShionJSONValue) {
        self.v = v
        self.cursor = cursor
        self.replyTo = replyTo
        self.timestamp = timestamp
        self.type = type
        self.payload = payload
    }

    public enum CodingKeys: String, CodingKey {
        case v = "v"
        case cursor = "cursor"
        case replyTo = "reply_to"
        case timestamp = "timestamp"
        case type = "type"
        case payload = "payload"
    }
}

public enum ModelSlotStatusProvider: String, Codable, Sendable, Equatable, CaseIterable {
    case openaiAcp = "openai_acp"
    case anthropicAcp = "anthropic_acp"
    case googleAcp = "google_acp"
    case azureApi = "azure_api"
}

public struct ModelSlotStatus: Codable, Sendable, Equatable {
    public let slotId: ModelSlotId
    public let displayName: String
    public let provider: ModelSlotStatusProvider
    public let available: Bool
    /// Optional window usage or auth expiry warning.
    public let quotaNote: String?

    public init(slotId: ModelSlotId, displayName: String, provider: ModelSlotStatusProvider, available: Bool, quotaNote: String? = nil) {
        self.slotId = slotId
        self.displayName = displayName
        self.provider = provider
        self.available = available
        self.quotaNote = quotaNote
    }

    public enum CodingKeys: String, CodingKey {
        case slotId = "slot_id"
        case displayName = "display_name"
        case provider = "provider"
        case available = "available"
        case quotaNote = "quota_note"
    }
}

public struct ServerWelcomePayload: Codable, Sendable, Equatable {
    public let presence: ShionPresenceState
    public let pendingCardCount: Int
    public let activeWatchCount: Int
    public let recentUndoableCount: Int?
    public let models: [ModelSlotStatus]

    public init(presence: ShionPresenceState, pendingCardCount: Int, activeWatchCount: Int, recentUndoableCount: Int? = nil, models: [ModelSlotStatus]) {
        self.presence = presence
        self.pendingCardCount = pendingCardCount
        self.activeWatchCount = activeWatchCount
        self.recentUndoableCount = recentUndoableCount
        self.models = models
    }

    public enum CodingKeys: String, CodingKey {
        case presence = "presence"
        case pendingCardCount = "pending_card_count"
        case activeWatchCount = "active_watch_count"
        case recentUndoableCount = "recent_undoable_count"
        case models = "models"
    }
}

public struct ServerPresencePayload: Codable, Sendable, Equatable {
    public let presence: ShionPresenceState
    public let statusLine: String?
    public let focusUntil: String?

    public init(presence: ShionPresenceState, statusLine: String? = nil, focusUntil: String? = nil) {
        self.presence = presence
        self.statusLine = statusLine
        self.focusUntil = focusUntil
    }

    public enum CodingKeys: String, CodingKey {
        case presence = "presence"
        case statusLine = "status_line"
        case focusUntil = "focus_until"
    }
}

public struct ServerErrorPayload: Codable, Sendable, Equatable {
    public let code: String
    public let message: String
    public let recoverable: Bool

    public init(code: String, message: String, recoverable: Bool) {
        self.code = code
        self.message = message
        self.recoverable = recoverable
    }

    public enum CodingKeys: String, CodingKey {
        case code = "code"
        case message = "message"
        case recoverable = "recoverable"
    }
}

public enum ThreadStreamPayloadEventKind: String, Codable, Sendable, Equatable, CaseIterable {
    case textDelta = "text_delta"
    case thinkingDelta = "thinking_delta"
    case toolCallStart = "tool_call_start"
    case toolCallEnd = "tool_call_end"
    case memoryRecalled = "memory_recalled"
    case compactionUpdated = "compaction_updated"
    case turnComplete = "turn_complete"
}

public struct ThreadStreamPayload: Codable, Sendable, Equatable {
    public let threadId: String
    public let branchId: String
    public let turnId: String
    public let entryId: String?
    public let modelId: ModelSlotId
    public let eventKind: ThreadStreamPayloadEventKind
    public let delta: String?
    public let toolName: String?
    public let toolSummary: String?
    public let recalledFactsCount: Int?

    public init(threadId: String, branchId: String, turnId: String, entryId: String? = nil, modelId: ModelSlotId, eventKind: ThreadStreamPayloadEventKind, delta: String? = nil, toolName: String? = nil, toolSummary: String? = nil, recalledFactsCount: Int? = nil) {
        self.threadId = threadId
        self.branchId = branchId
        self.turnId = turnId
        self.entryId = entryId
        self.modelId = modelId
        self.eventKind = eventKind
        self.delta = delta
        self.toolName = toolName
        self.toolSummary = toolSummary
        self.recalledFactsCount = recalledFactsCount
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case branchId = "branch_id"
        case turnId = "turn_id"
        case entryId = "entry_id"
        case modelId = "model_id"
        case eventKind = "event_kind"
        case delta = "delta"
        case toolName = "tool_name"
        case toolSummary = "tool_summary"
        case recalledFactsCount = "recalled_facts_count"
    }
}

public struct ThreadBranchInfo: Codable, Sendable, Equatable {
    public let branchId: String
    public let label: String
    public let headEntryId: String
    public let parentEntryId: String?

    public init(branchId: String, label: String, headEntryId: String, parentEntryId: String? = nil) {
        self.branchId = branchId
        self.label = label
        self.headEntryId = headEntryId
        self.parentEntryId = parentEntryId
    }

    public enum CodingKeys: String, CodingKey {
        case branchId = "branch_id"
        case label = "label"
        case headEntryId = "head_entry_id"
        case parentEntryId = "parent_entry_id"
    }
}

public enum ThreadSummaryMode: String, Codable, Sendable, Equatable, CaseIterable {
    case scratch = "scratch"
    case pinned = "pinned"
}

public struct ThreadSummary: Codable, Sendable, Equatable {
    public let threadId: String
    public let mode: ThreadSummaryMode
    public let title: String
    public let domain: DomainTag
    /// Editable rolling consensus summary produced by Pi compaction hook.
    public let pinnedConsensusSummary: String?
    /// Present when this thread was instantiated by tapping 'Expand to Thread' on a ShionCard.
    public let originCardId: String?
    public let activeBranchId: String
    public let branches: [ThreadBranchInfo]?
    public let autoArchiveAt: String?
    public let updatedAt: String

    public init(threadId: String, mode: ThreadSummaryMode, title: String, domain: DomainTag, pinnedConsensusSummary: String? = nil, originCardId: String? = nil, activeBranchId: String, branches: [ThreadBranchInfo]? = nil, autoArchiveAt: String? = nil, updatedAt: String) {
        self.threadId = threadId
        self.mode = mode
        self.title = title
        self.domain = domain
        self.pinnedConsensusSummary = pinnedConsensusSummary
        self.originCardId = originCardId
        self.activeBranchId = activeBranchId
        self.branches = branches
        self.autoArchiveAt = autoArchiveAt
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case mode = "mode"
        case title = "title"
        case domain = "domain"
        case pinnedConsensusSummary = "pinned_consensus_summary"
        case originCardId = "origin_card_id"
        case activeBranchId = "active_branch_id"
        case branches = "branches"
        case autoArchiveAt = "auto_archive_at"
        case updatedAt = "updated_at"
    }
}

public struct CardOption: Codable, Sendable, Equatable {
    public let optionId: String
    public let label: String
    public let subtitle: String?
    public let recommended: Bool?
    /// Human-readable preview of the exact state mutation that will execute if selected.
    public let effectPreview: String?

    public init(optionId: String, label: String, subtitle: String? = nil, recommended: Bool? = nil, effectPreview: String? = nil) {
        self.optionId = optionId
        self.label = label
        self.subtitle = subtitle
        self.recommended = recommended
        self.effectPreview = effectPreview
    }

    public enum CodingKeys: String, CodingKey {
        case optionId = "option_id"
        case label = "label"
        case subtitle = "subtitle"
        case recommended = "recommended"
        case effectPreview = "effect_preview"
    }
}

public enum EvidenceCiteSourceType: String, Codable, Sendable, Equatable, CaseIterable {
    case email = "email"
    case omnifocus = "omnifocus"
    case icloudCalendar = "icloud_calendar"
    case audioRecording = "audio_recording"
    case referenceShelf = "reference_shelf"
    case zotero = "zotero"
    case notion = "notion"
    case webResearch = "web_research"
}

public struct EvidenceCite: Codable, Sendable, Equatable {
    public let sourceType: EvidenceCiteSourceType
    public let label: String
    public let snippet: String?
    /// For audio citations, e.g. '14:22-15:08 (Astra Fine-Listen Verified)'.
    public let timestampRange: String?
    public let deepLink: String?

    public init(sourceType: EvidenceCiteSourceType, label: String, snippet: String? = nil, timestampRange: String? = nil, deepLink: String? = nil) {
        self.sourceType = sourceType
        self.label = label
        self.snippet = snippet
        self.timestampRange = timestampRange
        self.deepLink = deepLink
    }

    public enum CodingKeys: String, CodingKey {
        case sourceType = "source_type"
        case label = "label"
        case snippet = "snippet"
        case timestampRange = "timestamp_range"
        case deepLink = "deep_link"
    }
}

public struct ExtensionPermissionManifest: Codable, Sendable, Equatable {
    public let networkDomains: [String]
    public let mcpTools: [String]
    public let eventSubscriptions: [String]
    public let writesExternalState: Bool

    public init(networkDomains: [String], mcpTools: [String], eventSubscriptions: [String], writesExternalState: Bool) {
        self.networkDomains = networkDomains
        self.mcpTools = mcpTools
        self.eventSubscriptions = eventSubscriptions
        self.writesExternalState = writesExternalState
    }

    public enum CodingKeys: String, CodingKey {
        case networkDomains = "network_domains"
        case mcpTools = "mcp_tools"
        case eventSubscriptions = "event_subscriptions"
        case writesExternalState = "writes_external_state"
    }
}

public enum ShionCardKind: String, Codable, Sendable, Equatable, CaseIterable {
    case microAsk = "micro_ask"
    case proposal = "proposal"
    case discussionInvite = "discussion_invite"
    case extensionApproval = "extension_approval"
}

public enum ShionCardPriority: String, Codable, Sendable, Equatable, CaseIterable {
    case normal = "normal"
    case high = "high"
    case timeSensitive = "time_sensitive"
}

public enum ShionCardStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case pending = "pending"
    case resolved = "resolved"
    case snoozed = "snoozed"
    case expired = "expired"
    case upgradedToThread = "upgraded_to_thread"
}

/// Unified actionable card in Shion's Inbox. Never creates a chat Thread unless the user explicitly chooses 'upgrade_to_thread'.
public struct ShionCard: Codable, Sendable, Equatable {
    public let cardId: String
    public let piUiRequestId: String?
    public let kind: ShionCardKind
    public let domain: DomainTag
    public let priority: ShionCardPriority?
    public let status: ShionCardStatus
    public let title: String
    public let summary: String
    /// Concise trigger explanation showing why this card surfaced now.
    public let whyNow: String?
    public let options: [CardOption]?
    public let evidence: [EvidenceCite]?
    /// Optional rich breakdown, comparison table, or unified diff (for formatting checks and extension_approval).
    public let markdownDetail: String?
    public let extensionManifest: ExtensionPermissionManifest?
    public let extensionTestPassed: Bool?
    public let spawnedThreadId: String?
    public let dueBy: String?
    public let createdAt: String

    public init(cardId: String, piUiRequestId: String? = nil, kind: ShionCardKind, domain: DomainTag, priority: ShionCardPriority? = nil, status: ShionCardStatus, title: String, summary: String, whyNow: String? = nil, options: [CardOption]? = nil, evidence: [EvidenceCite]? = nil, markdownDetail: String? = nil, extensionManifest: ExtensionPermissionManifest? = nil, extensionTestPassed: Bool? = nil, spawnedThreadId: String? = nil, dueBy: String? = nil, createdAt: String) {
        self.cardId = cardId
        self.piUiRequestId = piUiRequestId
        self.kind = kind
        self.domain = domain
        self.priority = priority
        self.status = status
        self.title = title
        self.summary = summary
        self.whyNow = whyNow
        self.options = options
        self.evidence = evidence
        self.markdownDetail = markdownDetail
        self.extensionManifest = extensionManifest
        self.extensionTestPassed = extensionTestPassed
        self.spawnedThreadId = spawnedThreadId
        self.dueBy = dueBy
        self.createdAt = createdAt
    }

    public enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case piUiRequestId = "pi_ui_request_id"
        case kind = "kind"
        case domain = "domain"
        case priority = "priority"
        case status = "status"
        case title = "title"
        case summary = "summary"
        case whyNow = "why_now"
        case options = "options"
        case evidence = "evidence"
        case markdownDetail = "markdown_detail"
        case extensionManifest = "extension_manifest"
        case extensionTestPassed = "extension_test_passed"
        case spawnedThreadId = "spawned_thread_id"
        case dueBy = "due_by"
        case createdAt = "created_at"
    }
}

public enum SilentAuditEntryTargetSystem: String, Codable, Sendable, Equatable, CaseIterable {
    case omnifocus = "omnifocus"
    case icloudShionSubcalendar = "icloud_shion_subcalendar"
    case watchRegistry = "watch_registry"
}

public enum SilentAuditEntryActionType: String, Codable, Sendable, Equatable, CaseIterable {
    case inboxFiled = "inbox_filed"
    case taggedTaskCreated = "tagged_task_created"
    case tentativeEventCreated = "tentative_event_created"
    case watchStarted = "watch_started"
}

/// Audit log of Tier-1 silent reversible actions (strictly restricted to OmniFocus Inbox filing, #Shion task creation, and Shion sub-calendar entries).
public struct SilentAuditEntry: Codable, Sendable, Equatable {
    public let auditId: String
    public let targetSystem: SilentAuditEntryTargetSystem
    public let actionType: SilentAuditEntryActionType
    public let summary: String
    public let targetItemId: String?
    public let beforeStateSummary: String?
    public let afterStateSummary: String?
    public let undoAvailable: Bool
    public let undoneAt: String?
    public let createdAt: String

    public init(auditId: String, targetSystem: SilentAuditEntryTargetSystem, actionType: SilentAuditEntryActionType, summary: String, targetItemId: String? = nil, beforeStateSummary: String? = nil, afterStateSummary: String? = nil, undoAvailable: Bool, undoneAt: String? = nil, createdAt: String) {
        self.auditId = auditId
        self.targetSystem = targetSystem
        self.actionType = actionType
        self.summary = summary
        self.targetItemId = targetItemId
        self.beforeStateSummary = beforeStateSummary
        self.afterStateSummary = afterStateSummary
        self.undoAvailable = undoAvailable
        self.undoneAt = undoneAt
        self.createdAt = createdAt
    }

    public enum CodingKeys: String, CodingKey {
        case auditId = "audit_id"
        case targetSystem = "target_system"
        case actionType = "action_type"
        case summary = "summary"
        case targetItemId = "target_item_id"
        case beforeStateSummary = "before_state_summary"
        case afterStateSummary = "after_state_summary"
        case undoAvailable = "undo_available"
        case undoneAt = "undone_at"
        case createdAt = "created_at"
    }
}

public enum WatchStageStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case completed = "completed"
    case active = "active"
    case upcoming = "upcoming"
    case skipped = "skipped"
}

public struct WatchStage: Codable, Sendable, Equatable {
    public let stageId: String
    public let label: String
    public let status: WatchStageStatus
    public let expectedDate: String?
    public let completedAt: String?

    public init(stageId: String, label: String, status: WatchStageStatus, expectedDate: String? = nil, completedAt: String? = nil) {
        self.stageId = stageId
        self.label = label
        self.status = status
        self.expectedDate = expectedDate
        self.completedAt = completedAt
    }

    public enum CodingKeys: String, CodingKey {
        case stageId = "stage_id"
        case label = "label"
        case status = "status"
        case expectedDate = "expected_date"
        case completedAt = "completed_at"
    }
}

public enum LongHorizonWatchStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case watching = "watching"
    case actionNeeded = "action_needed"
    case paused = "paused"
    case completed = "completed"
    case cancelled = "cancelled"
}

/// Backed by @earendil-works/pi-durable checkpoints. Tracks multi-month sagas like academic journal submissions or monthly point tiers.
public struct LongHorizonWatch: Codable, Sendable, Equatable {
    public let watchId: String
    public let domain: DomainTag
    public let title: String
    public let status: LongHorizonWatchStatus
    public let stages: [WatchStage]
    /// Human-readable event or fallback timer conditions that wake this watch.
    public let wakeConditions: [String]
    public let linkedOmnifocusTaskId: String?
    public let lastCheckedAt: String?
    public let nextFallbackCheckAt: String?
    public let updatedAt: String

    public init(watchId: String, domain: DomainTag, title: String, status: LongHorizonWatchStatus, stages: [WatchStage], wakeConditions: [String], linkedOmnifocusTaskId: String? = nil, lastCheckedAt: String? = nil, nextFallbackCheckAt: String? = nil, updatedAt: String) {
        self.watchId = watchId
        self.domain = domain
        self.title = title
        self.status = status
        self.stages = stages
        self.wakeConditions = wakeConditions
        self.linkedOmnifocusTaskId = linkedOmnifocusTaskId
        self.lastCheckedAt = lastCheckedAt
        self.nextFallbackCheckAt = nextFallbackCheckAt
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case watchId = "watch_id"
        case domain = "domain"
        case title = "title"
        case status = "status"
        case stages = "stages"
        case wakeConditions = "wake_conditions"
        case linkedOmnifocusTaskId = "linked_omnifocus_task_id"
        case lastCheckedAt = "last_checked_at"
        case nextFallbackCheckAt = "next_fallback_check_at"
        case updatedAt = "updated_at"
    }
}

public enum ReferenceDocumentCategory: String, Codable, Sendable, Equatable, CaseIterable {
    case universityHandbook = "university_handbook"
    case courseTimetable = "course_timetable"
    case societyTemplate = "society_template"
    case pointCardProfile = "point_card_profile"
    case otherAnchor = "other_anchor"
}

public struct ReferenceDocument: Codable, Sendable, Equatable {
    public let docId: String
    public let title: String
    public let category: ReferenceDocumentCategory
    public let validFrom: String?
    public let validUntil: String?
    /// Number of structured deadline/rule anchors extracted for Set-Diff Reconciliation.
    public let extractedAnchorsCount: Int
    public let indexedAt: String

    public init(docId: String, title: String, category: ReferenceDocumentCategory, validFrom: String? = nil, validUntil: String? = nil, extractedAnchorsCount: Int, indexedAt: String) {
        self.docId = docId
        self.title = title
        self.category = category
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.extractedAnchorsCount = extractedAnchorsCount
        self.indexedAt = indexedAt
    }

    public enum CodingKeys: String, CodingKey {
        case docId = "doc_id"
        case title = "title"
        case category = "category"
        case validFrom = "valid_from"
        case validUntil = "valid_until"
        case extractedAnchorsCount = "extracted_anchors_count"
        case indexedAt = "indexed_at"
    }
}

public struct ApnsNotificationPayloadApsAlert: Codable, Sendable, Equatable {
    public let title: String
    public let subtitle: String?
    public let body: String

    public init(title: String, subtitle: String? = nil, body: String) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }

    public enum CodingKeys: String, CodingKey {
        case title = "title"
        case subtitle = "subtitle"
        case body = "body"
    }
}

public enum ApnsNotificationPayloadApsCategory: String, Codable, Sendable, Equatable, CaseIterable {
    case shionMicroAsk = "SHION_MICRO_ASK"
    case shionProposal = "SHION_PROPOSAL"
    case shionDiscussion = "SHION_DISCUSSION"
    case shionExtension = "SHION_EXTENSION"
}

public enum ApnsNotificationPayloadApsInterruptionLevel: String, Codable, Sendable, Equatable, CaseIterable {
    case passive = "passive"
    case active = "active"
    case timeSensitive = "time-sensitive"
}

public struct ApnsNotificationPayloadAps: Codable, Sendable, Equatable {
    public let alert: ApnsNotificationPayloadApsAlert
    public let category: ApnsNotificationPayloadApsCategory
    public let threadId: String?
    public let interruptionLevel: ApnsNotificationPayloadApsInterruptionLevel?
    public let mutableContent: Int?

    public init(alert: ApnsNotificationPayloadApsAlert, category: ApnsNotificationPayloadApsCategory, threadId: String? = nil, interruptionLevel: ApnsNotificationPayloadApsInterruptionLevel? = nil, mutableContent: Int? = nil) {
        self.alert = alert
        self.category = category
        self.threadId = threadId
        self.interruptionLevel = interruptionLevel
        self.mutableContent = mutableContent
    }

    public enum CodingKeys: String, CodingKey {
        case alert = "alert"
        case category = "category"
        case threadId = "thread-id"
        case interruptionLevel = "interruption-level"
        case mutableContent = "mutable-content"
    }
}

public enum ApnsNotificationPayloadShionKind: String, Codable, Sendable, Equatable, CaseIterable {
    case microAsk = "micro_ask"
    case proposal = "proposal"
    case discussionInvite = "discussion_invite"
    case extensionApproval = "extension_approval"
}

public struct ApnsNotificationPayloadShionQuickActionsItem: Codable, Sendable, Equatable {
    public let actionIdentifier: String
    public let optionId: String
    public let title: String

    public init(actionIdentifier: String, optionId: String, title: String) {
        self.actionIdentifier = actionIdentifier
        self.optionId = optionId
        self.title = title
    }

    public enum CodingKeys: String, CodingKey {
        case actionIdentifier = "action_identifier"
        case optionId = "option_id"
        case title = "title"
    }
}

public struct ApnsNotificationPayloadShion: Codable, Sendable, Equatable {
    public let cardId: String
    public let piUiRequestId: String?
    public let kind: ApnsNotificationPayloadShionKind
    /// Up to 3 quick options rendered dynamically by iOS Notification Service/Content Extension.
    public let quickActions: [ApnsNotificationPayloadShionQuickActionsItem]

    public init(cardId: String, piUiRequestId: String? = nil, kind: ApnsNotificationPayloadShionKind, quickActions: [ApnsNotificationPayloadShionQuickActionsItem]) {
        self.cardId = cardId
        self.piUiRequestId = piUiRequestId
        self.kind = kind
        self.quickActions = quickActions
    }

    public enum CodingKeys: String, CodingKey {
        case cardId = "card_id"
        case piUiRequestId = "pi_ui_request_id"
        case kind = "kind"
        case quickActions = "quick_actions"
    }
}

/// Compact APNs HTTP/2 payload (<4KB) driving UNNotificationCategory lock-screen actionable buttons on iOS/macOS.
public struct ApnsNotificationPayload: Codable, Sendable, Equatable {
    public let aps: ApnsNotificationPayloadAps
    public let shion: ApnsNotificationPayloadShion

    public init(aps: ApnsNotificationPayloadAps, shion: ApnsNotificationPayloadShion) {
        self.aps = aps
        self.shion = shion
    }

    public enum CodingKeys: String, CodingKey {
        case aps = "aps"
        case shion = "shion"
    }
}
