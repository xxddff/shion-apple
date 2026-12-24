import Foundation
import ShionProtocol
@testable import ShionKit
@testable import ShionUI

/// Realistic Protocol v1 JSONL replay scenarios and paired-offline test harnesses for M2 UI verification.
enum M2SampleFixtures {
    static let serverURL = URL(string: "https://shion.local:8443")!
    static let serverAURL = URL(string: "https://a.shion.test")!
    static let serverBURL = URL(string: "https://b.shion.test")!

    static func unknownBlockFallbackText(for language: ShionLanguage) -> String {
        switch language.resolved() {
        case .zhHans:
            return "请更新客户端后查看此核对卡片"
        case .ja:
            return "クライアントを更新してこの確認カードを表示してください"
        case .en, .system:
            return "Update client to view this verification card."
        }
    }

    static func catalogModels() -> [[String: Any]] {
        [
            [
                "id": "anthropic/claude-sonnet-4-6",
                "name": "Claude Sonnet 4.6",
                "provider": "Anthropic",
                "account": "研究组",
                "billing": "subscription",
                "supportsImages": true,
                "efforts": ["low", "medium", "high"],
                "available": true
            ],
            [
                "id": "openai/gpt-5-4",
                "name": "GPT-5.4",
                "provider": "OpenAI",
                "account": "API",
                "billing": "api",
                "supportsImages": true,
                "efforts": ["low", "medium", "high"],
                "available": true
            ],
            [
                "id": "google/gemini-pro",
                "name": "Gemini Pro",
                "provider": "Google",
                "account": "备用",
                "billing": "api",
                "supportsImages": false,
                "efforts": [] as [String],
                "available": false,
                "problem": [
                    "code": "account_unavailable",
                    "params": ["account": "备用"]
                ]
            ]
        ]
    }

    static func indexSummaries(for language: ShionLanguage) -> (active: [String: Any], all: [[String: Any]]) {
        let resolved = language.resolved()
        let activeTitle: String
        let shionTitle: String
        let runningTitle: String
        let foldedQuickTitle: String

        switch resolved {
        case .zhHans:
            activeTitle = "回信语气与离线草稿衔接"
            shionTitle = "核对两份评审通知的日期出入"
            runningTitle = "整理春季研讨文献提纲"
            foldedQuickTitle = "昨天随手查的会议室门禁"
        case .ja:
            activeTitle = "返信の語調とオフライン下書きの整理"
            shionTitle = "審査通知の日程不一致の確認"
            runningTitle = "春学期ゼミ文献の要点整理"
            foldedQuickTitle = "昨日さっと聞いた会議室ロック確認"
        case .en, .system:
            activeTitle = "Reply Tone & Offline Draft Continuity"
            shionTitle = "Verify Date Mismatch Across Notices"
            runningTitle = "Spring Seminar Literature Outline"
            foldedQuickTitle = "Yesterday's Room Access Quick Check"
        }

        let active: [String: Any] = [
            "type": "summary",
            "sessionId": "S-editorial",
            "title": activeTitle,
            "activeBranchId": "B-editorial",
            "origin": "user",
            "modelId": "anthropic/claude-sonnet-4-6",
            "state": "idle",
            "unread": false,
            "needsAction": false,
            "updatedAt": "2026-12-24T10:18:00Z"
        ]
        let shionOpened: [String: Any] = [
            "type": "summary",
            "sessionId": "S-shion-invite",
            "title": shionTitle,
            "activeBranchId": "B-shion-invite",
            "origin": "shion",
            "modelId": "anthropic/claude-sonnet-4-6",
            "state": "idle",
            "unread": true,
            "needsAction": true,
            "updatedAt": "2026-12-24T09:52:00Z"
        ]
        let runningBackground: [String: Any] = [
            "type": "summary",
            "sessionId": "S-bg-running",
            "title": runningTitle,
            "activeBranchId": "B-bg-running",
            "origin": "user",
            "modelId": "openai/gpt-5-4",
            "state": "running",
            "activeRunId": "R-bg-1",
            "unread": false,
            "needsAction": false,
            "updatedAt": "2026-12-24T09:25:00Z"
        ]

        let foldedQuick: [String: Any] = [
            "type": "summary",
            "sessionId": "S-folded-quick",
            "title": foldedQuickTitle,
            "activeBranchId": "B-folded-quick",
            "origin": "quick",
            "folded": true,
            "modelId": "anthropic/claude-sonnet-4-6",
            "state": "idle",
            "unread": false,
            "needsAction": false,
            "updatedAt": "2026-12-23T18:10:00Z"
        ]

        return (active, [active, shionOpened, runningBackground, foldedQuick])
    }

