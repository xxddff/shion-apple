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

public let shionProtocolVersion = "2.0"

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

/// Automatic selection or a provider-qualified ID from the active model catalog.
public struct ModelSlotId: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard value.utf8.count <= 300, value.range(of: "^(?:auto|pi/[a-zA-Z0-9._-]+/[a-zA-Z0-9._+:/-]+)$", options: .regularExpression) == value.startIndex..<value.endIndex else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid model ID"))
        }
        rawValue = value
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public static let auto = Self(rawValue: "auto")
}

/// Autonomy classification for incoming events (all pending tasks/decisions route directly to OmniFocus #Shion).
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
    case insightUpdate = "insight.update"
    case libraryDelete = "library.delete"
    case cardResolve = "card.resolve"
    case auditUndo = "audit.undo"
    case watchControl = "watch.control"
    case shelfRegister = "shelf.register"
    case extCommand = "ext.command"
    case extRpc = "ext.rpc"
    case extConsentResponse = "ext.consent_response"
}

/// Frames sent from Apple native client to Shion Server over WebSocket (or REST fallback).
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
    case vpsLibrary = "vps_library"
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

/// Slot 2 (Composer Context Pill): Local pre-focus window or companion snapshot attached directly to user prompt without an MCP roundtrip.
public struct ContextAttachment: Codable, Sendable, Equatable {
    /// Extension identifier, e.g. 'skysight'.
    public let sourceExtId: String
    public let pillId: String
    public let label: String
    public let iconSymbol: String?
    /// Frozen pre-focus snapshot token captured before QuickAsk stole focus.
    public let snapshotId: String?
    /// When true, server wraps content in untrusted-context prompt-injection guardrails.
    public let untrusted: Bool
    public let contentText: String?
    public let sourceAppBundleId: String?
    public let sourceUrl: String?

    public init(sourceExtId: String, pillId: String, label: String, iconSymbol: String? = nil, snapshotId: String? = nil, untrusted: Bool, contentText: String? = nil, sourceAppBundleId: String? = nil, sourceUrl: String? = nil) {
        self.sourceExtId = sourceExtId
        self.pillId = pillId
        self.label = label
        self.iconSymbol = iconSymbol
        self.snapshotId = snapshotId
        self.untrusted = untrusted
        self.contentText = contentText
        self.sourceAppBundleId = sourceAppBundleId
        self.sourceUrl = sourceUrl
    }

    public enum CodingKeys: String, CodingKey {
        case sourceExtId = "source_ext_id"
        case pillId = "pill_id"
        case label = "label"
        case iconSymbol = "icon_symbol"
        case snapshotId = "snapshot_id"
        case untrusted = "untrusted"
        case contentText = "content_text"
        case sourceAppBundleId = "source_app_bundle_id"
        case sourceUrl = "source_url"
    }
}

public struct TimelineBlockItem: Codable, Sendable, Equatable {
    public let itemId: String
    public let timestampLabel: String
    public let durationLabel: String?
    public let title: String
    public let subtitle: String?
    public let iconSymbol: String?
    public let badge: String?
    public let deepLink: String?

    public init(itemId: String, timestampLabel: String, durationLabel: String? = nil, title: String, subtitle: String? = nil, iconSymbol: String? = nil, badge: String? = nil, deepLink: String? = nil) {
        self.itemId = itemId
        self.timestampLabel = timestampLabel
        self.durationLabel = durationLabel
        self.title = title
        self.subtitle = subtitle
        self.iconSymbol = iconSymbol
        self.badge = badge
        self.deepLink = deepLink
    }

    public enum CodingKeys: String, CodingKey {
        case itemId = "item_id"
        case timestampLabel = "timestamp_label"
        case durationLabel = "duration_label"
        case title = "title"
        case subtitle = "subtitle"
        case iconSymbol = "icon_symbol"
        case badge = "badge"
        case deepLink = "deep_link"
    }
}

public struct KeyValueBlockItem: Codable, Sendable, Equatable {
    public let key: String
    public let value: String
    public let monospaced: Bool?

    public init(key: String, value: String, monospaced: Bool? = nil) {
        self.key = key
        self.value = value
        self.monospaced = monospaced
    }

    public enum CodingKeys: String, CodingKey {
        case key = "key"
        case value = "value"
        case monospaced = "monospaced"
    }
}

public struct DataTableBlockPayload: Codable, Sendable, Equatable {
    public let columns: [String]
    public let rows: [[String]]

    public init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
    }

    public enum CodingKeys: String, CodingKey {
        case columns = "columns"
        case rows = "rows"
    }
}

public enum MetricBlockItemTrend: String, Codable, Sendable, Equatable, CaseIterable {
    case up = "up"
    case down = "down"
    case neutral = "neutral"
}

public struct MetricBlockItem: Codable, Sendable, Equatable {
    public let label: String
    public let value: String
    public let delta: String?
    public let trend: MetricBlockItemTrend?

    public init(label: String, value: String, delta: String? = nil, trend: MetricBlockItemTrend? = nil) {
        self.label = label
        self.value = value
        self.delta = delta
        self.trend = trend
    }

    public enum CodingKeys: String, CodingKey {
        case label = "label"
        case value = "value"
        case delta = "delta"
        case trend = "trend"
    }
}

public enum ShionUIBlockKind: String, Codable, Sendable, Equatable, CaseIterable {
    case timeline = "timeline"
    case keyValueGrid = "key_value_grid"
    case dataTable = "data_table"
    case metricStrip = "metric_strip"
}

/// Slot 3 (Tier-1 Declarative Native UI): Rendered in 100% native SwiftUI across macOS 26 and iOS/iPadOS 26 with 0 WebKit overhead.
public struct ShionUIBlock: Codable, Sendable, Equatable {
    public let blockId: String
    public let kind: ShionUIBlockKind
    public let title: String?
    public let anchorLabel: String?
    public let anchorTime: String?
    public let timelineItems: [TimelineBlockItem]?
    public let keyValues: [KeyValueBlockItem]?
    public let dataTable: DataTableBlockPayload?
    public let metrics: [MetricBlockItem]?

    public init(blockId: String, kind: ShionUIBlockKind, title: String? = nil, anchorLabel: String? = nil, anchorTime: String? = nil, timelineItems: [TimelineBlockItem]? = nil, keyValues: [KeyValueBlockItem]? = nil, dataTable: DataTableBlockPayload? = nil, metrics: [MetricBlockItem]? = nil) {
        self.blockId = blockId
        self.kind = kind
        self.title = title
        self.anchorLabel = anchorLabel
        self.anchorTime = anchorTime
        self.timelineItems = timelineItems
        self.keyValues = keyValues
        self.dataTable = dataTable
        self.metrics = metrics
    }

    public enum CodingKeys: String, CodingKey {
        case blockId = "block_id"
        case kind = "kind"
        case title = "title"
        case anchorLabel = "anchor_label"
        case anchorTime = "anchor_time"
        case timelineItems = "timeline_items"
        case keyValues = "key_values"
        case dataTable = "data_table"
        case metrics = "metrics"
    }
}

public struct McpAppCspPolicy: Codable, Sendable, Equatable {
    public let connectDomains: [String]?
    public let resourceDomains: [String]?
    public let frameDomains: [String]?

    public init(connectDomains: [String]? = nil, resourceDomains: [String]? = nil, frameDomains: [String]? = nil) {
        self.connectDomains = connectDomains
        self.resourceDomains = resourceDomains
        self.frameDomains = frameDomains
    }

    public enum CodingKeys: String, CodingKey {
        case connectDomains = "connect_domains"
        case resourceDomains = "resource_domains"
        case frameDomains = "frame_domains"
    }
}

/// Slot 3 (Tier-2 Dynamic UI Escape Hatch): SEP-1865 ui:// widget mounted on-demand via macOS 26 / iOS 26 native SwiftUI WebView.
public struct McpAppResourceDescriptor: Codable, Sendable, Equatable {
    public let resourceUri: String
    public let sourceExtId: String?
    public let htmlContent: String
    public let csp: McpAppCspPolicy?
    public let toolName: String?
    public let toolInputJson: String?
    public let toolResultJson: String?
    public let preferredHeight: Int?

    public init(resourceUri: String, sourceExtId: String? = nil, htmlContent: String, csp: McpAppCspPolicy? = nil, toolName: String? = nil, toolInputJson: String? = nil, toolResultJson: String? = nil, preferredHeight: Int? = nil) {
        self.resourceUri = resourceUri
        self.sourceExtId = sourceExtId
        self.htmlContent = htmlContent
        self.csp = csp
        self.toolName = toolName
        self.toolInputJson = toolInputJson
        self.toolResultJson = toolResultJson
        self.preferredHeight = preferredHeight
    }

    public enum CodingKeys: String, CodingKey {
        case resourceUri = "resource_uri"
        case sourceExtId = "source_ext_id"
        case htmlContent = "html_content"
        case csp = "csp"
        case toolName = "tool_name"
        case toolInputJson = "tool_input_json"
        case toolResultJson = "tool_result_json"
        case preferredHeight = "preferred_height"
    }
}

public enum FactKind: String, Codable, Sendable, Equatable, CaseIterable {
    case standing = "standing"
    case exception = "exception"
    case proposal = "proposal"
}

