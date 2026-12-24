#!/usr/bin/env python3
"""从 protocol/ 里的 JSON Schema 生成 Swift 类型。

  python3 scripts/codegen_swift.py           重新生成
  python3 scripts/codegen_swift.py --check   只核对生成的文件有没有过期（CI 用）

服务端会比 Mac 先更新，所以不认识的东西不能让整条消息解不开：
枚举多出来的值进 unknown，带 type 的几选一里多出来的种类也进 unknown。
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "protocol/shion-protocol.schema.json"
OUTPUT = ROOT / "Core/Sources/ShionProtocol/Generated.swift"
KEYWORDS = {"default", "in", "is", "as", "case", "class", "for", "if", "let", "var", "self", "switch", "where", "while", "func", "enum", "struct", "return", "import", "init"}

defs = json.loads(SCHEMA.read_text(encoding="utf-8"))["$defs"]
out: list[str] = []


def name(ref: str) -> str:
    target = ref.removeprefix("#/$defs/")
    if target not in defs:
        raise ValueError(f"找不到 {ref}")
    return target


def word(text: str) -> str:
    text = re.sub(r"[^A-Za-z0-9]+(.)?", lambda m: (m[1] or "").upper(), text)
    return f"`{text}`" if text in KEYWORDS else text


def upper(text: str) -> str:
    return text[:1].upper() + text[1:]


def note(node: dict, indent: str = "") -> None:
    if "description" in node:
        out.append(f"{indent}/// {node['description']}")


def scalar(node: dict) -> str | None:
    """不值得单独成一个类型的，直接用 Swift 自带的。"""
    kind = node.get("type")
    if kind == "string" and "enum" not in node:
        return "Date" if node.get("format") == "date-time" else "String"
    if kind == "integer":
        return "Int"
    if kind == "boolean":
        return "Bool"
    return None


def swift(node: dict, hint: str) -> str:
    """这个节点在 Swift 里叫什么；要新类型的，顺手生成。"""
    if "$ref" in node:
        target = name(node["$ref"])
        return scalar(defs[target]) or target
    if "const" in node:
        return "Int" if isinstance(node["const"], int) else "String"
    if "enum" in node:
        choices(hint, node)
        return hint
    if "oneOf" in node:
        union(hint, node)
        return hint
    if simple := scalar(node):
        return simple
    if node.get("type") == "array":
        return f"[{swift(node['items'], hint + 'Item')}]"
    if node.get("type") == "object" and "properties" not in node:
        extra = node.get("additionalProperties")
        return "[String: JSONValue]" if extra is True else f"[String: {swift(extra, hint + 'Value')}]"
    raise ValueError(f"还不会生成：{hint} {node}")


def choices(title: str, node: dict) -> None:
    cases = [(word(value), value) for value in node["enum"]]
    note(node)
    out.append(f"public enum {title}: Codable, Hashable, Sendable {{")
    out.append(f"    case {', '.join(case for case, _ in cases)}, unknown(String)\n")
    out.append("    public init(from decoder: any Decoder) throws {")
    out.append("        let raw = try decoder.singleValueContainer().decode(String.self)")
    out.append("        self = switch raw {")
    out.extend([f"        case {json.dumps(value)}: .{case.strip('`')}" for case, value in cases])
    out.append("        default: .unknown(raw)\n        }\n    }\n")
    out.append("    public var raw: String {\n        switch self {")
    out.extend([f"        case .{case.strip('`')}: {json.dumps(value)}" for case, value in cases])
    out.append("        case .unknown(let raw): raw\n        }\n    }\n")
    out.append("    public func encode(to encoder: any Encoder) throws {")
    out.append("        var container = encoder.singleValueContainer()\n        try container.encode(raw)\n    }\n}\n")


def fixed(node: dict) -> str | None:
    """这个对象的 type 固定是哪个词；没有固定的（留给以后的新种类）返回 None。"""
    return node["properties"]["type"].get("const")


def tag(node: dict) -> str:
    """同一个 type 下还有几种时，再看 scope。"""
    scope = node["properties"].get("scope", {}).get("const")
    return fixed(node) + (upper(scope) if scope else "")


def union(title: str, node: dict) -> None:
    options = [name(option["$ref"]) for option in node["oneOf"]]
    known = [option for option in options if fixed(defs[option])]
    rest = [option for option in options if not fixed(defs[option])]
    if len(rest) > 1:
        raise ValueError(f"{title} 只能有一种留给以后的")
    scoped = any("scope" in defs[option]["properties"] for option in known)
    note(node)
    out.append(f"public enum {title}: Codable, Equatable, Sendable {{")
    out.extend([f"    case {word(tag(defs[option]))}({option})" for option in known])
    out.append(f"    case unknown({rest[0] if rest else 'String'})\n")
    out.append("    private enum Key: String, CodingKey { case type" + (", scope" if scoped else "") + " }\n")
    out.append("    public init(from decoder: any Decoder) throws {")
    out.append("        let container = try decoder.container(keyedBy: Key.self)")
    if scoped:
        out.append("        let type = try container.decode(String.self, forKey: .type)")
        out.append("        switch (type, try container.decodeIfPresent(String.self, forKey: .scope)) {")
    else:
        out.append("        let type = try container.decode(String.self, forKey: .type)\n        switch type {")
    for option in known:
        scope = defs[option]["properties"].get("scope", {}).get("const")
        match = json.dumps(fixed(defs[option]))
        if scoped:
            match = f"({match}, {json.dumps(scope) if scope else '_'})"
        out.append(f"        case {match}: self = .{word(tag(defs[option])).strip('`')}(try {option}(from: decoder))")
    out.append(f"        default: self = .unknown({f'try {rest[0]}(from: decoder)' if rest else 'type'})\n        }}\n    }}\n")
    out.append("    public func encode(to encoder: any Encoder) throws {\n        switch self {")
    out.extend([f"        case .{word(tag(defs[option])).strip('`')}(let value): try value.encode(to: encoder)" for option in known])
    if rest:
        out.append("        case .unknown(let value): try value.encode(to: encoder)")
    else:
        out.append("        case .unknown(let type):\n            var container = encoder.container(keyedBy: Key.self)\n            try container.encode(type, forKey: .type)")
    out.append("        }\n    }\n}\n")


def record(title: str, node: dict) -> None:
    required, fields, constants = set(node.get("required", [])), [], []
    for key, value in node["properties"].items():
        if "const" in value and key in required:
            constants.append((key, value["const"]))
        kind = swift(value, title + upper(key))
        fields.append((key, word(key), kind, key in required, value))
    note(node)
    out.append(f"public struct {title}: Codable, Equatable, Sendable {{")
    for key, prop, kind, needed, value in fields:
        if "const" in value and needed:
            out.append(f"    public private(set) var {prop} = {json.dumps(value['const'])}")
        else:
            out.append(f"    public var {prop}: {kind}{'' if needed else '?'}")
    arguments = [f"{prop}: {kind}{'' if needed else '? = nil'}" for _, prop, kind, needed, value in fields if not ("const" in value and needed)]
    out.append(f"\n    public init({', '.join(arguments)}) {{")
    out.extend([f"        self.{prop} = {prop}" for _, prop, _, needed, value in fields if not ("const" in value and needed)])
    out.append("    }\n}\n")


for title, node in defs.items():
    if "enum" in node:
        choices(title, node)
    elif "oneOf" in node:
        union(title, node)
    elif node.get("type") == "object":
        record(title, node)

text = "// 由 scripts/codegen_swift.py 从 protocol/shion-protocol.schema.json 生成，别手改。\nimport Foundation\n\n" + "\n".join(out).rstrip() + "\n"
if "--check" in sys.argv:
    if not OUTPUT.exists() or OUTPUT.read_text(encoding="utf-8") != text:
        sys.exit("生成的 Swift 类型过期了，跑一遍 python3 scripts/codegen_swift.py")
else:
    OUTPUT.write_text(text, encoding="utf-8")
    print(f"{OUTPUT.relative_to(ROOT)}：{text.count(chr(10))} 行")
