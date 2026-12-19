#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Foundation
import Observation

/// Exclusive Carbon global hotkey (`RegisterEventHotKey` with `UInt32(kEventHotKeyExclusive)`).
/// Works globally over Safari, Zotero, and PDFs without Accessibility TCC permissions and detects hotkey conflicts.
@MainActor
@Observable
public final class GlobalHotKeyController {
    private static let keyCodeKey = "org.shion.mac.hotkey.keyCode"
    private static let modifiersKey = "org.shion.mac.hotkey.modifiers"
    private static let disabledKey = "org.shion.mac.hotkey.disabled"

    public private(set) var carbonKeyCode: Int
    public private(set) var carbonModifiers: Int
    public private(set) var isEnabled: Bool
    public private(set) var isRegistered: Bool = false
    public private(set) var conflictMessage: String?

    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var handlerRef: EventHandlerRef?
    @ObservationIgnored public var onTrigger: (@MainActor () -> Void)?

    public init(onTrigger: (@MainActor () -> Void)? = nil) {
        self.onTrigger = onTrigger
        let d = UserDefaults.standard
        self.carbonKeyCode = d.object(forKey: Self.keyCodeKey) != nil ? d.integer(forKey: Self.keyCodeKey) : Int(kVK_Space)
        self.carbonModifiers = d.object(forKey: Self.keyCodeKey) != nil ? d.integer(forKey: Self.modifiersKey) : Int(optionKey)
        self.isEnabled = !d.bool(forKey: Self.disabledKey)
        installHandler()
        if isEnabled { registerHotKey() }
    }

    public func updateShortcut(carbonKeyCode: Int?, carbonModifiers: Int?) {
        let d = UserDefaults.standard
        unregisterHotKey()
        guard let kc = carbonKeyCode, let mods = carbonModifiers else {
            isEnabled = false; conflictMessage = nil; d.set(true, forKey: Self.disabledKey); return
        }
        self.carbonKeyCode = kc; self.carbonModifiers = mods; self.isEnabled = true
        d.set(false, forKey: Self.disabledKey); d.set(kc, forKey: Self.keyCodeKey); d.set(mods, forKey: Self.modifiersKey)
        registerHotKey()
    }

    public func unregisterHotKey() {
        if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
        isRegistered = false
    }

    private func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let ctrl = Unmanaged<GlobalHotKeyController>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in ctrl.onTrigger?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
    }

    private func registerHotKey() {
        unregisterHotKey()
        let hkID = EventHotKeyID(signature: OSType(0x5348_4E4B), id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(carbonKeyCode), UInt32(carbonModifiers), hkID, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        if status == noErr, let ref {
            hotKeyRef = ref; isRegistered = true; conflictMessage = nil
        } else {
            hotKeyRef = nil; isRegistered = false
            conflictMessage = status == OSStatus(eventHotKeyExistsErr) ? "Already claimed (OSStatus \(status))" : "OSStatus \(status)"
        }
    }
}
#endif