public struct FactVersion: Codable, Sendable, Equatable {
    public let revision: Int
    public let kind: FactKind
    public let value: String
    public let startsOn: String
    public let endsOn: String?
    public let recordedAt: String
    public let source: ThreadLocation?

    public init(revision: Int, kind: FactKind, value: String, startsOn: String, endsOn: String? = nil, recordedAt: String, source: ThreadLocation? = nil) {
        self.revision = revision
        self.kind = kind
        self.value = value
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.recordedAt = recordedAt
        self.source = source
    }

    public enum CodingKeys: String, CodingKey {
        case revision = "revision"
        case kind = "kind"
        case value = "value"
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case recordedAt = "recorded_at"
        case source = "source"
    }
}

public struct PersonalFact: Codable, Sendable, Equatable {
    public let factId: String
    public let subject: String
    public let revision: Int
    public let effective: FactVersion?
    public let versions: [FactVersion]

    public init(factId: String, subject: String, revision: Int, effective: FactVersion? = nil, versions: [FactVersion]) {
        self.factId = factId
        self.subject = subject
        self.revision = revision
        self.effective = effective
        self.versions = versions
    }

    public enum CodingKeys: String, CodingKey {
        case factId = "fact_id"
        case subject = "subject"
        case revision = "revision"
        case effective = "effective"
        case versions = "versions"
    }
}

public struct FactUpdate: Codable, Sendable, Equatable {
    public let subject: String
    public let value: String
    public let kind: FactKind
    public let expectedRevision: Int
    public let startsOn: String?
    public let endsOn: String?
    public let source: ThreadLocation?
    public let replacesMemoryId: String?

    public init(subject: String, value: String, kind: FactKind, expectedRevision: Int, startsOn: String? = nil, endsOn: String? = nil, source: ThreadLocation? = nil, replacesMemoryId: String? = nil) {
        self.subject = subject
        self.value = value
        self.kind = kind
        self.expectedRevision = expectedRevision
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.source = source
        self.replacesMemoryId = replacesMemoryId
    }

    public enum CodingKeys: String, CodingKey {
        case subject = "subject"
        case value = "value"
        case kind = "kind"
        case expectedRevision = "expected_revision"
        case startsOn = "starts_on"
        case endsOn = "ends_on"
        case source = "source"
        case replacesMemoryId = "replaces_memory_id"
    }
}

public enum GraphChangeAction: String, Codable, Sendable, Equatable, CaseIterable {
    case createObject = "create_object"
    case link = "link"
    case merge = "merge"
    case correct = "correct"
}

public enum GraphChangeState: String, Codable, Sendable, Equatable, CaseIterable {
    case pending = "pending"
    case accepted = "accepted"
    case dismissed = "dismissed"
    case withdrawn = "withdrawn"
    case stale = "stale"
}

public enum GraphChangeDecision: String, Codable, Sendable, Equatable, CaseIterable {
    case approve = "approve"
    case dismiss = "dismiss"
    case withdraw = "withdraw"
    case restore = "restore"
}

public struct GraphChange: Codable, Sendable, Equatable {
    public let changeId: String
    public let revision: String
    public let action: GraphChangeAction
    public let state: GraphChangeState
    public let origin: ThreadLocation
    public let answerId: String
    public let source: ContextSource
    public let line: Int
    public let before: String
    public let after: String
    public let affected: Int
    public let requires: [String]
    public let createdAt: String
    public let modelId: String
    public let fileRevision: String?
    public let reviewedAt: String?

    public init(changeId: String, revision: String, action: GraphChangeAction, state: GraphChangeState, origin: ThreadLocation, answerId: String, source: ContextSource, line: Int, before: String, after: String, affected: Int, requires: [String], createdAt: String, modelId: String, fileRevision: String? = nil, reviewedAt: String? = nil) {
        self.changeId = changeId
        self.revision = revision
        self.action = action
        self.state = state
        self.origin = origin
        self.answerId = answerId
        self.source = source
        self.line = line
        self.before = before
        self.after = after
        self.affected = affected
        self.requires = requires
        self.createdAt = createdAt
        self.modelId = modelId
        self.fileRevision = fileRevision
        self.reviewedAt = reviewedAt
    }

    public enum CodingKeys: String, CodingKey {
        case changeId = "change_id"
        case revision = "revision"
        case action = "action"
        case state = "state"
        case origin = "origin"
        case answerId = "answer_id"
        case source = "source"
        case line = "line"
        case before = "before"
        case after = "after"
        case affected = "affected"
        case requires = "requires"
        case createdAt = "created_at"
        case modelId = "model_id"
        case fileRevision = "file_revision"
        case reviewedAt = "reviewed_at"
    }
}

public struct GraphChangeDetail: Codable, Sendable, Equatable {
    public let change: GraphChange
    public let reason: String
    public let quote: String
    public let impact: [String]

    public init(change: GraphChange, reason: String, quote: String, impact: [String]) {
        self.change = change
        self.reason = reason
        self.quote = quote
        self.impact = impact
    }

    public enum CodingKeys: String, CodingKey {
        case change = "change"
        case reason = "reason"
        case quote = "quote"
        case impact = "impact"
    }
}

public struct GraphChangeReview: Codable, Sendable, Equatable {
    public let action: GraphChangeDecision
    public let expectedRevision: String

    public init(action: GraphChangeDecision, expectedRevision: String) {
        self.action = action
        self.expectedRevision = expectedRevision
    }

    public enum CodingKeys: String, CodingKey {
        case action = "action"
        case expectedRevision = "expected_revision"
    }
}

public struct GraphEntity: Codable, Sendable, Equatable {
    public let key: String
    public let label: String
    public let category: String
    public let aliases: [String]
    public let changeIds: [String]

    public init(key: String, label: String, category: String, aliases: [String], changeIds: [String]) {
        self.key = key
        self.label = label
        self.category = category
        self.aliases = aliases
        self.changeIds = changeIds
    }

    public enum CodingKeys: String, CodingKey {
        case key = "key"
        case label = "label"
        case category = "category"
        case aliases = "aliases"
        case changeIds = "change_ids"
    }
}

public struct GraphArc: Codable, Sendable, Equatable {
    public let fromKey: String
    public let toKey: String
    public let predicate: String
    public let claimId: String?
    public let changeId: String?

    public init(fromKey: String, toKey: String, predicate: String, claimId: String? = nil, changeId: String? = nil) {
        self.fromKey = fromKey
        self.toKey = toKey
        self.predicate = predicate
        self.claimId = claimId
        self.changeId = changeId
    }

    public enum CodingKeys: String, CodingKey {
        case fromKey = "from_key"
        case toKey = "to_key"
        case predicate = "predicate"
        case claimId = "claim_id"
        case changeId = "change_id"
    }
}

public struct GraphMaintenance: Codable, Sendable, Equatable {
    public let changes: [GraphChange]
    public let entities: [GraphEntity]
    public let arcs: [GraphArc]

    public init(changes: [GraphChange], entities: [GraphEntity], arcs: [GraphArc]) {
        self.changes = changes
        self.entities = entities
        self.arcs = arcs
    }

    public enum CodingKeys: String, CodingKey {
        case changes = "changes"
        case entities = "entities"
        case arcs = "arcs"
    }
}

public enum GraphRelationState: String, Codable, Sendable, Equatable, CaseIterable {
    case pending = "pending"
    case accepted = "accepted"
    case planned = "planned"
    case past = "past"
    case noted = "noted"
    case dismissed = "dismissed"
    case withdrawn = "withdrawn"
}

public enum GraphRelationKind: String, Codable, Sendable, Equatable, CaseIterable {
    case statement = "statement"
    case proposal = "proposal"
}

public enum GraphReviewAction: String, Codable, Sendable, Equatable, CaseIterable {
    case confirm = "confirm"
    case correct = "correct"
    case note = "note"
    case amend = "amend"
    case dismiss = "dismiss"
    case withdraw = "withdraw"
    case restore = "restore"
}

public struct GraphRelation: Codable, Sendable, Equatable {
    public let relationId: String
    public let revision: String
    public let fileId: String
    public let fileRevision: String
    public let line: Int
    public let state: GraphRelationState
    public let kind: GraphRelationKind
    public let subject: String
    public let predicate: String
    public let object: String
    public let recordedAt: String
    public let subjectKey: String?
    public let objectKey: String?
    public let effectiveOn: String?
    public let endsBefore: String?
    public let correction: String?

    public init(relationId: String, revision: String, fileId: String, fileRevision: String, line: Int, state: GraphRelationState, kind: GraphRelationKind, subject: String, predicate: String, object: String, recordedAt: String, subjectKey: String? = nil, objectKey: String? = nil, effectiveOn: String? = nil, endsBefore: String? = nil, correction: String? = nil) {
        self.relationId = relationId
        self.revision = revision
        self.fileId = fileId
        self.fileRevision = fileRevision
        self.line = line
        self.state = state
        self.kind = kind
        self.subject = subject
        self.predicate = predicate
        self.object = object
        self.recordedAt = recordedAt
        self.subjectKey = subjectKey
        self.objectKey = objectKey
        self.effectiveOn = effectiveOn
        self.endsBefore = endsBefore
        self.correction = correction
    }

