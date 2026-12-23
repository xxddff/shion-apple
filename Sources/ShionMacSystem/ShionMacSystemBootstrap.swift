#if os(macOS)
import AppKit
import Foundation
import ShionProtocol
import ShionKit

/// Headless macOS system integration boundary (`ShionMacSystem`), isolated from both `Core` and `ShionUI`.
/// Houses native NSTextView editing primitives, Keychain credentials, audio capture, screenshots, and notifications.
public enum ShionMacSystemInfo {
    public static let subsystem = "org.shion.mac.system"
}
#endif
