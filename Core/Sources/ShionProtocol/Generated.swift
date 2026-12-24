// 由 scripts/codegen_swift.py 从 protocol/shion-protocol.schema.json 生成，别手改。
import Foundation

public struct UploadState: Codable, Equatable, Sendable {
    public var received: Int
    public var complete: Bool

    public init(received: Int, complete: Bool) {
        self.received = received
        self.complete = complete
    }
}

public struct Problem: Codable, Equatable, Sendable {
    public var code: String
    public var params: [String: String]

    public init(code: String, params: [String: String]) {
        self.code = code
        self.params = params
    }
}

public struct PairRequest: Codable, Equatable, Sendable {
    public var code: String
    public var deviceName: String

    public init(code: String, deviceName: String) {
        self.code = code
        self.deviceName = deviceName
    }
}

public struct PairResponse: Codable, Equatable, Sendable {
    public var deviceId: String
    public var deviceToken: String

    public init(deviceId: String, deviceToken: String) {
        self.deviceId = deviceId
        self.deviceToken = deviceToken
    }
}

public struct Model: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var provider: String
    public var account: String
    public var billing: String
    public var supportsImages: Bool
    public var efforts: [String]
    public var available: Bool
    public var problem: Problem?

    public init(id: String, name: String, provider: String, account: String, billing: String, supportsImages: Bool, efforts: [String], available: Bool, problem: Problem? = nil) {
        self.id = id
        self.name = name
        self.provider = provider
        self.account = account
        self.billing = billing
        self.supportsImages = supportsImages
        self.efforts = efforts
        self.available = available
        self.problem = problem
    }
}