    public enum CodingKeys: String, CodingKey {
        case relationId = "relation_id"
        case revision = "revision"
        case fileId = "file_id"
        case fileRevision = "file_revision"
        case line = "line"
        case state = "state"
        case kind = "kind"
        case subject = "subject"
        case predicate = "predicate"
        case object = "object"
        case recordedAt = "recorded_at"
        case subjectKey = "subject_key"
        case objectKey = "object_key"
        case effectiveOn = "effective_on"
        case endsBefore = "ends_before"
        case correction = "correction"
    }
}

public struct GraphRelationChange: Codable, Sendable, Equatable {
    public let action: GraphReviewAction
    public let at: String
    public let subject: String
    public let predicate: String
    public let object: String
    public let note: String?

    public init(action: GraphReviewAction, at: String, subject: String, predicate: String, object: String, note: String? = nil) {
        self.action = action
        self.at = at
        self.subject = subject
        self.predicate = predicate
        self.object = object
        self.note = note
    }

    public enum CodingKeys: String, CodingKey {
        case action = "action"
        case at = "at"
        case subject = "subject"
        case predicate = "predicate"
        case object = "object"
        case note = "note"
    }
}

public struct GraphRelationDetail: Codable, Sendable, Equatable {
    public let record: GraphRelation
    public let quote: String
    public let changes: [GraphRelationChange]

    public init(record: GraphRelation, quote: String, changes: [GraphRelationChange]) {
        self.record = record
        self.quote = quote
        self.changes = changes
    }

    public enum CodingKeys: String, CodingKey {
        case record = "record"
        case quote = "quote"
        case changes = "changes"
    }
}

public struct GraphRelationSnapshot: Codable, Sendable, Equatable {
    public let today: String
    public let maintenance: GraphMaintenance?
    public let records: [GraphRelation]
    public let processing: [String]?
    public let failed: [String]?

    public init(today: String, maintenance: GraphMaintenance? = nil, records: [GraphRelation], processing: [String]? = nil, failed: [String]? = nil) {
        self.today = today
        self.maintenance = maintenance
        self.records = records
        self.processing = processing
        self.failed = failed
    }

    public enum CodingKeys: String, CodingKey {
        case today = "today"
        case maintenance = "maintenance"
        case records = "records"
        case processing = "processing"
        case failed = "failed"
    }
}

public struct GraphRelationReview: Codable, Sendable, Equatable {
    public let action: GraphReviewAction
    public let expectedRevision: String
    public let subject: String?
    public let predicate: String?
    public let object: String?
    public let subjectKey: String?
    public let objectKey: String?
    public let effectiveOn: String?
    public let replacesId: String?
    public let replacesRevision: String?
    public let note: String?

    public init(action: GraphReviewAction, expectedRevision: String, subject: String? = nil, predicate: String? = nil, object: String? = nil, subjectKey: String? = nil, objectKey: String? = nil, effectiveOn: String? = nil, replacesId: String? = nil, replacesRevision: String? = nil, note: String? = nil) {
        self.action = action
        self.expectedRevision = expectedRevision
        self.subject = subject
        self.predicate = predicate
        self.object = object
        self.subjectKey = subjectKey
        self.objectKey = objectKey
        self.effectiveOn = effectiveOn
        self.replacesId = replacesId
        self.replacesRevision = replacesRevision
        self.note = note
    }

    public enum CodingKeys: String, CodingKey {
        case action = "action"
        case expectedRevision = "expected_revision"
        case subject = "subject"
        case predicate = "predicate"
        case object = "object"
        case subjectKey = "subject_key"
        case objectKey = "object_key"
        case effectiveOn = "effective_on"
        case replacesId = "replaces_id"
        case replacesRevision = "replaces_revision"
        case note = "note"
    }
}

public struct MemoryExclusion: Codable, Sendable, Equatable {
    public let memoryId: String

    public init(memoryId: String) {
        self.memoryId = memoryId
    }

    public enum CodingKeys: String, CodingKey {
        case memoryId = "memory_id"
    }
}

public struct ThreadLocation: Codable, Sendable, Equatable {
    public let threadId: String
    public let branchId: String
    public let entryId: String?

    public init(threadId: String, branchId: String, entryId: String? = nil) {
        self.threadId = threadId
        self.branchId = branchId
        self.entryId = entryId
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case branchId = "branch_id"
        case entryId = "entry_id"
    }
}

public enum ContextSourceKind: String, Codable, Sendable, Equatable, CaseIterable {
    case thread = "thread"
    case library = "library"
    case memory = "memory"
    case insight = "insight"
    case snapshot = "snapshot"
}

public struct ContextSource: Codable, Sendable, Equatable {
    public let kind: ContextSourceKind
    public let sourceId: String
    public let branchId: String?

    public init(kind: ContextSourceKind, sourceId: String, branchId: String? = nil) {
        self.kind = kind
        self.sourceId = sourceId
        self.branchId = branchId
    }

    public enum CodingKeys: String, CodingKey {
        case kind = "kind"
        case sourceId = "source_id"
        case branchId = "branch_id"
    }
}

public enum ContextReferenceLevel: String, Codable, Sendable, Equatable, CaseIterable {
    case summary = "summary"
    case overview = "overview"
    case excerpt = "excerpt"
}

public struct ContextReference: Codable, Sendable, Equatable {
    public let source: ContextSource
    public let level: ContextReferenceLevel?
    public let entryId: String?
    public let offset: Int?
    public let limit: Int?

    public init(source: ContextSource, level: ContextReferenceLevel? = nil, entryId: String? = nil, offset: Int? = nil, limit: Int? = nil) {
        self.source = source
        self.level = level
        self.entryId = entryId
        self.offset = offset
        self.limit = limit
    }

    public enum CodingKeys: String, CodingKey {
        case source = "source"
        case level = "level"
        case entryId = "entry_id"
        case offset = "offset"
        case limit = "limit"
    }
}

/// On-demand current source version. Never serialized as part of a context receipt.
public struct ContextPreview: Codable, Sendable, Equatable {
    public let reference: ContextReference
    public let label: String
    public let body: String
    public let version: String?
    public let truncated: Bool?
    public let resolvable: Bool

    public init(reference: ContextReference, label: String, body: String, version: String? = nil, truncated: Bool? = nil, resolvable: Bool) {
        self.reference = reference
        self.label = label
        self.body = body
        self.version = version
        self.truncated = truncated
        self.resolvable = resolvable
    }

    public enum CodingKeys: String, CodingKey {
        case reference = "reference"
        case label = "label"
        case body = "body"
        case version = "version"
        case truncated = "truncated"
        case resolvable = "resolvable"
    }
}

public struct ContextReadRequest: Codable, Sendable, Equatable {
    public let branchId: String
    public let reference: ContextReference

    public init(branchId: String, reference: ContextReference) {
        self.branchId = branchId
        self.reference = reference
    }

    public enum CodingKeys: String, CodingKey {
        case branchId = "branch_id"
        case reference = "reference"
    }
}

/// User-initiated discovery before or during a discussion. The current branch supplies exclusions.
public struct ContextDiscoveryRequest: Codable, Sendable, Equatable {
    public let query: String
    public let current: ThreadLocation?
    public let discussionsOnly: Bool?

    public init(query: String, current: ThreadLocation? = nil, discussionsOnly: Bool? = nil) {
        self.query = query
        self.current = current
        self.discussionsOnly = discussionsOnly
    }

    public enum CodingKeys: String, CodingKey {
        case query = "query"
        case current = "current"
        case discussionsOnly = "discussions_only"
    }
}

public struct ContextSearchRequest: Codable, Sendable, Equatable {
    public let branchId: String
    public let query: String

    public init(branchId: String, query: String) {
        self.branchId = branchId
        self.query = query
    }

    public enum CodingKeys: String, CodingKey {
        case branchId = "branch_id"
        case query = "query"
    }
}

public enum BindingActor: String, Codable, Sendable, Equatable, CaseIterable {
    case user = "user"
    case agent = "agent"
}

public struct ContextBinding: Codable, Sendable, Equatable {
    public let source: ContextSource
    public let label: String
    public let pinnedBy: BindingActor?
    public let pinnedAt: String?
    public let linkedBy: BindingActor?
    public let blocked: Bool?

    public init(source: ContextSource, label: String, pinnedBy: BindingActor? = nil, pinnedAt: String? = nil, linkedBy: BindingActor? = nil, blocked: Bool? = nil) {
        self.source = source
        self.label = label
        self.pinnedBy = pinnedBy
        self.pinnedAt = pinnedAt
        self.linkedBy = linkedBy
        self.blocked = blocked
    }

    public enum CodingKeys: String, CodingKey {
        case source = "source"
        case label = "label"
        case pinnedBy = "pinned_by"
        case pinnedAt = "pinned_at"
        case linkedBy = "linked_by"
        case blocked = "blocked"
    }
}

public enum ContextChangeAction: String, Codable, Sendable, Equatable, CaseIterable {
    case pin = "pin"
    case unpin = "unpin"
    case link = "link"
    case unlink = "unlink"
    case block = "block"
    case unblock = "unblock"
}

public struct ContextChange: Codable, Sendable, Equatable {
    public let branchId: String
    public let source: ContextSource
    public let action: ContextChangeAction

    public init(branchId: String, source: ContextSource, action: ContextChangeAction) {
        self.branchId = branchId
        self.source = source
        self.action = action
    }

    public enum CodingKeys: String, CodingKey {
        case branchId = "branch_id"
        case source = "source"
        case action = "action"
    }
}