    /// Rich multi-turn editorial conversation JSONL featuring:
    /// - 3 realistic models (`anthropic/claude-sonnet-4-6`, `openai/gpt-5-4`, unavailable `google/gemini-pro`)
    /// - 3 sidebar sessions (active user talk, `"shion"`-origin `unread + needsAction` talk, and `running` talk)
    /// - Rich editorial Markdown (intro paragraph, bullet points, fenced `swift` code block)
    /// - Inert unknown extension block (`future.card` with `{"action":"approve"}`)
    /// - Follow-up question + stopped partial answer, plus optional `409 model_busy` refused ask
    static func onlineEditorialConversation(
        language: ShionLanguage = .zhHans,
        includeRefusedAsk: Bool = false
    ) -> String {
        let resolved = language.resolved()
        let (activeSummary, allSummaries) = indexSummaries(for: resolved)
        let fallbackText = unknownBlockFallbackText(for: resolved)

        let q1: String
        let a1Markdown: String
        let q2: String
        let a2Stopped: String
        let refusedPrompt: String

        switch resolved {
        case .zhHans:
            q1 = "帮我推敲这封项目延期说明的语气，并顺便核对断网重连时的草稿保护规则。"
            a1Markdown = """
            建议把说明控制在两段之内：先坦诚给出新的里程碑日期，再交代已经锁定的前置准备工作，语气自然稳重、不显得推诿。

            - **先给确定结论**：首句直接写明顺延至下周三提交终稿，减少对方往返确认的负担。
            - **两秒闪断缓冲**：刚合盖唤醒或切换网络时先走 `effectiveState(at:)`，避免界面无谓闪烁离线提示。

            ```swift
            let effective = shion.link.effectiveState(at: .now)
            if case .online = effective {
                talk.send()
            }
            ```
            """
            q2 = "再补一句简短收尾，请评审组在周四中午前确认场地时间。"
            a2Stopped = "可以这样收束：「若以上时间安排没有冲突，烦请在周四中午前回复确认，我们好同步锁定会议室。」"
            refusedPrompt = "另外切到高强度档再检查一遍称呼细节。"

        case .ja:
            q1 = "この日程調整メールの語調を整えつつ、瞬断時の下書き保護の仕組みを確認したいです。"
            a1Markdown = """
            全体を二段落に絞ると落ち着いて伝わります。冒頭で新しい提出日を明確に伝え、続けて完了済みの準備を添える構成が自然です。

            - **結論を先に置く**：最初の文で来週水曜日の提出予定を明記し、相手の確認コストを下げます。
            - **2秒の再接続猶予**：スリープ復帰直後の瞬断は `effectiveState(at:)` で吸収し、下書きをそのまま保ちます。

            ```swift
            let effective = shion.link.effectiveState(at: .now)
            if case .online = effective {
                talk.send()
            }
            ```
            """
            q2 = "最後に一文だけ結びを添えて、木曜正午までの返信をお願いしてください。"
            a2Stopped = "結びの一文です。「上記の日程で差し支えなければ、木曜正午までにご一報いただけますと幸いです。」"
            refusedPrompt = "念のため敬称の表記ももう一度だけ確認してください。"

        case .en, .system:
            q1 = "Help me refine the tone of this schedule update note and verify how offline draft protection behaves."
            a1Markdown = """
            Keeping the note to two calm paragraphs works best: lead directly with the revised date, then note the groundwork already locked in.

            - **Lead with certainty**: State the Wednesday delivery date in the opening sentence so reviewers need zero guesswork.
            - **Two-second reconnect grace**: Brief wake or Wi-Fi transitions stay calm through `effectiveState(at:)` while keeping drafts untouched.

            ```swift
            let effective = shion.link.effectiveState(at: .now)
            if case .online = effective {
                talk.send()
            }
            ```
            """
            q2 = "Add a brief closing line asking the panel to confirm the room slot by Thursday noon."
            a2Stopped = "Suggested closing: “If this revised slot works for everyone, please let us know by Thursday noon so we can confirm the room.”"
            refusedPrompt = "Also double-check the salutation under high thinking effort."
        }

        var steps: [[String: Any]] = [
            [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "idx-main",
                    "scope": "index"
                ]
            ],
            [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "idx-main",
                    "n": 0,
                    "value": [
                        "type": "index",
                        "protocolVersion": 1,
                        "serverVersion": "0.2.0",
                        "models": catalogModels(),
                        "sessions": allSummaries,
                        "pendingActionCount": 1
                    ]
                ]
            ],
            [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "sub-editorial",
                    "scope": "session",
                    "sessionId": "S-editorial"
                ]
            ],
            [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "sub-editorial",
                    "n": 0,
                    "value": [
                        "type": "session",
                        "summary": activeSummary,
                        "hasOlder": true,
                        "lines": [
                            [
                                "type": "input",
                                "inputId": "Q1",
                                "phase": "done",
                                "at": "2026-12-24T10:14:00Z",
                                "text": q1
                            ],
                            [
                                "type": "answer",
                                "answerId": "A1",
                                "runId": "R1",
                                "inputIds": ["Q1"],
                                "modelId": "anthropic/claude-sonnet-4-6",
                                "phase": "done",
                                "at": "2026-12-24T10:15:00Z",
                                "blocks": [
                                    [
                                        "type": "text",
                                        "id": "T1",
                                        "text": a1Markdown
                                    ],
                                    [
                                        "id": "ext1",
                                        "type": "future.card",
                                        "fallbackText": fallbackText,
                                        "data": ["action": "approve"]
                                    ]
                                ]
                            ],
                            [
                                "type": "input",
                                "inputId": "Q2",
                                "phase": "done",
                                "at": "2026-12-24T10:17:00Z",
                                "text": q2
                            ],
                            [
                                "type": "answer",
                                "answerId": "A2",
                                "runId": "R2",
                                "inputIds": ["Q2"],
                                "modelId": "anthropic/claude-sonnet-4-6",
                                "phase": "stopped",
                                "at": "2026-12-24T10:18:00Z",
                                "blocks": [
                                    [
                                        "type": "text",
                                        "id": "T2",
                                        "text": a2Stopped
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        if includeRefusedAsk {
            steps.append([
                "step": "request",
                "key": "ask-refused-1",
                "op": "ask",
                "sessionId": "S-editorial",
                "body": [
                    "branchId": "B-editorial",
                    "inputId": "Q3-refused",
                    "modelId": "anthropic/claude-sonnet-4-6",
                    "text": refusedPrompt
                ]
            ])
            steps.append([
                "step": "reply",
                "key": "ask-refused-1",
                "status": 422,
                "body": [
                    "code": "unsupported_effort",
                    "params": ["effort": "xhigh"]
                ]
            ])
        }

        return encodeJSONL(steps)
    }

    /// Compact 1-turn Quick Ask replay conversation for `QuickAskPanelTests`.
    static func quickAskConversation() -> String {
        let summary: [String: Any] = [
            "type": "summary",
            "sessionId": "S-quick",
            "title": "下周评审会最先确认的一件事",
            "activeBranchId": "B-quick",
            "origin": "user",
            "modelId": "anthropic/claude-sonnet-4-6",
            "state": "idle",
            "unread": false,
            "needsAction": false,
            "updatedAt": "2026-12-24T10:25:00Z"
        ]

        let steps: [[String: Any]] = [
            [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "idx-quick",
                    "scope": "index"
                ]
            ],
            [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "idx-quick",
                    "n": 0,
                    "value": [
                        "type": "index",
                        "protocolVersion": 1,
                        "serverVersion": "0.2.0",
                        "models": catalogModels(),
                        "sessions": [summary],
                        "pendingActionCount": 0
                    ]
                ]
            ],
            [
                "step": "send",
                "frame": [
                    "type": "subscribe",
                    "sub": "sub-quick",
                    "scope": "session",
                    "sessionId": "S-quick"
                ]
            ],
            [
                "step": "receive",
                "frame": [
                    "type": "snapshot",
                    "sub": "sub-quick",
                    "n": 0,
                    "value": [
                        "type": "session",
                        "summary": summary,
                        "hasOlder": false,
                        "lines": [
                            [
                                "type": "input",
                                "inputId": "Q-quick-1",
                                "phase": "done",
                                "at": "2026-12-24T10:24:30Z",
                                "text": "两句话总结下周评审会最需要先确认的一件事。"
                            ],
                            [
                                "type": "answer",
                                "answerId": "A-quick-1",
                                "runId": "R-quick-1",
                                "inputIds": ["Q-quick-1"],
                                "modelId": "anthropic/claude-sonnet-4-6",
                                "phase": "done",
                                "at": "2026-12-24T10:25:00Z",
                                "blocks": [
                                    [
                                        "type": "text",
                                        "id": "T-quick-1",
                                        "text": "最需要先敲定周三主评审人的到场时段。只要主评审人时段落定，场地与材料分发都能在当天同步锁定。"
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        return encodeJSONL(steps)
    }

    /// Constructs a paired `Shion` instance that populates its sidebar index and models, then drops into
    /// `.offline(since: .now.addingTimeInterval(-10), problem: Problem(.connectionLost))` (past the 2s grace window)
    /// while preserving `draftText` in the active `.main` composer. Caller should call `shion.stop()` when finished.
    @MainActor
    static func makeOfflineDraftPreservedShion(
        language: ShionLanguage = .zhHans,
        draftText: String
    ) async throws -> Shion {
        let (_, allSummaries) = indexSummaries(for: language)
        let indexValue: [String: Any] = [
            "type": "index",
            "protocolVersion": 1,
            "serverVersion": "0.2.0",
            "models": catalogModels(),
            "sessions": allSummaries,
            "pendingActionCount": 1
        ]
        let indexTemplateData = try JSONSerialization.data(withJSONObject: indexValue, options: [.sortedKeys])

        let gate = OfflineConnectionGate(indexValueJSON: indexTemplateData)
        let openSocket: HTTPServer.OpenSocket = { _ in
            try gate.openNext()
        }
        let shion = Shion(
            keys: PairedFixtureKeys(address: serverURL),
            shelf: Shelf(folder: nil),
            tools: Tools(
                sleep: { _ in try? await Task.sleep(for: .seconds(3600)) },
                now: { Date.now.addingTimeInterval(-10) }
            )
        ) { access in
            HTTPServer(base: access.address, token: access.token, openSocket: openSocket)
        }

        shion.start()
        for _ in 0..<200 {
            if case .offline = shion.link { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        let mainTalk = shion.newTalk(in: .main)
        shion.show(mainTalk, in: .main)
        mainTalk.draft.text = draftText
        return shion
    }

    /// Constructs a `Shion` instance backed by a real temporary on-disk `Shelf` and an in-memory
    /// multi-server dictionary (`https://a.shion.test`, `https://b.shion.test`, etc.) with fast test timers.
    /// Caller should call `shion.stop()` and remove `shelfFolder` in `defer`.
    @MainActor
    static func makeMultiServerShion(
        servers: [URL: UITestFakeServer],
        keys: UITestMemoryKeys = UITestMemoryKeys(),
        shelfFolder: URL
    ) -> Shion {
        let unmappedServer = UITestFakeServer(tokenPrefix: "unmapped", initiallyUp: false)
        let tools = Tools(
            sleep: { wait in
                if wait == .seconds(20) {
                    try? await Task.sleep(for: .seconds(3600))
                } else if wait == .seconds(3) {
                    try? await Task.sleep(for: .milliseconds(150))
                } else {
                    try? await Task.sleep(for: .milliseconds(15))
                }
            }
        )
        return Shion(keys: keys, shelf: Shelf(folder: shelfFolder), tools: tools) { access in
            if let exact = servers[access.address] {
                return exact
            }
            return servers.first(where: { $0.key.host() == access.address.host() })?.value ?? unmappedServer
        }
    }

    private static func encodeJSONL(_ steps: [[String: Any]]) -> String {
        steps.compactMap { step in
            guard let data = try? JSONSerialization.data(withJSONObject: step, options: [.sortedKeys]) else {
                return nil
            }
            return String(decoding: data, as: UTF8.self)
        }
        .joined(separator: "\n")
    }
}

private struct PairedFixtureKeys: Keys {
    let address: URL
    func load() throws -> Access? { Access(address: address, token: "fixture-paired-token") }
    func save(_ access: Access?) throws {}
}

private final class OfflineConnectionGate: @unchecked Sendable {
    private let lock = NSLock()
    private let indexValueJSON: Data
    private var attempts = 0

    init(indexValueJSON: Data) {
        self.indexValueJSON = indexValueJSON
    }

    func openNext() throws(ServerError) -> any Connection {
        let currentAttempt: Int = lock.withLock {
            attempts += 1
            return attempts
        }
        guard currentAttempt == 1 else {
            throw .unreachable(Problem(.connectionLost))
        }
        return OneShotIndexThenDropConnection(indexValueJSON: indexValueJSON)
    }
}

private final class OneShotIndexThenDropConnection: Connection, @unchecked Sendable {
    private let lock = NSLock()
    private let indexValueJSON: Data
    private var delivered = false
    private var pendingContinuation: CheckedContinuation<Data, any Error>?
    private var queuedSnapshot: Data?

    init(indexValueJSON: Data) {
        self.indexValueJSON = indexValueJSON
    }

    func send(_ message: Data) async throws(ServerError) {
        guard let obj = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any],
              (obj["scope"] as? String) == "index",
              let sub = obj["sub"] as? String,
              let indexObj = try? JSONSerialization.jsonObject(with: indexValueJSON)
        else {
            return
        }
        let frame: [String: Any] = [
            "type": "snapshot",
            "sub": sub,
            "n": 0,
            "value": indexObj
        ]
        guard let frameData = try? JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys]) else {
            return
        }
        let waiter: CheckedContinuation<Data, any Error>? = lock.withLock {
            if let cont = pendingContinuation {
                pendingContinuation = nil
                return cont
            }
            queuedSnapshot = frameData
            return nil
        }
        waiter?.resume(returning: frameData)
    }

    func receive() async throws(ServerError) -> Data {
        let shouldThrow: Bool = lock.withLock {
            if delivered { return true }
            return false
        }
        if shouldThrow {
            throw .unreachable(Problem(.connectionLost))
        }

        do {
            let payload: Data = try await withCheckedThrowingContinuation { cont in
                let ready: Data? = lock.withLock {
                    if let data = queuedSnapshot {
                        queuedSnapshot = nil
                        return data
                    }
                    pendingContinuation = cont
                    return nil
                }
                if let ready {
                    cont.resume(returning: ready)
                }
            }
            lock.withLock { delivered = true }
            return payload
        } catch {
            throw .unreachable(Problem(.connectionLost))
        }
    }

    func ping() async throws(ServerError) {}

    func close() {
        let waiter: CheckedContinuation<Data, any Error>? = lock.withLock {
            let cont = pendingContinuation
            pendingContinuation = nil
            return cont
        }
        waiter?.resume(throwing: ServerError.unreachable(Problem(.connectionLost)))
    }
}

// MARK: - Lightweight In-Memory Multi-Server & Device-Revocation Harness for Real-Window UI Tests

/// 界面测试里的假服务端都不转写，不用各写一遍。只在测试里有，App 里的一个也不能漏。
extension Server {
    func transcript(_ file: String, source: TranscriptSource) async throws(ServerError) -> Transcript { throw .unreachable(Problem(.serverNotFound)) }
    func transcribe(_ file: String, _ request: TranscriptRequest) async throws(ServerError) -> TranscriptStatus { throw .unreachable(Problem(.serverNotFound)) }
}

actor UITestFakeServer: Server {
    static let validPairingCode = "654321"
    static let defaultModelID = "anthropic/claude-sonnet-4-6"

    private(set) var lines: [String: [ShionProtocol.Line]] = [:]
    private(set) var heads: [String: SessionSummary] = [:]
    private(set) var bodies: [Data] = []
    private(set) var readReceipts: [(session: String, seenThrough: Date)] = []
    private(set) var connects = 0
    private var cancelled = Set<String>()
    private var live: UITestFakeConnection?
    private var watchings: [String: (session: String, n: Int)] = [:]
    private var index: (sub: String, n: Int)?
    private var pairCount = 0

    let tokenPrefix: String
    var up: Bool
    var revoked = false
    var answersAtOnce = true
    var customModels: [Model]?

    init(tokenPrefix: String = "uitest-token", initiallyUp: Bool = true) {
        self.tokenPrefix = tokenPrefix
        self.up = initiallyUp
    }

    func setUp(_ value: Bool) { up = value }
    func setRevoked(_ value: Bool) { revoked = value }
    func setAnswersAtOnce(_ value: Bool) { answersAtOnce = value }
    func setCustomModels(_ models: [Model]?) { customModels = models }

    func pair(code: String, deviceName: String) async throws(ServerError) -> PairResponse {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        guard !revoked else { throw .unpaired(Problem(.revoked)) }
        guard code == Self.validPairingCode else {
            throw .refused(status: 403, Problem(code: "pairing_code_invalid", params: [:]))
        }
        pairCount += 1
        return PairResponse(deviceId: "dev-\(pairCount)", deviceToken: "\(tokenPrefix)-\(pairCount)")
    }

    func ask(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if revoked { throw .unpaired(Problem(.revoked)) }
        bodies.append(body)
        guard let ask = try? Wire.decode(Ask.self, from: body) else {
            throw .unreachable(Problem(.notShion))
        }
        if ask.branchId.isEmpty {
            throw .refused(status: 400, Problem(code: "invalid_request", params: [:]))
        }
        if let head = heads[session], head.activeBranchId != ask.branchId {
            throw .refused(status: 409, Problem(code: "branch_changed", params: [:]))
        }
        let known = lines[session]?.contains { line in
            switch line {
            case .input(let input): input.inputId == ask.inputId
            case .answer(let answer): answer.answerId == ask.inputId
            case .unknown: false
            }
        } ?? false
        if !known {
            guard heads[session] != nil || ask.create == true else {
                throw .refused(status: 404, Problem(code: "unavailable", params: [:]))
            }
            let summary = SessionSummary(
                sessionId: session,
                title: heads[session]?.title ?? String(ask.text.prefix(24)),
                activeBranchId: ask.branchId,
                origin: .user,
                modelId: ask.modelId,
                state: answersAtOnce ? .idle : .running,
                unread: false,
                needsAction: false,
                updatedAt: .now
            )
            heads[session] = summary
            let stopped = cancelled.contains(ask.inputId)
            let inputLine: ShionProtocol.Line = .input(
                Input(
                    inputId: ask.inputId,
                    text: ask.text,
                    phase: stopped ? .stopped : (answersAtOnce ? .done : .running),
                    at: .now
                )
            )
            lines[session, default: []].append(inputLine)
            pushIndex(.summary(summary))
            push(session, inputLine)
            if answersAtOnce, !stopped {
                let answerLine: ShionProtocol.Line = .answer(
                    Answer(
                        answerId: "a-\(ask.inputId)",
                        runId: "r-\(ask.inputId)",
                        inputIds: [ask.inputId],
                        modelId: ask.modelId,
                        blocks: [.text(TextBlock(id: "b-\(ask.inputId)", text: "收到：\(ask.text)"))],
                        phase: .done,
                        at: .now
                    )
                )
                lines[session, default: []].append(answerLine)
                push(session, answerLine)
            }
        }
        return Accepted(
            sessionId: session,
            branchId: ask.branchId,
            inputId: ask.inputId,
            phase: answersAtOnce ? .done : .running,
            deduplicated: known
        )
    }

    func stop(_ stop: Stop, session: String) async throws(ServerError) -> StopResult {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if revoked { throw .unpaired(Problem(.revoked)) }
        cancelled.insert(stop.target.id)
        return StopResult(
            requestId: stop.requestId,
            target: stop.target,
            stopApplied: true,
            outcome: .stopping
        )
    }

    func retry(_ body: Data, session: String) async throws(ServerError) -> Accepted {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if revoked { throw .unpaired(Problem(.revoked)) }
        bodies.append(body)
        guard let req = try? Wire.decode(Retry.self, from: body),
              let head = heads[session] else {
            throw .refused(status: 404, Problem(code: "unavailable", params: [:]))
        }
        guard head.activeBranchId == req.branchId else {
            throw .refused(status: 409, Problem(code: "branch_changed", params: [:]))
        }
        let runId = "r-retry-\(req.requestId)"
        return Accepted(
            sessionId: session,
            branchId: req.branchId,
            inputId: req.inputId,
            phase: .done,
            runId: runId,
            deduplicated: false
        )
    }

    func read(_ read: Read, session: String) async throws(ServerError) -> SessionSummary {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        if revoked { throw .unpaired(Problem(.revoked)) }
        guard var head = heads[session] else {
            throw .refused(status: 404, Problem(code: "unavailable", params: [:]))
        }
        readReceipts.append((session: session, seenThrough: read.seenThrough))
        if head.unread && read.seenThrough >= head.updatedAt {
            head.unread = false
            heads[session] = head
            pushIndex(.summary(head))
            pushSummaryToWatcher(session, head)
        }
        return head
    }

    private var files: [String: Data] = [:]
    func send(_ part: Data, of file: String, from: Int, size: Int) async throws(ServerError) -> UploadState {
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        var had = files[file] ?? Data()
        if from == had.count { had += part; files[file] = had }
        return UploadState(received: had.count, complete: had.count == size)
    }
    func fetch(_ file: String, to place: URL) async throws(ServerError) {
        guard let data = files[file] else { throw .refused(status: 404, Problem(code: "file_missing", params: [:])) }
        do { try data.write(to: place) } catch { throw .unreachable(Problem(.disk)) }
    }

    func connect() async throws(ServerError) -> any Connection {
        connects += 1
        if revoked { throw .unpaired(Problem(.revoked)) }
        guard up else { throw .unreachable(Problem(.serverNotFound)) }
        let connection = UITestFakeConnection(server: self)
        live = connection
        watchings = [:]
        index = nil
        return connection
    }

    func seed(
        _ session: String,
        turns: Int,
        title: String = "历史讨论",
        unread: Bool = false,
        longAnswers: Bool = false,
        updatedAt: Date = .now
    ) {
        heads[session] = SessionSummary(
            sessionId: session,
            title: title,
            activeBranchId: "b-\(session)",
            origin: .user,
            modelId: Self.defaultModelID,
            state: .idle,
            unread: unread,
            needsAction: false,
            updatedAt: updatedAt
        )
        let extraProse = longAnswers
            ? "\n\n" + Array(repeating: "这是一段用于验证长对话滚动视口与末尾可见性判定的扩展研究正文段落，确保内容总高度显著超过窗口可视区。", count: 5).joined(separator: "\n\n")
            : ""
        lines[session] = (0..<turns).flatMap { i -> [ShionProtocol.Line] in
            [
                .input(Input(inputId: "\(session)-q\(i)", text: "第\(i + 1)问", phase: .done, at: updatedAt)),
                .answer(
                    Answer(
                        answerId: "\(session)-a\(i)",
                        runId: "r-\(session)-\(i)",
                        inputIds: ["\(session)-q\(i)"],
                        modelId: Self.defaultModelID,
                        blocks: [.text(TextBlock(id: "b-\(i)", text: "第\(i + 1)答\(extraProse)"))],
                        phase: .done,
                        at: updatedAt
                    )
                )
            ]
        }
    }

    /// Starts or appends a streaming turn (`Q done` + `A running`, `summary.unread = false`) so `lines.count` is already final while running.
    func startStreamingTurn(
        session: String,
        inputId: String,
        questionText: String,
        answerId: String,
        runId: String,
        partialText: String,
        at timestamp: Date
    ) {
        let head = SessionSummary(
            sessionId: session,
            title: heads[session]?.title ?? String(questionText.prefix(24)),
            activeBranchId: heads[session]?.activeBranchId ?? "b-\(session)",
            origin: heads[session]?.origin ?? .user,
            modelId: Self.defaultModelID,
            state: .running,
            activeRunId: runId,
            unread: false,
            needsAction: false,
            updatedAt: timestamp
        )
        heads[session] = head
        let qLine: ShionProtocol.Line = .input(Input(inputId: inputId, text: questionText, phase: .done, at: timestamp))
        let aLine: ShionProtocol.Line = .answer(
            Answer(
                answerId: answerId,
                runId: runId,
                inputIds: [inputId],
                modelId: Self.defaultModelID,
                blocks: [.text(TextBlock(id: "blk-\(answerId)", text: partialText))],
                phase: .running,
                at: timestamp
            )
        )
        lines[session, default: []].append(qLine)
        lines[session, default: []].append(aLine)
        pushIndex(.summary(head))
        push(session, qLine)
        push(session, aLine)
        pushSummaryToWatcher(session, head)
    }

    /// Completes an in-progress streaming `Answer` row in place (`running -> done`, keeping `lines.count` unchanged)
    /// and sets `summary.unread = true` with `updatedAt = finishedAt`.
    func finishStreamingTurn(
        session: String,
        inputId: String,
        answerId: String,
        runId: String,
        finalText: String,
        finishedAt: Date
    ) {
        guard var sessionLines = lines[session], var head = heads[session] else { return }
        let completedAnswer = Answer(
            answerId: answerId,
            runId: runId,
            inputIds: [inputId],
            modelId: Self.defaultModelID,
            blocks: [.text(TextBlock(id: "blk-\(answerId)", text: finalText))],
            phase: .done,
            at: finishedAt
        )
        if let idx = sessionLines.firstIndex(where: {
            if case .answer(let existing) = $0 { return existing.answerId == answerId }
            return false
        }) {
            sessionLines[idx] = .answer(completedAnswer)
        } else {
            sessionLines.append(.answer(completedAnswer))
        }
        lines[session] = sessionLines

        head.state = .idle
        head.activeRunId = nil
        head.unread = true
        head.updatedAt = finishedAt
        heads[session] = head

        push(session, .answer(completedAnswer))
        pushIndex(.summary(head))
        pushSummaryToWatcher(session, head)
    }

    private func pushSummaryToWatcher(_ session: String, _ summary: SessionSummary) {
        for (sub, entry) in watchings where entry.session == session {
            let nextN = entry.n + 1
            watchings[sub] = (session: session, n: nextN)
            send(.put(Put(sub: sub, n: nextN, item: .summary(summary))))
        }
    }

    func drop() {
        live?.close()
        live = nil
        watchings = [:]
        index = nil
    }

    func revoke() {
        revoked = true
        if var currentIndex = index {
            currentIndex.n += 1
            index = currentIndex
            send(.gone(Gone(sub: currentIndex.sub, n: currentIndex.n, reason: .revoked)))
        } else {
            live?.close()
            live = nil
        }
    }

    fileprivate func heard(_ data: Data) {
        guard let frame = try? Wire.decode(ClientFrame.self, from: data) else { return }
        switch frame {
        case .subscribeIndex(let ask):
            index = (ask.sub, 0)
            let models: [Model] = customModels ?? [
                Model(
                    id: Self.defaultModelID,
                    name: "Claude Sonnet 4.6",
                    provider: "Anthropic",
                    account: "研究组",
                    billing: "subscription",
                    supportsImages: true,
                    efforts: ["low", "medium", "high"],
                    available: true
                ),
                Model(
                    id: "openai/gpt-5-4",
                    name: "GPT-5.4",
                    provider: "OpenAI",
                    account: "API",
                    billing: "api",
                    supportsImages: true,
                    efforts: ["low", "medium", "high"],
                    available: true
                )
            ]
            let bootstrap = Bootstrap(
                serverVersion: "0.2.0",
                models: models,
                sessions: Array(heads.values),
                pendingActionCount: 0
            )
            send(.snapshot(Snapshot(sub: ask.sub, n: 0, value: .index(bootstrap))))

        case .subscribeSession(let ask):
            guard let all = lines[ask.sessionId], let head = heads[ask.sessionId] else {
                send(.gone(Gone(sub: ask.sub, n: 0, reason: .unavailable)))
                return
            }
            let pageLimit = 50
            var from = max(0, all.count - pageLimit)
            if let id = ask.from, let idx = all.firstIndex(where: { line in
                switch line {
                case .input(let input): input.inputId == id
                case .answer(let answer): answer.answerId == id
                case .unknown: false
                }
            }) {
                from = min(from, max(0, idx - (ask.older ?? 0)))
            }
            watchings[ask.sub] = (session: ask.sessionId, n: 0)
            send(
                .snapshot(
                    Snapshot(
                        sub: ask.sub,
                        n: 0,
                        value: .session(SessionView(summary: head, lines: Array(all[from...]), hasOlder: from > 0))
                    )
                )
            )

        case .unsubscribe(let ask):
            watchings.removeValue(forKey: ask.sub)

        case .unknown:
            break
        }
    }

    private func push(_ session: String, _ line: ShionProtocol.Line) {
        let item: PutItem = switch line {
        case .input(let input): .input(input)
        case .answer(let answer): .answer(answer)
        case .unknown(let unknown): .unknown(unknown)
        }
        for (sub, entry) in watchings where entry.session == session {
            let nextN = entry.n + 1
            watchings[sub] = (session: session, n: nextN)
            send(.put(Put(sub: sub, n: nextN, item: item)))
        }
    }

    private func pushIndex(_ item: PutItem) {
        guard var now = index else { return }
        now.n += 1
        index = now
        send(.put(Put(sub: now.sub, n: now.n, item: item)))
    }

    private func send(_ frame: ServerFrame) {
        if let data = try? Wire.encode(frame) {
            live?.deliver(data)
        }
    }
}

final class UITestFakeConnection: Connection {
    private let server: UITestFakeServer
    private let stream: AsyncStream<Data>
    private let input: AsyncStream<Data>.Continuation
    private let reader: Reader

    actor Reader {
        var next: AsyncStream<Data>.Iterator
        init(_ s: AsyncStream<Data>) { next = s.makeAsyncIterator() }
        func read() async -> Data? {
            var i = next
            let d = await i.next(isolation: self)
            next = i
            return d
        }
    }

    init(server: UITestFakeServer) {
        self.server = server
        (stream, input) = AsyncStream.makeStream()
        reader = Reader(stream)
    }

    func deliver(_ data: Data) { input.yield(data) }
    func send(_ message: Data) async throws(ServerError) { await server.heard(message) }
    func receive() async throws(ServerError) -> Data {
        guard let data = await reader.read() else {
            throw .unreachable(Problem(.connectionLost))
        }
        return data
    }
    func ping() async throws(ServerError) {}
    func close() { input.finish() }
}

final class UITestMemoryKeys: Keys, @unchecked Sendable {
    private let lock = NSLock()
    private var access: Access?

    init(_ access: Access? = nil) {
        self.access = access
    }

    func load() throws -> Access? {
        lock.withLock { access }
    }

    func save(_ access: Access?) throws {
        lock.withLock { self.access = access }
    }
}