public enum SessionSummaryOrigin: Codable, Hashable, Sendable {
    case user, quick, shion, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "user": .user
        case "quick": .quick
        case "shion": .shion
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .user: "user"
        case .quick: "quick"
        case .shion: "shion"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public enum SessionSummaryState: Codable, Hashable, Sendable {
    case idle, running, waiting, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "idle": .idle
        case "running": .running
        case "waiting": .waiting
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .idle: "idle"
        case .running: "running"
        case .waiting: "waiting"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct SessionSummary: Codable, Equatable, Sendable {
    public private(set) var type = "summary"
    public var sessionId: String
    public var title: String?
    public var activeBranchId: String
    public var origin: SessionSummaryOrigin
    public var folded: Bool?
    public var modelId: String
    public var state: SessionSummaryState
    public var activeRunId: String?
    public var unread: Bool
    public var needsAction: Bool
    public var updatedAt: Date

    public init(sessionId: String, title: String? = nil, activeBranchId: String, origin: SessionSummaryOrigin, folded: Bool? = nil, modelId: String, state: SessionSummaryState, activeRunId: String? = nil, unread: Bool, needsAction: Bool, updatedAt: Date) {
        self.sessionId = sessionId
        self.title = title
        self.activeBranchId = activeBranchId
        self.origin = origin
        self.folded = folded
        self.modelId = modelId
        self.state = state
        self.activeRunId = activeRunId
        self.unread = unread
        self.needsAction = needsAction
        self.updatedAt = updatedAt
    }
}

public struct Bootstrap: Codable, Equatable, Sendable {
    public private(set) var type = "index"
    public private(set) var protocolVersion = 1
    public var serverVersion: String
    public var models: [Model]
    public var sessions: [SessionSummary]
    public var pendingActionCount: Int

    public init(serverVersion: String, models: [Model], sessions: [SessionSummary], pendingActionCount: Int) {
        self.serverVersion = serverVersion
        self.models = models
        self.sessions = sessions
        self.pendingActionCount = pendingActionCount
    }
}

public enum ReadableImageMediaType: Codable, Hashable, Sendable {
    case imageJpeg, imagePng, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "image/jpeg": .imageJpeg
        case "image/png": .imagePng
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .imageJpeg: "image/jpeg"
        case .imagePng: "image/png"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// A separately uploaded image for this reference only. The original remains the downloadable file.
public struct ReadableImage: Codable, Equatable, Sendable {
    public var id: String
    public var mediaType: ReadableImageMediaType

    public init(id: String, mediaType: ReadableImageMediaType) {
        self.id = id
        self.mediaType = mediaType
    }
}

public enum RecordingSource: Codable, Hashable, Sendable {
    case microphone, computer, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "microphone": .microphone
        case "computer": .computer
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .microphone: "microphone"
        case .computer: "computer"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// A clock gap of ms at media offset atMs. The gap adds no playable samples.
public struct RecordingSleep: Codable, Equatable, Sendable {
    public var atMs: Int
    public var ms: Int

    public init(atMs: Int, ms: Int) {
        self.atMs = atMs
        self.ms = ms
    }
}

/// One Shion recording reference. Channel 0 is microphone and channel 1 is computer, even if only one was enabled.
public struct RecordingInfo: Codable, Equatable, Sendable {
    public var startedAt: Date
    public var sources: [RecordingSource]
    public var sleeps: [RecordingSleep]?

    public init(startedAt: Date, sources: [RecordingSource], sleeps: [RecordingSleep]? = nil) {
        self.startedAt = startedAt
        self.sources = sources
        self.sleeps = sleeps
    }
}

public enum TranscriptSource: Codable, Hashable, Sendable {
    case microphone, computer, both, mixed, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "microphone": .microphone
        case "computer": .computer
        case "both": .both
        case "mixed": .mixed
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .microphone: "microphone"
        case .computer: "computer"
        case .both: "both"
        case .mixed: "mixed"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Explicitly start or retry transcription for already submitted audio.
public struct TranscriptRequest: Codable, Equatable, Sendable {
    public var requestId: String
    public var source: TranscriptSource

    public init(requestId: String, source: TranscriptSource) {
        self.requestId = requestId
        self.source = source
    }
}

public enum TranscriptState: Codable, Hashable, Sendable {
    case queued, running, done, failed, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "queued": .queued
        case "running": .running
        case "done": .done
        case "failed": .failed
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .queued: "queued"
        case .running: "running"
        case .done: "done"
        case .failed: "failed"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct TranscriptStatus: Codable, Equatable, Sendable {
    public var state: TranscriptState
    public var untilMs: Int?
    public var problem: Problem?

    public init(state: TranscriptState, untilMs: Int? = nil, problem: Problem? = nil) {
        self.state = state
        self.untilMs = untilMs
        self.problem = problem
    }
}

/// Media time. A mixed audio transcript has no side.
public struct TranscriptSegment: Codable, Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var side: RecordingSource?
    public var text: String

    public init(startMs: Int, endMs: Int, side: RecordingSource? = nil, text: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.side = side
        self.text = text
    }
}

public struct Transcript: Codable, Equatable, Sendable {
    public var fileId: String
    public var durationMs: Int?
    public var transcript: TranscriptStatus
    public var segments: [TranscriptSegment]

    public init(fileId: String, durationMs: Int? = nil, transcript: TranscriptStatus, segments: [TranscriptSegment]) {
        self.fileId = fileId
        self.durationMs = durationMs
        self.transcript = transcript
        self.segments = segments
    }
}

public struct AskFile: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var mediaType: String
    public var readable: ReadableImage?
    public var recording: RecordingInfo?

    public init(id: String, name: String, mediaType: String, readable: ReadableImage? = nil, recording: RecordingInfo? = nil) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.readable = readable
        self.recording = recording
    }
}

public struct InputFile: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var mediaType: String
    public var size: Int
    public var width: Int?
    public var height: Int?
    public var durationMs: Int?
    public var recording: RecordingInfo?
    public var transcript: TranscriptStatus?
    public var readUntilMs: Int?
    public var unread: Bool?

    public init(id: String, name: String, mediaType: String, size: Int, width: Int? = nil, height: Int? = nil, durationMs: Int? = nil, recording: RecordingInfo? = nil, transcript: TranscriptStatus? = nil, readUntilMs: Int? = nil, unread: Bool? = nil) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.size = size
        self.width = width
        self.height = height
        self.durationMs = durationMs
        self.recording = recording
        self.transcript = transcript
        self.readUntilMs = readUntilMs
        self.unread = unread
    }
}

public enum AskOrigin: Codable, Hashable, Sendable {
    case user, quick, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "user": .user
        case "quick": .quick
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .user: "user"
        case .quick: "quick"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public enum AskWhenBusy: Codable, Hashable, Sendable {
    case followUp, steer, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "followUp": .followUp
        case "steer": .steer
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .followUp: "followUp"
        case .steer: "steer"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct Ask: Codable, Equatable, Sendable {
    public var branchId: String
    public var inputId: String
    public var create: Bool?
    public var origin: AskOrigin?
    public var text: String
    public var files: [AskFile]?
    public var timeZone: String?
    public var modelId: String
    public var effort: String?
    public var withoutMemory: Bool?
    public var whenBusy: AskWhenBusy?

    public init(branchId: String, inputId: String, create: Bool? = nil, origin: AskOrigin? = nil, text: String, files: [AskFile]? = nil, timeZone: String? = nil, modelId: String, effort: String? = nil, withoutMemory: Bool? = nil, whenBusy: AskWhenBusy? = nil) {
        self.branchId = branchId
        self.inputId = inputId
        self.create = create
        self.origin = origin
        self.text = text
        self.files = files
        self.timeZone = timeZone
        self.modelId = modelId
        self.effort = effort
        self.withoutMemory = withoutMemory
        self.whenBusy = whenBusy
    }
}

public enum InputPhase: Codable, Hashable, Sendable {
    case queued, running, done, stopped, failed, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "queued": .queued
        case "running": .running
        case "done": .done
        case "stopped": .stopped
        case "failed": .failed
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .queued: "queued"
        case .running: "running"
        case .done: "done"
        case .stopped: "stopped"
        case .failed: "failed"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct Accepted: Codable, Equatable, Sendable {
    public var sessionId: String
    public var branchId: String
    public var inputId: String
    public var phase: InputPhase
    public var runId: String?
    public var deduplicated: Bool

    public init(sessionId: String, branchId: String, inputId: String, phase: InputPhase, runId: String? = nil, deduplicated: Bool) {
        self.sessionId = sessionId
        self.branchId = branchId
        self.inputId = inputId
        self.phase = phase
        self.runId = runId
        self.deduplicated = deduplicated
    }
}

public struct Retry: Codable, Equatable, Sendable {
    public var requestId: String
    public var branchId: String
    public var inputId: String

    public init(requestId: String, branchId: String, inputId: String) {
        self.requestId = requestId
        self.branchId = branchId
        self.inputId = inputId
    }
}

public struct Read: Codable, Equatable, Sendable {
    public var requestId: String
    public var branchId: String
    public var seenThrough: Date

    public init(requestId: String, branchId: String, seenThrough: Date) {
        self.requestId = requestId
        self.branchId = branchId
        self.seenThrough = seenThrough
    }
}

public enum StopTargetType: Codable, Hashable, Sendable {
    case input, run, retry, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "input": .input
        case "run": .run
        case "retry": .retry
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .input: "input"
        case .run: "run"
        case .retry: "retry"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct StopTarget: Codable, Equatable, Sendable {
    public var type: StopTargetType
    public var id: String

    public init(type: StopTargetType, id: String) {
        self.type = type
        self.id = id
    }
}

public struct Stop: Codable, Equatable, Sendable {
    public var requestId: String
    public var branchId: String
    public var target: StopTarget

    public init(requestId: String, branchId: String, target: StopTarget) {
        self.requestId = requestId
        self.branchId = branchId
        self.target = target
    }
}

public enum StopResultOutcome: Codable, Hashable, Sendable {
    case cancelledBeforeStart, withdrawn, stopping, alreadyFinished, alreadyStopped, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "cancelledBeforeStart": .cancelledBeforeStart
        case "withdrawn": .withdrawn
        case "stopping": .stopping
        case "alreadyFinished": .alreadyFinished
        case "alreadyStopped": .alreadyStopped
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .cancelledBeforeStart: "cancelledBeforeStart"
        case .withdrawn: "withdrawn"
        case .stopping: "stopping"
        case .alreadyFinished: "alreadyFinished"
        case .alreadyStopped: "alreadyStopped"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct StopResult: Codable, Equatable, Sendable {
    public var requestId: String
    public var target: StopTarget
    public var stopApplied: Bool
    public var outcome: StopResultOutcome
    public var activeRunId: String?

    public init(requestId: String, target: StopTarget, stopApplied: Bool, outcome: StopResultOutcome, activeRunId: String? = nil) {
        self.requestId = requestId
        self.target = target
        self.stopApplied = stopApplied
        self.outcome = outcome
        self.activeRunId = activeRunId
    }
}

/// The immutable UTF-8 snapshot of an opened page. The timestamp belongs to this retrieval.
public struct OpenedPage: Codable, Equatable, Sendable {
    public var fileId: String
    public var name: String
    public var at: Date

    public init(fileId: String, name: String, at: Date) {
        self.fileId = fileId
        self.name = name
        self.at = at
    }
}

/// A quote from one referenced version. found only reports whether the original wording matched.
public struct Cite: Codable, Equatable, Sendable {
    public var mark: String
    public var fileId: String
    public var name: String
    public var quote: String
    public var found: Bool
    public var url: String?
    public var page: Int?
    public var startMs: Int?
    public var endMs: Int?

    public init(mark: String, fileId: String, name: String, quote: String, found: Bool, url: String? = nil, page: Int? = nil, startMs: Int? = nil, endMs: Int? = nil) {
        self.mark = mark
        self.fileId = fileId
        self.name = name
        self.quote = quote
        self.found = found
        self.url = url
        self.page = page
        self.startMs = startMs
        self.endMs = endMs
    }
}

public struct TextBlock: Codable, Equatable, Sendable {
    public private(set) var type = "text"
    public var id: String
    public var text: String
    public var cites: [Cite]?

    public init(id: String, text: String, cites: [Cite]? = nil) {
        self.id = id
        self.text = text
        self.cites = cites
    }
}

public enum SearchDataState: Codable, Hashable, Sendable {
    case running, done, failed, stopped, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "running": .running
        case "done": .done
        case "failed": .failed
        case "stopped": .stopped
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .running: "running"
        case .done: "done"
        case .failed: "failed"
        case .stopped: "stopped"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct SearchData: Codable, Equatable, Sendable {
    public var tool: String
    public var query: String
    public var state: SearchDataState
    public var url: String?
    public var opened: OpenedPage?
    public var problem: Problem?

    public init(tool: String, query: String, state: SearchDataState, url: String? = nil, opened: OpenedPage? = nil, problem: Problem? = nil) {
        self.tool = tool
        self.query = query
        self.state = state
        self.url = url
        self.opened = opened
        self.problem = problem
    }
}

/// One public search or page read in display order. fallbackText is the plain-text query or address.
public struct SearchBlock: Codable, Equatable, Sendable {
    public private(set) var type = "search"
    public var id: String
    public var fallbackText: String
    public var data: SearchData

    public init(id: String, fallbackText: String, data: SearchData) {
        self.id = id
        self.fallbackText = fallbackText
        self.data = data
    }
}

/// Unrecognized presentation only. The client must display fallbackText as inert text.
public struct ExtensionBlock: Codable, Equatable, Sendable {
    public var type: String
    public var id: String
    public var fallbackText: String
    public var data: [String: JSONValue]?

    public init(type: String, id: String, fallbackText: String, data: [String: JSONValue]? = nil) {
        self.type = type
        self.id = id
        self.fallbackText = fallbackText
        self.data = data
    }
}

public enum Block: Codable, Equatable, Sendable {
    case text(TextBlock)
    case search(SearchBlock)
    case unknown(ExtensionBlock)

    private enum Key: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "text": self = .text(try TextBlock(from: decoder))
        case "search": self = .search(try SearchBlock(from: decoder))
        default: self = .unknown(try ExtensionBlock(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .text(let value): try value.encode(to: encoder)
        case .search(let value): try value.encode(to: encoder)
        case .unknown(let value): try value.encode(to: encoder)
        }
    }
}

public struct Input: Codable, Equatable, Sendable {
    public private(set) var type = "input"
    public var inputId: String
    public var text: String
    public var files: [InputFile]?
    public var phase: InputPhase
    public var at: Date
    public var problem: Problem?

    public init(inputId: String, text: String, files: [InputFile]? = nil, phase: InputPhase, at: Date, problem: Problem? = nil) {
        self.inputId = inputId
        self.text = text
        self.files = files
        self.phase = phase
        self.at = at
        self.problem = problem
    }
}

public enum AnswerPhase: Codable, Hashable, Sendable {
    case running, done, stopped, failed, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "running": .running
        case "done": .done
        case "stopped": .stopped
        case "failed": .failed
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .running: "running"
        case .done: "done"
        case .stopped: "stopped"
        case .failed: "failed"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct Answer: Codable, Equatable, Sendable {
    public private(set) var type = "answer"
    public var answerId: String
    public var runId: String
    public var inputIds: [String]
    public var modelId: String
    public var blocks: [Block]
    public var phase: AnswerPhase
    public var at: Date
    public var problem: Problem?

    public init(answerId: String, runId: String, inputIds: [String], modelId: String, blocks: [Block], phase: AnswerPhase, at: Date, problem: Problem? = nil) {
        self.answerId = answerId
        self.runId = runId
        self.inputIds = inputIds
        self.modelId = modelId
        self.blocks = blocks
        self.phase = phase
        self.at = at
        self.problem = problem
    }
}

public enum Line: Codable, Equatable, Sendable {
    case input(Input)
    case answer(Answer)
    case unknown(String)

    private enum Key: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "input": self = .input(try Input(from: decoder))
        case "answer": self = .answer(try Answer(from: decoder))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .input(let value): try value.encode(to: encoder)
        case .answer(let value): try value.encode(to: encoder)
        case .unknown(let type):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(type, forKey: .type)
        }
    }
}

public struct SubscribeIndex: Codable, Equatable, Sendable {
    public private(set) var type = "subscribe"
    public var sub: String
    public private(set) var scope = "index"

    public init(sub: String) {
        self.sub = sub
    }
}

public struct SubscribeSession: Codable, Equatable, Sendable {
    public private(set) var type = "subscribe"
    public var sub: String
    public private(set) var scope = "session"
    public var sessionId: String
    public var from: String?
    public var older: Int?

    public init(sub: String, sessionId: String, from: String? = nil, older: Int? = nil) {
        self.sub = sub
        self.sessionId = sessionId
        self.from = from
        self.older = older
    }
}

public struct Unsubscribe: Codable, Equatable, Sendable {
    public private(set) var type = "unsubscribe"
    public var sub: String

    public init(sub: String) {
        self.sub = sub
    }
}

public enum ClientFrame: Codable, Equatable, Sendable {
    case subscribeIndex(SubscribeIndex)
    case subscribeSession(SubscribeSession)
    case unsubscribe(Unsubscribe)
    case unknown(String)

    private enum Key: String, CodingKey { case type, scope }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch (type, try container.decodeIfPresent(String.self, forKey: .scope)) {
        case ("subscribe", "index"): self = .subscribeIndex(try SubscribeIndex(from: decoder))
        case ("subscribe", "session"): self = .subscribeSession(try SubscribeSession(from: decoder))
        case ("unsubscribe", _): self = .unsubscribe(try Unsubscribe(from: decoder))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .subscribeIndex(let value): try value.encode(to: encoder)
        case .subscribeSession(let value): try value.encode(to: encoder)
        case .unsubscribe(let value): try value.encode(to: encoder)
        case .unknown(let type):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(type, forKey: .type)
        }
    }
}

public struct SessionView: Codable, Equatable, Sendable {
    public private(set) var type = "session"
    public var summary: SessionSummary
    public var lines: [Line]
    public var hasOlder: Bool

    public init(summary: SessionSummary, lines: [Line], hasOlder: Bool) {
        self.summary = summary
        self.lines = lines
        self.hasOlder = hasOlder
    }
}

public enum SnapshotValue: Codable, Equatable, Sendable {
    case index(Bootstrap)
    case session(SessionView)
    case unknown(String)

    private enum Key: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "index": self = .index(try Bootstrap(from: decoder))
        case "session": self = .session(try SessionView(from: decoder))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .index(let value): try value.encode(to: encoder)
        case .session(let value): try value.encode(to: encoder)
        case .unknown(let type):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(type, forKey: .type)
        }
    }
}

public struct Snapshot: Codable, Equatable, Sendable {
    public private(set) var type = "snapshot"
    public var sub: String
    public var n: Int
    public var value: SnapshotValue

    public init(sub: String, n: Int, value: SnapshotValue) {
        self.sub = sub
        self.n = n
        self.value = value
    }
}

public enum PutItem: Codable, Equatable, Sendable {
    case summary(SessionSummary)
    case input(Input)
    case answer(Answer)
    case unknown(String)

    private enum Key: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "summary": self = .summary(try SessionSummary(from: decoder))
        case "input": self = .input(try Input(from: decoder))
        case "answer": self = .answer(try Answer(from: decoder))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .summary(let value): try value.encode(to: encoder)
        case .input(let value): try value.encode(to: encoder)
        case .answer(let value): try value.encode(to: encoder)
        case .unknown(let type):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(type, forKey: .type)
        }
    }
}

public struct Put: Codable, Equatable, Sendable {
    public private(set) var type = "put"
    public var sub: String
    public var n: Int
    public var item: PutItem