public enum ContextUseOrigin: String, Codable, Sendable, Equatable, CaseIterable {
    case user = "user"
    case agent = "agent"
    case automatic = "automatic"
}

public enum ContextUseLifetime: String, Codable, Sendable, Equatable, CaseIterable {
    case turn = "turn"
    case pinned = "pinned"
}

public enum ContextUseState: String, Codable, Sendable, Equatable, CaseIterable {
    case sent = "sent"
    case blocked = "blocked"
    case unavailable = "unavailable"
    case overBudget = "over_budget"
    case truncated = "truncated"
}

public struct ContextUse: Codable, Sendable, Equatable {
    public let reference: ContextReference
    public let label: String
    public let origin: ContextUseOrigin
    public let lifetime: ContextUseLifetime
    public let reason: String
    public let state: ContextUseState
    public let version: String?
    public let chars: Int
    public let resolvable: Bool?

    public init(reference: ContextReference, label: String, origin: ContextUseOrigin, lifetime: ContextUseLifetime, reason: String, state: ContextUseState, version: String? = nil, chars: Int, resolvable: Bool? = nil) {
        self.reference = reference
        self.label = label
        self.origin = origin
        self.lifetime = lifetime
        self.reason = reason
        self.state = state
        self.version = version
        self.chars = chars
        self.resolvable = resolvable
    }

    public enum CodingKeys: String, CodingKey {
        case reference = "reference"
        case label = "label"
        case origin = "origin"
        case lifetime = "lifetime"
        case reason = "reason"
        case state = "state"
        case version = "version"
        case chars = "chars"
        case resolvable = "resolvable"
    }
}

/// Metadata at Pi's provider boundary. Never includes the injected text.
public struct ContextReceipt: Codable, Sendable, Equatable {
    public let turnId: String
    public let modelId: ModelSlotId
    public let provider: String
    public let model: String
    public let thinkingLevel: String?
    public let items: [ContextUse]
    public let calls: Int
    public let graphChangeIds: [String]?
    public let savedSubjects: [String]?
    public let inputTokens: Int?
    public let cacheReadTokens: Int?
    public let outputTokens: Int?
    public let elapsedMs: Int?
    public let recallUnavailable: Bool?

    public init(turnId: String, modelId: ModelSlotId, provider: String, model: String, thinkingLevel: String? = nil, items: [ContextUse], calls: Int, graphChangeIds: [String]? = nil, savedSubjects: [String]? = nil, inputTokens: Int? = nil, cacheReadTokens: Int? = nil, outputTokens: Int? = nil, elapsedMs: Int? = nil, recallUnavailable: Bool? = nil) {
        self.turnId = turnId
        self.modelId = modelId
        self.provider = provider
        self.model = model
        self.thinkingLevel = thinkingLevel
        self.items = items
        self.calls = calls
        self.graphChangeIds = graphChangeIds
        self.savedSubjects = savedSubjects
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.elapsedMs = elapsedMs
        self.recallUnavailable = recallUnavailable
    }

    public enum CodingKeys: String, CodingKey {
        case turnId = "turn_id"
        case modelId = "model_id"
        case provider = "provider"
        case model = "model"
        case thinkingLevel = "thinking_level"
        case items = "items"
        case calls = "calls"
        case graphChangeIds = "graph_change_ids"
        case savedSubjects = "saved_subjects"
        case inputTokens = "input_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case outputTokens = "output_tokens"
        case elapsedMs = "elapsed_ms"
        case recallUnavailable = "recall_unavailable"
    }
}

/// A pointer to one rendered choice, scoped to the visible branch.
public struct AnswerSelection: Codable, Sendable, Equatable {
    public let entryId: String
    public let blockId: String
    public let itemId: String

    public init(entryId: String, blockId: String, itemId: String) {
        self.entryId = entryId
        self.blockId = blockId
        self.itemId = itemId
    }

    public enum CodingKeys: String, CodingKey {
        case entryId = "entry_id"
        case blockId = "block_id"
        case itemId = "item_id"
    }
}

public enum ThreadWorkspaceEditAction: String, Codable, Sendable, Equatable, CaseIterable {
    case `open` = "open"
    case rename = "rename"
    case select = "select"
    case deselect = "deselect"
    case decide = "decide"
    case clearDecision = "clear_decision"
    case retract = "retract"
}

public struct ThreadWorkspaceEdit: Codable, Sendable, Equatable {
    public let branchId: String
    public let action: ThreadWorkspaceEditAction
    public let text: String?
    public let selection: AnswerSelection?
    public let expectedEntryId: String?

    public init(branchId: String, action: ThreadWorkspaceEditAction, text: String? = nil, selection: AnswerSelection? = nil, expectedEntryId: String? = nil) {
        self.branchId = branchId
        self.action = action
        self.text = text
        self.selection = selection
        self.expectedEntryId = expectedEntryId
    }

    public enum CodingKeys: String, CodingKey {
        case branchId = "branch_id"
        case action = "action"
        case text = "text"
        case selection = "selection"
        case expectedEntryId = "expected_entry_id"
    }
}

public enum ContextRouteRequestOrigin: String, Codable, Sendable, Equatable, CaseIterable {
    case quick = "quick"
    case discussion = "discussion"
    case fresh = "fresh"
}

public struct ContextRouteRequest: Codable, Sendable, Equatable {
    public let origin: ContextRouteRequestOrigin
    public let content: String
    public let current: ThreadLocation?
    public let fileIds: [String]?
    public let model: ModelSlotId?

    public init(origin: ContextRouteRequestOrigin, content: String, current: ThreadLocation? = nil, fileIds: [String]? = nil, model: ModelSlotId? = nil) {
        self.origin = origin
        self.content = content
        self.current = current
        self.fileIds = fileIds
        self.model = model
    }

    public enum CodingKeys: String, CodingKey {
        case origin = "origin"
        case content = "content"
        case current = "current"
        case fileIds = "file_ids"
        case model = "model"
    }
}

public enum ContextRouteAction: String, Codable, Sendable, Equatable, CaseIterable {
    case create = "create"
    case resume = "resume"
    case aside = "aside"
    case clarify = "clarify"
}

public struct ContextRoute: Codable, Sendable, Equatable {
    public let action: ContextRouteAction
    public let reason: String
    public let target: ThreadLocation?
    public let choices: [ThreadLocation]?
    public let skipRecall: Bool?

    public init(action: ContextRouteAction, reason: String, target: ThreadLocation? = nil, choices: [ThreadLocation]? = nil, skipRecall: Bool? = nil) {
        self.action = action
        self.reason = reason
        self.target = target
        self.choices = choices
        self.skipRecall = skipRecall
    }

    public enum CodingKeys: String, CodingKey {
        case action = "action"
        case reason = "reason"
        case target = "target"
        case choices = "choices"
        case skipRecall = "skip_recall"
    }
}

/// Scratch threads auto-hide after inactivity. Pinned threads stay in the sidebar.
public enum ThreadCreatePayloadMode: String, Codable, Sendable, Equatable, CaseIterable {
    case scratch = "scratch"
    case pinned = "pinned"
}

public struct ThreadCreatePayload: Codable, Sendable, Equatable {
    /// Scratch threads auto-hide after inactivity. Pinned threads stay in the sidebar.
    public let mode: ThreadCreatePayloadMode
    public let title: String?
    public let domain: DomainTag?
    public let primaryModel: ModelSlotId?
    public let thinkingLevel: String?
    public let initialPrompt: String?
    public let compareEfforts: [ModelEffort]?
    public let inWorkspace: Bool?
    public let linkedSource: ContextSource?
    public let compareModels: [ModelSlotId]?
    public let returnTo: ThreadLocation?
    public let contextRefs: [ContextReference]?
    public let skipRecall: Bool?
    public let attachments: [AttachmentRef]?
    public let contextAttachments: [ContextAttachment]?

    public init(mode: ThreadCreatePayloadMode, title: String? = nil, domain: DomainTag? = nil, primaryModel: ModelSlotId? = nil, thinkingLevel: String? = nil, initialPrompt: String? = nil, compareEfforts: [ModelEffort]? = nil, inWorkspace: Bool? = nil, linkedSource: ContextSource? = nil, compareModels: [ModelSlotId]? = nil, returnTo: ThreadLocation? = nil, contextRefs: [ContextReference]? = nil, skipRecall: Bool? = nil, attachments: [AttachmentRef]? = nil, contextAttachments: [ContextAttachment]? = nil) {
        self.mode = mode
        self.title = title
        self.domain = domain
        self.primaryModel = primaryModel
        self.thinkingLevel = thinkingLevel
        self.initialPrompt = initialPrompt
        self.compareEfforts = compareEfforts
        self.inWorkspace = inWorkspace
        self.linkedSource = linkedSource
        self.compareModels = compareModels
        self.returnTo = returnTo
        self.contextRefs = contextRefs
        self.skipRecall = skipRecall
        self.attachments = attachments
        self.contextAttachments = contextAttachments
    }

    public enum CodingKeys: String, CodingKey {
        case mode = "mode"
        case title = "title"
        case domain = "domain"
        case primaryModel = "primary_model"
        case thinkingLevel = "thinking_level"
        case initialPrompt = "initial_prompt"
        case compareEfforts = "compare_efforts"
        case inWorkspace = "in_workspace"
        case linkedSource = "linked_source"
        case compareModels = "compare_models"
        case returnTo = "return_to"
        case contextRefs = "context_refs"
        case skipRecall = "skip_recall"
        case attachments = "attachments"
        case contextAttachments = "context_attachments"
    }
}

