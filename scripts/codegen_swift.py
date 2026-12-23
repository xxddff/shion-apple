#!/usr/bin/env python3
"""Generate Swift 6 Codable & Sendable models from protocol/shion-protocol.schema.json."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCHEMA_PATH = ROOT / "protocol" / "shion-protocol.schema.json"
OUT_PATH = ROOT / "Core" / "Sources" / "ShionProtocol" / "GeneratedProtocol.swift"

SWIFT_KEYWORDS = {
    "associatedtype", "class", "deinit", "enum", "extension", "fileprivate",
    "func", "import", "init", "inout", "internal", "let", "open", "operator",
    "private", "precedencegroup", "protocol", "public", "rethrows", "static",
    "struct", "subscript", "typealias", "var", "break", "case", "catch",
    "continue", "default", "defer", "do", "else", "fallthrough", "for",
    "guard", "if", "in", "repeat", "return", "throw", "switch", "where",
    "while", "as", "false", "is", "nil", "self", "Self", "super", "throws",
    "true", "try",
}


def _norm_token(p: str) -> str:
    return p.lower() if p.isupper() else p


def to_pascal(s: str) -> str:
    parts = [_norm_token(p) for p in re.split(r"[^a-zA-Z0-9]+", s) if p]
    out = "".join(p[:1].upper() + p[1:] for p in parts)
    if out and out[0].isdigit():
        out = "V" + out
    return out


def to_camel(s: str) -> str:
    parts = [_norm_token(p) for p in re.split(r"[^a-zA-Z0-9]+", s) if p]
    if not parts:
        return "value"
    first = parts[0][:1].lower() + parts[0][1:]
    rest = "".join(p[:1].upper() + p[1:] for p in parts[1:])
    ident = first + rest
    if ident[0].isdigit():
        ident = "v" + ident
    return ident


def escape_ident(ident: str) -> str:
    return f"`{ident}`" if ident in SWIFT_KEYWORDS else ident


class SwiftCodegen:
    def __init__(self, defs: dict[str, dict]) -> None:
        self.defs = defs
        self.emitted_blocks: list[str] = []
        self.emitted_names: set[str] = set()

    def resolve_type(self, prop: dict, context_name: str) -> str:
        if "$ref" in prop:
            target = prop["$ref"].split("#/$defs/")[1]
            target_def = self.defs.get(target, {})
            if "const" in target_def:
                if target_def.get("type") == "integer":
                    return "Int"
                return "String"
            return target

        if "oneOf" in prop:
            return "ShionJSONValue"

        if "const" in prop:
            if prop.get("type") == "integer":
                return "Int"
            return "String"

        if "enum" in prop and prop.get("type") == "string":
            self.emit_string_enum(context_name, prop["enum"], prop.get("description"))
            return context_name

        ptype = prop.get("type")
        if ptype == "string":
            return "String"
        if ptype == "integer":
            return "Int"
        if ptype == "number":
            return "Double"
        if ptype == "boolean":
            return "Bool"
        if ptype == "array":
            item_type = self.resolve_type(prop.get("items", {}), context_name + "Item")
            return f"[{item_type}]"
        if ptype == "object":
            if "properties" in prop:
                self.emit_struct(context_name, prop)
                return context_name
            return "[String: ShionJSONValue]"
        return "ShionJSONValue"

    def emit_string_enum(self, name: str, values: list[str], desc: str | None = None) -> None:
        if name in self.emitted_names:
            return
        self.emitted_names.add(name)
        lines: list[str] = []
        if desc:
            lines.append(f"/// {desc}")
        lines.append(f"public enum {name}: String, Codable, Sendable, Equatable, CaseIterable {{")
        used_cases: set[str] = set()
        for val in values:
            case_name = to_camel(val)
            if case_name in used_cases:
                case_name = f"{case_name}Value"
            used_cases.add(case_name)
            lines.append(f'    case {escape_ident(case_name)} = {json.dumps(val)}')
        lines.append("}")
        self.emitted_blocks.append("\n".join(lines))

    def emit_struct(self, name: str, node: dict) -> None:
        if name in self.emitted_names:
            return
        self.emitted_names.add(name)

        props: dict[str, dict] = node.get("properties", {})
        required = set(node.get("required", []))
        desc = node.get("description")

        fields: list[tuple[str, str, str, bool]] = []
        for raw_key, sub in props.items():
            swift_prop = to_camel(raw_key)
            field_type = self.resolve_type(sub, name + to_pascal(raw_key))
            is_req = raw_key in required
            fields.append((raw_key, swift_prop, field_type, is_req))

        lines: list[str] = []
        if desc:
            lines.append(f"/// {desc}")
        lines.append(f"public struct {name}: Codable, Sendable, Equatable {{")
        for raw_key, swift_prop, field_type, is_req in fields:
            fdesc = props[raw_key].get("description")
            if fdesc:
                lines.append(f"    /// {fdesc}")
            opt = "" if is_req else "?"
            lines.append(f"    public let {escape_ident(swift_prop)}: {field_type}{opt}")

        lines.append("")
        init_params: list[str] = []
        for _, swift_prop, field_type, is_req in fields:
            if is_req:
                init_params.append(f"{escape_ident(swift_prop)}: {field_type}")
            else:
                init_params.append(f"{escape_ident(swift_prop)}: {field_type}? = nil")
        lines.append(f"    public init({', '.join(init_params)}) {{")
        for _, swift_prop, _, _ in fields:
            lines.append(f"        self.{escape_ident(swift_prop)} = {escape_ident(swift_prop)}")
        lines.append("    }")

        if fields:
            lines.append("")
            lines.append("    public enum CodingKeys: String, CodingKey {")
            for raw_key, swift_prop, _, _ in fields:
                lines.append(f"        case {escape_ident(swift_prop)} = {json.dumps(raw_key)}")
            lines.append("    }")

        lines.append("}")
        self.emitted_blocks.append("\n".join(lines))

    def emit_tagged_enum(self, name: str, node: dict) -> None:
        """One required payload per tag, plus optional presentation metadata."""
        key = node["x-discriminator"]
        variants = []
        optional_keys = []
        for option in node["oneOf"]:
            props = option["properties"]
            tag = props[key]["const"]
            if tag not in props or set(option["required"]) != {key, tag}:
                raise ValueError(f"{name} must have exactly one payload per case")
            extras = [(k, self.resolve_type(prop, name + to_pascal(k))) for k, prop in props.items()
                      if k not in (key, tag)]
            optional_keys.extend(k for k, _ in extras if k not in optional_keys)
            variants.append((tag, self.resolve_type(props[tag], name + to_pascal(tag)), extras))
        self.emitted_names.add(name)
        lines = [f"/// {node['description']}", f"public enum {name}: Codable, Sendable, Equatable {{"]
        for tag, typ, extras in variants:
            args = "".join(f", {k}: {t}? = nil" for k, t in extras)
            lines.append(f"    case {tag}({typ}{args})")
        names = ", ".join(tag for tag, _, _ in variants)
        keys = ", ".join([key, names, *optional_keys])
        lines.extend([
            f"    private enum Keys: String, CodingKey {{ case {keys} }}",
            f"    private enum Tag: String, Codable {{ case {names} }}",
            "",
            "    public init(from decoder: Decoder) throws {",
            "        let c = try decoder.container(keyedBy: Keys.self)",
            f"        switch try c.decode(Tag.self, forKey: .{key}) {{",
        ])
        for tag, typ, extras in variants:
            allowed = ", ".join("." + k for k in [key, tag, *(k for k, _ in extras)])
            lines.extend([f"        case .{tag}:",
                          f"            guard c.allKeys.allSatisfy({{ [{allowed}].contains($0) }}) else {{",
                          '                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unexpected payload for tag"))',
                          "            }"])
            # A malformed optional rendering hint must not hide the required payload.
            args = "".join(f", {k}: try? c.decode({t}.self, forKey: .{k})" for k, t in extras)
            lines.append(f"            self = .{tag}(try c.decode({typ}.self, forKey: .{tag}){args})")
        lines.extend(["        }", "    }", "", "    public func encode(to encoder: Encoder) throws {",
                      "        var c = encoder.container(keyedBy: Keys.self)", "        switch self {"])
        for tag, _, extras in variants:
            bindings = "".join(f", let {k}" for k, _ in extras)
            lines.extend([f"        case .{tag}(let value{bindings}):",
                          f"            try c.encode(Tag.{tag}, forKey: .{key})",
                          f"            try c.encode(value, forKey: .{tag})"])
            lines.extend(f"            try c.encodeIfPresent({k}, forKey: .{k})" for k, _ in extras)
        lines.extend(["        }", "    }", "}"])
        self.emitted_blocks.append("\n".join(lines))

    def generate(self) -> str:
        for name, node in self.defs.items():
            if "const" in node:
                self.emitted_blocks.append(f"public let shion{name} = {json.dumps(node['const'])}")
            elif "x-discriminator" in node:
                self.emit_tagged_enum(name, node)
            elif "x-known-values" in node and node.get("type") == "string":
                constants = [(escape_ident(to_camel(v)), json.dumps(v)) for v in node["x-known-values"]]
                self.emitted_names.add(name)
                self.emitted_blocks.append("\n".join([
                    "/// " + node.get("description", ""),
                    f"public struct {name}: RawRepresentable, Codable, Hashable, Sendable {{",
                    "    public let rawValue: String",
                    "    public init(rawValue: String) { self.rawValue = rawValue }",
                    "    public init(from decoder: Decoder) throws {",
                    "        let value = try decoder.singleValueContainer().decode(String.self)",
                    f'        guard value.utf8.count <= {node["maxLength"]}, value.range(of: {json.dumps(node["pattern"])}, options: .regularExpression) == value.startIndex..<value.endIndex else {{',
                    '            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid model ID"))',
                    "        }",
                    "        rawValue = value",
                    "    }",
                    "    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }",
                    *[f"    public static let {key} = Self(rawValue: {raw})" for key, raw in constants],
                    "}"
                ]))
            elif "enum" in node and node.get("type") == "string":
                self.emit_string_enum(name, node["enum"], node.get("description"))
            elif node.get("type") == "object" and "properties" in node:
                self.emit_struct(name, node)

        header = '''// AUTO-GENERATED FROM protocol/shion-protocol.schema.json — DO NOT EDIT MANUALLY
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
'''
        return header + "\n" + "\n\n".join(self.emitted_blocks) + "\n"


def main() -> None:
    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    gen = SwiftCodegen(schema.get("$defs", {}))
    rendered = gen.generate()

    if "--check" in sys.argv:
        if not OUT_PATH.exists() or OUT_PATH.read_text(encoding="utf-8") != rendered:
            print("ERROR: GeneratedProtocol.swift is out of sync with shion-protocol.schema.json.", file=sys.stderr)
            sys.exit(1)
        print("OK: GeneratedProtocol.swift matches shion-protocol.schema.json.")
        return

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(rendered, encoding="utf-8")
    print(f"Generated {OUT_PATH.relative_to(ROOT)} ({len(gen.emitted_blocks)} Swift types).")


if __name__ == "__main__":
    main()
