"""只在试的分支里改：配对从 defaults 里读，不碰钥匙串。脚本放进钥匙串的东西，系统不让 App 直接读，会弹框等密码。"""
from pathlib import Path
p = Path("Sources/ShionMacSystem/LoginKeychain.swift"); s = p.read_text()
def sub(old, new):
    global s
    assert s.count(old) == 1, old
    s = s.replace(old, new)
sub("    public func load() throws -> Access? {\n", """    public func load() throws -> Access? {
        if let raw = UserDefaults.standard.string(forKey: "try-pairing") { return raw.isEmpty ? nil : try JSONDecoder().decode(Access.self, from: Data(raw.utf8)) }
""")
sub("    public func save(_ access: Access?) throws {\n", """    public func save(_ access: Access?) throws {
        if UserDefaults.standard.object(forKey: "try-pairing") != nil { return }
""")
p.write_text(s)