public struct ThreadPromptPayload: Codable, Sendable, Equatable {
    public let threadId: String
    /// Targets a specific fork branch in Pi's JSONL session tree; defaults to active head.
    public let branchId: String?
    public let content: String
    public let modelOverride: ModelSlotId?
    public let thinkingLevel: String?
    public let compareEfforts: [ModelEffort]?
    public let selection: AnswerSelection?
    public let contextRefs: [ContextReference]?
    public let skipRecall: Bool?
    /// When non-empty, runs up to 3 subscription models in parallel and synthesizes agreement/divergence.
    public let compareModels: [ModelSlotId]?
    public let attachments: [AttachmentRef]?
    public let contextAttachments: [ContextAttachment]?

    public init(threadId: String, branchId: String? = nil, content: String, modelOverride: ModelSlotId? = nil, thinkingLevel: String? = nil, compareEfforts: [ModelEffort]? = nil, selection: AnswerSelection? = nil, contextRefs: [ContextReference]? = nil, skipRecall: Bool? = nil, compareModels: [ModelSlotId]? = nil, attachments: [AttachmentRef]? = nil, contextAttachments: [ContextAttachment]? = nil) {
        self.threadId = threadId
        self.branchId = branchId
        self.content = content
        self.modelOverride = modelOverride
        self.thinkingLevel = thinkingLevel
        self.compareEfforts = compareEfforts
        self.selection = selection
        self.contextRefs = contextRefs
        self.skipRecall = skipRecall
        self.compareModels = compareModels
        self.attachments = attachments
        self.contextAttachments = contextAttachments
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case branchId = "branch_id"
        case content = "content"
        case modelOverride = "model_override"
        case thinkingLevel = "thinking_level"
        case compareEfforts = "compare_efforts"
        case selection = "selection"
        case contextRefs = "context_refs"
        case skipRecall = "skip_recall"
        case compareModels = "compare_models"
        case attachments = "attachments"
        case contextAttachments = "context_attachments"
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

public enum InsightItemKind: String, Codable, Sendable, Equatable, CaseIterable {
    case problemGap = "problem_gap"
    case researchIdea = "research_idea"
    case workflowSuggestion = "workflow_suggestion"
}

public enum InsightItemStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case active = "active"
    case exploring = "exploring"
    case archived = "archived"
    case promotedToExtension = "promoted_to_extension"
}

/// First-class Problem/Gap, Research Idea, or Workflow Automation Suggestion distilled from manual recordings, lectures, chat, or Skysight summaries.
public struct InsightItem: Codable, Sendable, Equatable {
    public let insightId: String
    public let kind: InsightItemKind
    public let domain: DomainTag
    public let status: InsightItemStatus
    public let pinned: Bool?
    public let title: String
    public let summary: String
    public let markdownDetail: String?
    public let userNote: String?
    public let sourceThreadId: String?
    public let sourceFileId: String?
    public let sourceExtId: String?
    public let evidence: [EvidenceCite]?
    public let uiBlocks: [ShionUIBlock]?
    public let suggestedExtensionName: String?
    public let suggestedExtensionCode: String?
    public let createdAt: String
    public let updatedAt: String

    public init(insightId: String, kind: InsightItemKind, domain: DomainTag, status: InsightItemStatus, pinned: Bool? = nil, title: String, summary: String, markdownDetail: String? = nil, userNote: String? = nil, sourceThreadId: String? = nil, sourceFileId: String? = nil, sourceExtId: String? = nil, evidence: [EvidenceCite]? = nil, uiBlocks: [ShionUIBlock]? = nil, suggestedExtensionName: String? = nil, suggestedExtensionCode: String? = nil, createdAt: String, updatedAt: String) {
        self.insightId = insightId
        self.kind = kind
        self.domain = domain
        self.status = status
        self.pinned = pinned
        self.title = title
        self.summary = summary
        self.markdownDetail = markdownDetail
        self.userNote = userNote
        self.sourceThreadId = sourceThreadId
        self.sourceFileId = sourceFileId
        self.sourceExtId = sourceExtId
        self.evidence = evidence
        self.uiBlocks = uiBlocks
        self.suggestedExtensionName = suggestedExtensionName
        self.suggestedExtensionCode = suggestedExtensionCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case insightId = "insight_id"
        case kind = "kind"
        case domain = "domain"
        case status = "status"
        case pinned = "pinned"
        case title = "title"
        case summary = "summary"
        case markdownDetail = "markdown_detail"
        case userNote = "user_note"
        case sourceThreadId = "source_thread_id"
        case sourceFileId = "source_file_id"
        case sourceExtId = "source_ext_id"
        case evidence = "evidence"
        case uiBlocks = "ui_blocks"
        case suggestedExtensionName = "suggested_extension_name"
        case suggestedExtensionCode = "suggested_extension_code"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public enum InsightUpdatePayloadOperation: String, Codable, Sendable, Equatable, CaseIterable {
    case setStatus = "set_status"
    case setPinned = "set_pinned"
    case updateNote = "update_note"
    case promoteToThread = "promote_to_thread"
    case promoteToExtension = "promote_to_extension"
}

public enum InsightUpdatePayloadStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case active = "active"
    case exploring = "exploring"
    case archived = "archived"
    case promotedToExtension = "promoted_to_extension"
}

public struct InsightUpdatePayload: Codable, Sendable, Equatable {
    public let insightId: String
    public let operation: InsightUpdatePayloadOperation
    public let status: InsightUpdatePayloadStatus?
    public let pinned: Bool?
    public let userNote: String?

    public init(insightId: String, operation: InsightUpdatePayloadOperation, status: InsightUpdatePayloadStatus? = nil, pinned: Bool? = nil, userNote: String? = nil) {
        self.insightId = insightId
        self.operation = operation
        self.status = status
        self.pinned = pinned
        self.userNote = userNote
    }

    public enum CodingKeys: String, CodingKey {
        case insightId = "insight_id"
        case operation = "operation"
        case status = "status"
        case pinned = "pinned"
        case userNote = "user_note"
    }
}

public enum LibraryFileItemMediaKind: String, Codable, Sendable, Equatable, CaseIterable {
    case pdf = "pdf"
    case audio = "audio"
    case office = "office"
    case markdown = "markdown"
    case image = "image"
    case other = "other"
}

public enum LibraryFileItemIndexStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case uploading = "uploading"
    case processing = "processing"
    case indexed = "indexed"
    case failed = "failed"
}

/// Unified VPS File Library item backed by /srv/shion-library (WebDAV + HTTP Range) and indexed by the configured memory service.
public struct LibraryFileItem: Codable, Sendable, Equatable {
    public let fileId: String
    public let filename: String
    public let relativePath: String
    public let mimeType: String
    public let sizeBytes: Int
    public let etag: String?
    public let mediaKind: LibraryFileItemMediaKind
    public let indexStatus: LibraryFileItemIndexStatus
    public let pageCount: Int?
    public let durationSeconds: Double?
    public let summary: String?
    public let transcriptMarkdown: String?
    public let extractedInsightsCount: Int?
    public let omnifocusTasksCount: Int?
    /// Relative authenticated API path e.g. /api/v1/library/files/{file_id}/content supporting HTTP Range & ETag.
    public let downloadPath: String?
    public let webdavPath: String?
    public let createdAt: String
    public let updatedAt: String

    public init(fileId: String, filename: String, relativePath: String, mimeType: String, sizeBytes: Int, etag: String? = nil, mediaKind: LibraryFileItemMediaKind, indexStatus: LibraryFileItemIndexStatus, pageCount: Int? = nil, durationSeconds: Double? = nil, summary: String? = nil, transcriptMarkdown: String? = nil, extractedInsightsCount: Int? = nil, omnifocusTasksCount: Int? = nil, downloadPath: String? = nil, webdavPath: String? = nil, createdAt: String, updatedAt: String) {
        self.fileId = fileId
        self.filename = filename
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.etag = etag
        self.mediaKind = mediaKind
        self.indexStatus = indexStatus
        self.pageCount = pageCount
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.transcriptMarkdown = transcriptMarkdown
        self.extractedInsightsCount = extractedInsightsCount
        self.omnifocusTasksCount = omnifocusTasksCount
        self.downloadPath = downloadPath
        self.webdavPath = webdavPath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case fileId = "file_id"
        case filename = "filename"
        case relativePath = "relative_path"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case etag = "etag"
        case mediaKind = "media_kind"
        case indexStatus = "index_status"
        case pageCount = "page_count"
        case durationSeconds = "duration_seconds"
        case summary = "summary"
        case transcriptMarkdown = "transcript_markdown"
        case extractedInsightsCount = "extracted_insights_count"
        case omnifocusTasksCount = "omnifocus_tasks_count"
        case downloadPath = "download_path"
        case webdavPath = "webdav_path"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct LibraryDeletePayload: Codable, Sendable, Equatable {
    public let fileId: String

    public init(fileId: String) {
        self.fileId = fileId
    }

    public enum CodingKeys: String, CodingKey {
        case fileId = "file_id"
    }
}

public struct LibraryDeletedPayload: Codable, Sendable, Equatable {
    public let fileId: String

    public init(fileId: String) {
        self.fileId = fileId
    }

    public enum CodingKeys: String, CodingKey {
        case fileId = "file_id"
    }
}

public struct ExtensionCommandDescriptor: Codable, Sendable, Equatable {
    public let commandId: String
    public let label: String
    public let iconSymbol: String?
    public let destructive: Bool?

    public init(commandId: String, label: String, iconSymbol: String? = nil, destructive: Bool? = nil) {
        self.commandId = commandId
        self.label = label
        self.iconSymbol = iconSymbol
        self.destructive = destructive
    }

    public enum CodingKeys: String, CodingKey {
        case commandId = "command_id"
        case label = "label"
        case iconSymbol = "icon_symbol"
        case destructive = "destructive"
    }
}

public enum LoadedExtensionCapabilityStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case active = "active"
    case paused = "paused"
    case degraded = "degraded"
}

/// Slot 1 & Slot 3 capability manifest advertised by loaded server-side Pi extensions (e.g. extensions/skysight/).
public struct LoadedExtensionCapability: Codable, Sendable, Equatable {
    public let extId: String
    public let displayName: String
    public let version: String
    public let status: LoadedExtensionCapabilityStatus
    public let statusBadge: String?
    public let iconSymbol: String?
    /// Optional SMAppService LoginItem bundle ID managed by ShionMac, e.g. org.shion.mac.skysight-agent.
    public let macSidecarBundleId: String?
    public let hasPanel: Bool
    /// Self-extension decay ledger score (auto-disables unused or repeatedly overridden auto-rules).
    public let efficacyScore: Double?
    public let commands: [ExtensionCommandDescriptor]?

