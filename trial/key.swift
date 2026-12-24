// 往钥匙串里写一条、读一条，写法和 App 的 LoginKeychain 一样。用法：key add|open|read|delete|modern
//   open 写成“任何程序都能读”的一条；modern 试数据保护钥匙串
import Foundation
import Security

let mark = "__MARK__"                                     // 几份各不一样，指纹就不一样，好比几次构建
let verb = CommandLine.arguments.last!
if verb == "mark" { print(mark) }
func item(_ more: [CFString: Any] = [:], modern: Bool = false) -> CFDictionary {
    let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "org.example.keytry", kSecAttrAccount: "trial", kSecUseDataProtectionKeychain: modern]
    return base.merging(more) { $1 } as CFDictionary
}
/// 谁来读都不查名单。
func anyone() -> SecAccess? {
    var access: SecAccess?
    guard SecAccessCreate("KeyTry" as CFString, nil, &access) == errSecSuccess, let access else { return nil }
    for acl in (SecAccessCopyMatchingACLList(access, kSecACLAuthorizationDecrypt) as? [SecACL]) ?? [] {
        var apps: CFArray?, about: CFString?, ask = SecKeychainPromptSelector()
        SecACLCopyContents(acl, &apps, &about, &ask)
        print("改成谁都能读：\(SecACLSetContents(acl, nil, about ?? "KeyTry" as CFString, []))")
    }
    return access
}
let value = Data("山田".utf8)
var found: CFTypeRef?
let status = switch verb {
case "add": SecItemAdd(item([kSecValueData: value]), nil)
case "open": SecItemAdd(item([kSecValueData: value, kSecAttrAccess: anyone() as Any]), nil)
case "modern": SecItemAdd(item([kSecValueData: value], modern: true), nil)
case "delete": SecItemDelete(item())
default: SecItemCopyMatching(item([kSecReturnData: true]), &found)
}
print("\(verb)：\(status == errSecSuccess ? "成" : "\(status) \(SecCopyErrorMessageString(status, nil) as String? ?? "")")")
