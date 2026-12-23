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

public let shionProtocolVersion = "3.0"

/// Four canonical stream synchronization actions.
public enum SyncOp: String, Codable, Sendable, Equatable, CaseIterable {
    case snapshot = "snapshot"
    case put = "put"
    case append = "append"
    case gone = "gone"
}

/// Structured localization-ready error payload.
public struct ProblemPayload: Codable, Sendable, Equatable {
    public let code: String
    public let params: [String: ShionJSONValue]?

    public init(code: String, params: [String: ShionJSONValue]? = nil) {
        self.code = code
        self.params = params
    }

    public enum CodingKeys: String, CodingKey {
        case code = "code"
        case params = "params"
    }
}