    public init(extId: String, displayName: String, version: String, status: LoadedExtensionCapabilityStatus, statusBadge: String? = nil, iconSymbol: String? = nil, macSidecarBundleId: String? = nil, hasPanel: Bool, efficacyScore: Double? = nil, commands: [ExtensionCommandDescriptor]? = nil) {
        self.extId = extId
        self.displayName = displayName
        self.version = version
        self.status = status
        self.statusBadge = statusBadge
        self.iconSymbol = iconSymbol
        self.macSidecarBundleId = macSidecarBundleId
        self.hasPanel = hasPanel
        self.efficacyScore = efficacyScore
        self.commands = commands
    }

    public enum CodingKeys: String, CodingKey {
        case extId = "ext_id"
        case displayName = "display_name"
        case version = "version"
        case status = "status"
        case statusBadge = "status_badge"
        case iconSymbol = "icon_symbol"
        case macSidecarBundleId = "mac_sidecar_bundle_id"
        case hasPanel = "has_panel"
        case efficacyScore = "efficacy_score"
        case commands = "commands"
    }
}

public struct ServerCapabilitiesPayload: Codable, Sendable, Equatable {
    public let extensions: [LoadedExtensionCapability]

    public init(extensions: [LoadedExtensionCapability]) {
        self.extensions = extensions
    }

    public enum CodingKeys: String, CodingKey {
        case extensions = "extensions"
    }
}

public struct ExtensionCommandInvokePayload: Codable, Sendable, Equatable {
    public let extId: String
    public let commandId: String
    public let argsJson: String?

    public init(extId: String, commandId: String, argsJson: String? = nil) {
        self.extId = extId
        self.commandId = commandId
        self.argsJson = argsJson
    }

    public enum CodingKeys: String, CodingKey {
        case extId = "ext_id"
        case commandId = "command_id"
        case argsJson = "args_json"
    }
}

/// Generic bidirectional extension envelope so new paired extensions never modify core protocol schemas.
public struct ExtensionRpcPayload: Codable, Sendable, Equatable {
    public let extId: String
    public let method: String
    public let requestId: String?
    public let paramsJson: String?

    public init(extId: String, method: String, requestId: String? = nil, paramsJson: String? = nil) {
        self.extId = extId
        self.method = method
        self.requestId = requestId
        self.paramsJson = paramsJson
    }

    public enum CodingKeys: String, CodingKey {
        case extId = "ext_id"
        case method = "method"
        case requestId = "request_id"
        case paramsJson = "params_json"
    }
}

/// Declarative cross-device extension panel state (e.g. Skysight 10min/6h Activity Timeline viewable on iPhone, iPad, and Mac).
public struct ExtensionPanelStatePayload: Codable, Sendable, Equatable {
    public let extId: String
    public let title: String
    public let subtitle: String?
    public let statusBadge: String?
    public let uiBlocks: [ShionUIBlock]?
    public let mcpAppUi: McpAppResourceDescriptor?
    public let updatedAt: String

    public init(extId: String, title: String, subtitle: String? = nil, statusBadge: String? = nil, uiBlocks: [ShionUIBlock]? = nil, mcpAppUi: McpAppResourceDescriptor? = nil, updatedAt: String) {
        self.extId = extId
        self.title = title
        self.subtitle = subtitle
        self.statusBadge = statusBadge
        self.uiBlocks = uiBlocks
        self.mcpAppUi = mcpAppUi
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case extId = "ext_id"
        case title = "title"
        case subtitle = "subtitle"
        case statusBadge = "status_badge"
        case uiBlocks = "ui_blocks"
        case mcpAppUi = "mcp_app_ui"
        case updatedAt = "updated_at"
    }
}

public struct LocalConsentFilterItem: Codable, Sendable, Equatable {
    /// e.g. bundle ID com.tencent.xinWeChat
    public let filterId: String
    /// e.g. WeChat
    public let label: String
    public let iconSymbol: String?
    public let defaultSelected: Bool

    public init(filterId: String, label: String, iconSymbol: String? = nil, defaultSelected: Bool) {
        self.filterId = filterId
        self.label = label
        self.iconSymbol = iconSymbol
        self.defaultSelected = defaultSelected
    }

    public enum CodingKeys: String, CodingKey {
        case filterId = "filter_id"
        case label = "label"
        case iconSymbol = "icon_symbol"
        case defaultSelected = "default_selected"
    }
}

/// Slot 4 (Local Physical-Presence Consent): Generic Mac authorization card with lock-screen auto-reject and per-App exclusion checkboxes.
public struct LocalConsentRequestPayload: Codable, Sendable, Equatable {
    public let requestId: String
    public let extId: String
    public let title: String
    public let summary: String
    public let timeRangeLabel: String?
    public let scopeLabel: String?
    public let requireUnlockedScreen: Bool
    public let timeoutSeconds: Int
    public let selectableFilters: [LocalConsentFilterItem]?

    public init(requestId: String, extId: String, title: String, summary: String, timeRangeLabel: String? = nil, scopeLabel: String? = nil, requireUnlockedScreen: Bool, timeoutSeconds: Int, selectableFilters: [LocalConsentFilterItem]? = nil) {
        self.requestId = requestId
        self.extId = extId
        self.title = title
        self.summary = summary
        self.timeRangeLabel = timeRangeLabel
        self.scopeLabel = scopeLabel
        self.requireUnlockedScreen = requireUnlockedScreen
        self.timeoutSeconds = timeoutSeconds
        self.selectableFilters = selectableFilters
    }

    public enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case extId = "ext_id"
        case title = "title"
        case summary = "summary"
        case timeRangeLabel = "time_range_label"
        case scopeLabel = "scope_label"
        case requireUnlockedScreen = "require_unlocked_screen"
        case timeoutSeconds = "timeout_seconds"
        case selectableFilters = "selectable_filters"
    }
}

public enum LocalConsentResponsePayloadRejectedReason: String, Codable, Sendable, Equatable, CaseIterable {
    case userDenied = "user_denied"
    case screenLocked = "screen_locked"
    case timeout = "timeout"
}

public struct LocalConsentResponsePayload: Codable, Sendable, Equatable {
    public let requestId: String
    public let extId: String
    public let approved: Bool
    public let allowedFilterIds: [String]?
    public let rejectedReason: LocalConsentResponsePayloadRejectedReason?

    public init(requestId: String, extId: String, approved: Bool, allowedFilterIds: [String]? = nil, rejectedReason: LocalConsentResponsePayloadRejectedReason? = nil) {
        self.requestId = requestId
        self.extId = extId
        self.approved = approved
        self.allowedFilterIds = allowedFilterIds
        self.rejectedReason = rejectedReason
    }

    public enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case extId = "ext_id"
        case approved = "approved"
        case allowedFilterIds = "allowed_filter_ids"
        case rejectedReason = "rejected_reason"
    }
}

public enum CardResolvePayloadResolution: String, Codable, Sendable, Equatable, CaseIterable {
    case selectOption = "select_option"
    case approve = "approve"
    case reject = "reject"
    case snooze = "snooze"
    case upgradeToThread = "upgrade_to_thread"
}