    public init(sub: String, n: Int, item: PutItem) {
        self.sub = sub
        self.n = n
        self.item = item
    }
}

public struct Append: Codable, Equatable, Sendable {
    public private(set) var type = "append"
    public var sub: String
    public var n: Int
    public var answerId: String
    public var blockId: String
    public var text: String

    public init(sub: String, n: Int, answerId: String, blockId: String, text: String) {
        self.sub = sub
        self.n = n
        self.answerId = answerId
        self.blockId = blockId
        self.text = text
    }
}

public enum GoneReason: Codable, Hashable, Sendable {
    case unavailable, revoked, unknown(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = switch raw {
        case "unavailable": .unavailable
        case "revoked": .revoked
        default: .unknown(raw)
        }
    }

    public var raw: String {
        switch self {
        case .unavailable: "unavailable"
        case .revoked: "revoked"
        case .unknown(let raw): raw
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

public struct Gone: Codable, Equatable, Sendable {
    public private(set) var type = "gone"
    public var sub: String
    public var n: Int
    public var reason: GoneReason

    public init(sub: String, n: Int, reason: GoneReason) {
        self.sub = sub
        self.n = n
        self.reason = reason
    }
}

public enum ServerFrame: Codable, Equatable, Sendable {
    case snapshot(Snapshot)
    case put(Put)
    case append(Append)
    case gone(Gone)
    case unknown(String)

    private enum Key: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "snapshot": self = .snapshot(try Snapshot(from: decoder))
        case "put": self = .put(try Put(from: decoder))
        case "append": self = .append(try Append(from: decoder))
        case "gone": self = .gone(try Gone(from: decoder))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .snapshot(let value): try value.encode(to: encoder)
        case .put(let value): try value.encode(to: encoder)
        case .append(let value): try value.encode(to: encoder)
        case .gone(let value): try value.encode(to: encoder)
        case .unknown(let type):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(type, forKey: .type)
        }
    }
}
