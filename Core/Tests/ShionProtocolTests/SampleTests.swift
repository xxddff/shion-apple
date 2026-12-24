import Foundation
import Testing
@testable import ShionProtocol

/// 两端共用的样例。这里只管解得开、编得回，状态对不对在 ShionKitTests 里。
@Suite struct SampleTests {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../protocol/fixtures").standardizedFileURL
    static let files = try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "jsonl" }.map(\.lastPathComponent).sorted()

    /// 解出来再编回去，除了时间补上毫秒，应当和原文是同一份 JSON。
    func same<Value: Codable>(_ type: Value.Type, _ raw: JSONValue, _ place: String) throws {
        let value = try Wire.decode(type, from: Wire.encode(raw))
        let back = try Wire.decode(JSONValue.self, from: Wire.encode(value))
        #expect(settled(back) == settled(raw), "\(place) 编回去不一样")
    }
    func settled(_ value: JSONValue) -> JSONValue {
        switch value {
        case .string(let text): .string(text.replacing(/^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)\.000Z$/) { "\($0.1)Z" })
        case .array(let list): .array(list.map(settled))
        case .object(let fields): .object(fields.mapValues(settled))
        default: value
        }
    }

    @Test(arguments: files) func everyLine(_ file: String) throws {
        var operation: [String: String] = [:], count = 0
        for (row, line) in try String(contentsOf: Self.folder.appending(path: file), encoding: .utf8).split(separator: "\n").enumerated() {
            guard case .object(let step) = try Wire.decode(JSONValue.self, from: Data(line.utf8)), case .string(let kind)? = step["step"] else { Issue.record("第 \(row + 1) 行不是一步"); continue }
            let place = "\(file):\(row + 1)"; count += 1
            func text(_ key: String) -> String { if case .string(let value)? = step[key] { value } else { "" } }
            switch kind {
            case "send":
                try same(ClientFrame.self, step["frame"]!, place)
                if case .unknown = try Wire.decode(ClientFrame.self, from: Wire.encode(step["frame"]!)) { Issue.record("\(place) 没认出来") }
            case "receive":
                try same(ServerFrame.self, step["frame"]!, place)
                if case .unknown = try Wire.decode(ServerFrame.self, from: Wire.encode(step["frame"]!)) { Issue.record("\(place) 没认出来") }
            case "request":
                operation[text("key")] = text("op")
                switch text("op") {
                case "pair": try same(PairRequest.self, step["body"]!, place)
                case "ask": try same(Ask.self, step["body"]!, place)
                case "stop": try same(Stop.self, step["body"]!, place)
                case "retry": try same(Retry.self, step["body"]!, place)
                case "read": try same(Read.self, step["body"]!, place)
                default: Issue.record("\(place) 没见过的请求")
                }
            case "reply":
                guard case .number(let status)? = step["status"], status < 400 else { try same(Problem.self, step["body"]!, place); continue }
                switch operation[text("key")] {
                case "pair": try same(PairResponse.self, step["body"]!, place)
                case "bootstrap": try same(Bootstrap.self, step["body"]!, place)
                case "ask", "retry": try same(Accepted.self, step["body"]!, place)
                case "read": try same(SessionSummary.self, step["body"]!, place)
                case "stop": try same(StopResult.self, step["body"]!, place)
                default: Issue.record("\(place) 对不上请求")
                }
            default: break
            }
        }
        #expect(count > 0)
    }

    /// 取转写的回应，和录音那两份回放配着的。
    @Test(arguments: ["12-recording", "13-audio"]) func transcripts(_ name: String) throws {
        let raw = try Wire.decode(JSONValue.self, from: Data(contentsOf: Self.folder.appending(path: name + ".transcript.json")))
        try same(Transcript.self, raw, name)
        #expect(try Wire.decode(Transcript.self, from: Wire.encode(raw)).segments.allSatisfy { ($0.side == nil) == (name == "13-audio") })
    }

    @Test func newThingsFromANewerServerStillDecode() throws {
        let line = #"{"type":"answer","answerId":"A1","runId":"R1","inputIds":[],"modelId":"m","phase":"paused","at":"2026-12-24T08:30:00.250Z","mood":"新字段","blocks":[{"type":"card.v9","id":"c1","fallbackText":"要新版才能处理","data":{"n":[1,true,null]}}]}"#
        let answer = try Wire.decode(Answer.self, from: Data(line.utf8))
        #expect(answer.phase == .unknown("paused"))
        guard case .unknown(let block)? = answer.blocks.first else { Issue.record("没当成不认识的块"); return }
        #expect(block.fallbackText == "要新版才能处理")
        #expect(abs(answer.at.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) - 0.25) < 0.001)
        #expect(try Wire.decode(Line.self, from: Data(#"{"type":"divider"}"#.utf8)) == .unknown("divider"))
        #expect(try Wire.decode(ServerFrame.self, from: Data(#"{"type":"patch","sub":"a","n":3}"#.utf8)) == .unknown("patch"))
    }

    @Test func theSameRequestAlwaysEncodesTheSame() throws {
        let ask = Ask(branchId: "B1", inputId: "Q7", text: "报名表📝 a/b", modelId: "m", effort: "low")
        #expect(String(decoding: try Wire.encode(ask), as: UTF8.self) == #"{"branchId":"B1","effort":"low","inputId":"Q7","modelId":"m","text":"报名表📝 a/b"}"#)
    }
}