/// Used only for rare capability/sandbox grants or optional lock-screen APNs quick actions (all daily tasks flow directly to OmniFocus).
public struct CardResolvePayload: Codable, Sendable, Equatable {
    public let cardId: String
    public let piUiRequestId: String?
    public let resolution: CardResolvePayloadResolution
    public let selectedOptionIds: [String]?
    public let userNote: String?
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
    /// Optional user feedback for future routing.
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
    case serverCapabilities = "server.capabilities"
    case serverError = "server.error"
    case threadStream = "thread.stream"
    case threadUpdated = "thread.updated"
    case insightUpserted = "insight.upserted"
    case libraryUpserted = "library.upserted"
    case libraryDeleted = "library.deleted"
    case cardUpserted = "card.upserted"
    case cardResolved = "card.resolved"
    case auditRecorded = "audit.recorded"
    case auditUndone = "audit.undone"
    case watchUpserted = "watch.upserted"
    case shelfIndexed = "shelf.indexed"
    case extPanelUpdated = "ext.panel_updated"
    case extEvent = "ext.event"
    case extConsentRequest = "ext.consent_request"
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

public struct ModelSlotStatus: Codable, Sendable, Equatable {
    public let slotId: ModelSlotId
    public let displayName: String
    public let available: Bool
    public let quotaNote: String?
    public let providerId: String
    public let modelIdentifier: String
    public let thinkingLevels: [String]
    public let defaultThinking: String?

    public init(slotId: ModelSlotId, displayName: String, available: Bool, quotaNote: String? = nil, providerId: String, modelIdentifier: String, thinkingLevels: [String], defaultThinking: String? = nil) {
        self.slotId = slotId
        self.displayName = displayName
        self.available = available
        self.quotaNote = quotaNote
        self.providerId = providerId
        self.modelIdentifier = modelIdentifier
        self.thinkingLevels = thinkingLevels
        self.defaultThinking = defaultThinking
    }

    public enum CodingKeys: String, CodingKey {
        case slotId = "slot_id"
        case displayName = "display_name"
        case available = "available"
        case quotaNote = "quota_note"
        case providerId = "provider_id"
        case modelIdentifier = "model_identifier"
        case thinkingLevels = "thinking_levels"
        case defaultThinking = "default_thinking"
    }
}

public struct ModelCatalog: Codable, Sendable, Equatable {
    public let models: [ModelSlotStatus]
    public let refreshedAt: String?
    public let staleSources: [String]

    public init(models: [ModelSlotStatus], refreshedAt: String? = nil, staleSources: [String]) {
        self.models = models
        self.refreshedAt = refreshedAt
        self.staleSources = staleSources
    }

    public enum CodingKeys: String, CodingKey {
        case models = "models"
        case refreshedAt = "refreshed_at"
        case staleSources = "stale_sources"
    }
}

public struct ModelEffort: Codable, Sendable, Equatable {
    public let modelId: ModelSlotId
    public let level: String

    public init(modelId: ModelSlotId, level: String) {
        self.modelId = modelId
        self.level = level
    }

    public enum CodingKeys: String, CodingKey {
        case modelId = "model_id"
        case level = "level"
    }
}

public struct ServerWelcomePayload: Codable, Sendable, Equatable {
    public let presence: ShionPresenceState
    public let pendingCardCount: Int
    public let activeWatchCount: Int
    public let recentUndoableCount: Int?
    public let insightCount: Int?
    public let libraryFileCount: Int?
    public let modelCatalog: ModelCatalog
    /// Only an explicit false allows automatic submissions to skip discussion resolution.
    public let autoRouting: Bool?
    public let extensions: [LoadedExtensionCapability]?

    public init(presence: ShionPresenceState, pendingCardCount: Int, activeWatchCount: Int, recentUndoableCount: Int? = nil, insightCount: Int? = nil, libraryFileCount: Int? = nil, modelCatalog: ModelCatalog, autoRouting: Bool? = nil, extensions: [LoadedExtensionCapability]? = nil) {
        self.presence = presence
        self.pendingCardCount = pendingCardCount
        self.activeWatchCount = activeWatchCount
        self.recentUndoableCount = recentUndoableCount
        self.insightCount = insightCount
        self.libraryFileCount = libraryFileCount
        self.modelCatalog = modelCatalog
        self.autoRouting = autoRouting
        self.extensions = extensions
    }

    public enum CodingKeys: String, CodingKey {
        case presence = "presence"
        case pendingCardCount = "pending_card_count"
        case activeWatchCount = "active_watch_count"
        case recentUndoableCount = "recent_undoable_count"
        case insightCount = "insight_count"
        case libraryFileCount = "library_file_count"
        case modelCatalog = "model_catalog"
        case autoRouting = "auto_routing"
        case extensions = "extensions"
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
    case contextUpdated = "context_updated"
    case compactionUpdated = "compaction_updated"
    case turnFailed = "turn_failed"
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
    public let contextReceipt: ContextReceipt?
    /// Ordered visible prefix snapshot after a presentation. Further text deltas follow this prefix. turn_complete replaces the entire presentation.
    public let answerParts: [ThreadAnswerPart]?
    public let mcpAppUi: McpAppResourceDescriptor?

    public init(threadId: String, branchId: String, turnId: String, entryId: String? = nil, modelId: ModelSlotId, eventKind: ThreadStreamPayloadEventKind, delta: String? = nil, toolName: String? = nil, toolSummary: String? = nil, recalledFactsCount: Int? = nil, contextReceipt: ContextReceipt? = nil, answerParts: [ThreadAnswerPart]? = nil, mcpAppUi: McpAppResourceDescriptor? = nil) {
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
        self.contextReceipt = contextReceipt
        self.answerParts = answerParts
        self.mcpAppUi = mcpAppUi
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
        case contextReceipt = "context_receipt"
        case answerParts = "answer_parts"
        case mcpAppUi = "mcp_app_ui"
    }
}

public struct ThreadBranchInfo: Codable, Sendable, Equatable {
    public let branchId: String
    public let label: String
    public let headEntryId: String
    public let bindings: [ContextBinding]?
    public let abstract: String?
    public let decision: String?
    public let selection: AnswerSelection?
    public let optionLabels: [String]?
    public let parentEntryId: String?

    public init(branchId: String, label: String, headEntryId: String, bindings: [ContextBinding]? = nil, abstract: String? = nil, decision: String? = nil, selection: AnswerSelection? = nil, optionLabels: [String]? = nil, parentEntryId: String? = nil) {
        self.branchId = branchId
        self.label = label
        self.headEntryId = headEntryId
        self.bindings = bindings
        self.abstract = abstract
        self.decision = decision
        self.selection = selection
        self.optionLabels = optionLabels
        self.parentEntryId = parentEntryId
    }

    public enum CodingKeys: String, CodingKey {
        case branchId = "branch_id"
        case label = "label"
        case headEntryId = "head_entry_id"
        case bindings = "bindings"
        case abstract = "abstract"
        case decision = "decision"
        case selection = "selection"
        case optionLabels = "option_labels"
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
    public let pinnedConsensusSummary: String?
    public let inWorkspace: Bool?
    public let originCardId: String?
    public let originInsightId: String?
    public let returnTo: ThreadLocation?
    public let primaryModel: ModelSlotId?
    public let thinkingLevel: String?
    public let activeBranchId: String
    public let branches: [ThreadBranchInfo]?
    public let autoArchiveAt: String?
    public let updatedAt: String
    public let archived: Bool?

    public init(threadId: String, mode: ThreadSummaryMode, title: String, domain: DomainTag, pinnedConsensusSummary: String? = nil, inWorkspace: Bool? = nil, originCardId: String? = nil, originInsightId: String? = nil, returnTo: ThreadLocation? = nil, primaryModel: ModelSlotId? = nil, thinkingLevel: String? = nil, activeBranchId: String, branches: [ThreadBranchInfo]? = nil, autoArchiveAt: String? = nil, updatedAt: String, archived: Bool? = nil) {
        self.threadId = threadId
        self.mode = mode
        self.title = title
        self.domain = domain
        self.pinnedConsensusSummary = pinnedConsensusSummary
        self.inWorkspace = inWorkspace
        self.originCardId = originCardId
        self.originInsightId = originInsightId
        self.returnTo = returnTo
        self.primaryModel = primaryModel
        self.thinkingLevel = thinkingLevel
        self.activeBranchId = activeBranchId
        self.branches = branches
        self.autoArchiveAt = autoArchiveAt
        self.updatedAt = updatedAt
        self.archived = archived
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case mode = "mode"
        case title = "title"
        case domain = "domain"
        case pinnedConsensusSummary = "pinned_consensus_summary"
        case inWorkspace = "in_workspace"
        case originCardId = "origin_card_id"
        case originInsightId = "origin_insight_id"
        case returnTo = "return_to"
        case primaryModel = "primary_model"
        case thinkingLevel = "thinking_level"
        case activeBranchId = "active_branch_id"
        case branches = "branches"
        case autoArchiveAt = "auto_archive_at"
        case updatedAt = "updated_at"
        case archived = "archived"
    }
}

public struct CardOption: Codable, Sendable, Equatable {
    public let optionId: String
    public let label: String
    public let subtitle: String?
    public let recommended: Bool?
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
    case vpsLibrary = "vps_library"
    case zotero = "zotero"
    case notion = "notion"
    case skysight = "skysight"
    case webResearch = "web_research"
}

public struct EvidenceCite: Codable, Sendable, Equatable {
    public let sourceType: EvidenceCiteSourceType
    public let label: String
    public let snippet: String?
    public let fileId: String?
    public let pageNumber: Int?
    public let seekSeconds: Double?
    public let timestampRange: String?
    public let deepLink: String?

    public init(sourceType: EvidenceCiteSourceType, label: String, snippet: String? = nil, fileId: String? = nil, pageNumber: Int? = nil, seekSeconds: Double? = nil, timestampRange: String? = nil, deepLink: String? = nil) {
        self.sourceType = sourceType
        self.label = label
        self.snippet = snippet
        self.fileId = fileId
        self.pageNumber = pageNumber
        self.seekSeconds = seekSeconds
        self.timestampRange = timestampRange
        self.deepLink = deepLink
    }

    public enum CodingKeys: String, CodingKey {
        case sourceType = "source_type"
        case label = "label"
        case snippet = "snippet"
        case fileId = "file_id"
        case pageNumber = "page_number"
        case seekSeconds = "seek_seconds"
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

/// Reserved solely for rare sandbox capability grants (extension_approval) or optional APNs lock-screen micro-choices; regular tasks go directly to OmniFocus.
public struct ShionCard: Codable, Sendable, Equatable {
    public let cardId: String
    public let piUiRequestId: String?
    public let kind: ShionCardKind
    public let domain: DomainTag
    public let priority: ShionCardPriority?
    public let status: ShionCardStatus
    public let title: String
    public let summary: String
    public let whyNow: String?
    public let options: [CardOption]?
    public let evidence: [EvidenceCite]?
    public let uiBlocks: [ShionUIBlock]?
    public let mcpAppUi: McpAppResourceDescriptor?
    public let markdownDetail: String?
    public let extensionManifest: ExtensionPermissionManifest?
    public let extensionTestPassed: Bool?
    public let spawnedThreadId: String?
    public let dueBy: String?
    public let createdAt: String

    public init(cardId: String, piUiRequestId: String? = nil, kind: ShionCardKind, domain: DomainTag, priority: ShionCardPriority? = nil, status: ShionCardStatus, title: String, summary: String, whyNow: String? = nil, options: [CardOption]? = nil, evidence: [EvidenceCite]? = nil, uiBlocks: [ShionUIBlock]? = nil, mcpAppUi: McpAppResourceDescriptor? = nil, markdownDetail: String? = nil, extensionManifest: ExtensionPermissionManifest? = nil, extensionTestPassed: Bool? = nil, spawnedThreadId: String? = nil, dueBy: String? = nil, createdAt: String) {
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
        self.uiBlocks = uiBlocks
        self.mcpAppUi = mcpAppUi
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
        case uiBlocks = "ui_blocks"
        case mcpAppUi = "mcp_app_ui"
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
    case notion = "notion"
    case vpsLibrary = "vps_library"
    case `extension` = "extension"
}

public enum SilentAuditEntryActionType: String, Codable, Sendable, Equatable, CaseIterable {
    case inboxFiled = "inbox_filed"
    case taggedTaskCreated = "tagged_task_created"
    case omnifocusPendingRouted = "omnifocus_pending_routed"
    case lectureHomeworkExtracted = "lecture_homework_extracted"
    case directCommandExecuted = "direct_command_executed"
    case tentativeEventCreated = "tentative_event_created"
    case watchStarted = "watch_started"
    case extensionRuleDecayed = "extension_rule_decayed"
}

/// Reversible operation audit strip entry supporting 1-click Undo.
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

public struct LongHorizonWatch: Codable, Sendable, Equatable {
    public let watchId: String
    public let domain: DomainTag
    public let title: String
    public let status: LongHorizonWatchStatus
    public let stages: [WatchStage]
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

/// A complete OpenUI Lang program bound to one text span. Keep the text as the readable alternative.
public struct ShionInteractiveView: Codable, Sendable, Equatable {
    public let viewId: String
    public let version: Int
    public let source: String

    public init(viewId: String, version: Int, source: String) {
        self.viewId = viewId
        self.version = version
        self.source = source
    }

    public enum CodingKeys: String, CodingKey {
        case viewId = "view_id"
        case version = "version"
        case source = "source"
    }
}

/// One public span in reading order. Render the original validated component in place.
public enum ThreadAnswerPart: Codable, Sendable, Equatable {
    case text(String, openui: ShionInteractiveView? = nil)
    case block(ShionUIBlock)
    private enum Keys: String, CodingKey { case kind, text, block, openui }
    private enum Tag: String, Codable { case text, block }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(Tag.self, forKey: .kind) {
        case .text:
            guard c.allKeys.allSatisfy({ [.kind, .text, .openui].contains($0) }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unexpected payload for tag"))
            }
            self = .text(try c.decode(String.self, forKey: .text), openui: try? c.decode(ShionInteractiveView.self, forKey: .openui))
        case .block:
            guard c.allKeys.allSatisfy({ [.kind, .block].contains($0) }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unexpected payload for tag"))
            }
            self = .block(try c.decode(ShionUIBlock.self, forKey: .block))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .text(let value, let openui):
            try c.encode(Tag.text, forKey: .kind)
            try c.encode(value, forKey: .text)
            try c.encodeIfPresent(openui, forKey: .openui)
        case .block(let value):
            try c.encode(Tag.block, forKey: .kind)
            try c.encode(value, forKey: .block)
        }
    }
}

public struct ThreadModelAnswer: Codable, Sendable, Equatable {
    public let modelId: ModelSlotId
    public let answerParts: [ThreadAnswerPart]?
    public let text: String

    public init(modelId: ModelSlotId, answerParts: [ThreadAnswerPart]? = nil, text: String) {
        self.modelId = modelId
        self.answerParts = answerParts
        self.text = text
    }

    public enum CodingKeys: String, CodingKey {
        case modelId = "model_id"
        case answerParts = "answer_parts"
        case text = "text"
    }
}

public enum ThreadHistoryEntryRole: String, Codable, Sendable, Equatable, CaseIterable {
    case user = "user"
    case assistant = "assistant"
}

/// Persisted conversation turn entry returned by GET /api/v1/threads/{threadId}/entries.
public struct ThreadHistoryEntry: Codable, Sendable, Equatable {
    public let entryId: String
    public let parentEntryId: String?
    public let role: ThreadHistoryEntryRole
    public let content: String
    public let thinking: String?
    public let contextReceipts: [ContextReceipt]?
    public let comparison: [ThreadModelAnswer]?
    public let answerParts: [ThreadAnswerPart]?
    public let modelId: ModelSlotId?
    public let createdAt: String

    public init(entryId: String, parentEntryId: String? = nil, role: ThreadHistoryEntryRole, content: String, thinking: String? = nil, contextReceipts: [ContextReceipt]? = nil, comparison: [ThreadModelAnswer]? = nil, answerParts: [ThreadAnswerPart]? = nil, modelId: ModelSlotId? = nil, createdAt: String) {
        self.entryId = entryId
        self.parentEntryId = parentEntryId
        self.role = role
        self.content = content
        self.thinking = thinking
        self.contextReceipts = contextReceipts
        self.comparison = comparison
        self.answerParts = answerParts
        self.modelId = modelId
        self.createdAt = createdAt
    }

    public enum CodingKeys: String, CodingKey {
        case entryId = "entry_id"
        case parentEntryId = "parent_entry_id"
        case role = "role"
        case content = "content"
        case thinking = "thinking"
        case contextReceipts = "context_receipts"
        case comparison = "comparison"
        case answerParts = "answer_parts"
        case modelId = "model_id"
        case createdAt = "created_at"
    }
}

/// Typed REST response returned by GET /api/v1/threads/{threadId}/entries.
public struct ThreadEntriesResponse: Codable, Sendable, Equatable {
    public let threadId: String
    public let branchId: String
    public let entries: [ThreadHistoryEntry]

    public init(threadId: String, branchId: String, entries: [ThreadHistoryEntry]) {
        self.threadId = threadId
        self.branchId = branchId
        self.entries = entries
    }

    public enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case branchId = "branch_id"
        case entries = "entries"
    }
}

/// Typed REST response returned by GET /api/v1/bootstrap on initial client sync.
public struct BootstrapSnapshotResponse: Codable, Sendable, Equatable {
    /// Resume the WebSocket after this REST snapshot.
    public let eventCursor: String?
    /// Owner-only relationship review API is enabled.
    public let relationReview: Bool?
    public let welcome: ServerWelcomePayload
    public let threads: [ThreadSummary]
    public let insights: [InsightItem]
    public let libraryFiles: [LibraryFileItem]
    public let audits: [SilentAuditEntry]
    public let cards: [ShionCard]
    public let watches: [LongHorizonWatch]
    public let documents: [ReferenceDocument]?
    public let extensionPanels: [ExtensionPanelStatePayload]

    public init(eventCursor: String? = nil, relationReview: Bool? = nil, welcome: ServerWelcomePayload, threads: [ThreadSummary], insights: [InsightItem], libraryFiles: [LibraryFileItem], audits: [SilentAuditEntry], cards: [ShionCard], watches: [LongHorizonWatch], documents: [ReferenceDocument]? = nil, extensionPanels: [ExtensionPanelStatePayload]) {
        self.eventCursor = eventCursor
        self.relationReview = relationReview
        self.welcome = welcome
        self.threads = threads
        self.insights = insights
        self.libraryFiles = libraryFiles
        self.audits = audits
        self.cards = cards
        self.watches = watches
        self.documents = documents
        self.extensionPanels = extensionPanels
    }

    public enum CodingKeys: String, CodingKey {
        case eventCursor = "event_cursor"
        case relationReview = "relation_review"
        case welcome = "welcome"
        case threads = "threads"
        case insights = "insights"
        case libraryFiles = "library_files"
        case audits = "audits"
        case cards = "cards"
        case watches = "watches"
        case documents = "documents"
        case extensionPanels = "extension_panels"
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
