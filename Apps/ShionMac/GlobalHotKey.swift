#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Foundation
import Observation

private final class CarbonHotKeyHandles: @unchecked Sendable {
    private let lock = NSLock()
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    var hasHandler: Bool {
        lock.withLock { handlerRef != nil }
    }

    func replaceHotKey(_ newRef: EventHotKeyRef?) {
        let old = lock.withLock { () -> EventHotKeyRef? in
            let prev = hotKeyRef
            hotKeyRef = newRef
            return prev
        }
        if let old {
            UnregisterEventHotKey(old)
        }
    }

    func replaceHandler(_ newRef: EventHandlerRef?) {
        let old = lock.withLock { () -> EventHandlerRef? in
            let prev = handlerRef
            handlerRef = newRef
            return prev
        }
        if let old {
            RemoveEventHandler(old)
        }
    }

    func tearDownAll() {
        let (hk, eh) = lock.withLock { () -> (EventHotKeyRef?, EventHandlerRef?) in
            let prevHK = hotKeyRef
            let prevEH = handlerRef
            hotKeyRef = nil
            handlerRef = nil
            return (prevHK, prevEH)
        }
        if let hk {
            UnregisterEventHotKey(hk)
        }
        if let eh {
            RemoveEventHandler(eh)
        }
    }
}

/// Exclusive Carbon global hotkey (`RegisterEventHotKey` with `UInt32(kEventHotKeyExclusive)`).
/// Works globally over Safari, Zotero, and PDFs without Accessibility TCC permissions and detects hotkey conflicts.
@MainActor
@Observable
public final class GlobalHotKeyController {
    public enum ConflictReason: Equatable, Sendable {
        case alreadyClaimed
        case osStatus(Int32)
    }

    public nonisolated static let hotKeySignature: OSType = 0x5352_424E // "SRBN"
    public nonisolated static let hotKeyIdentifier: UInt32 = 1

    private static let keyCodeKey = "org.shion.reborn.mac.hotkey.keyCode"
    private static let modifiersKey = "org.shion.reborn.mac.hotkey.modifiers"
    private static let disabledKey = "org.shion.reborn.mac.hotkey.disabled"

    public private(set) var carbonKeyCode: Int
    public private(set) var carbonModifiers: Int
    public private(set) var isEnabled: Bool
    public private(set) var isRegistered: Bool = false
    public private(set) var conflict: ConflictReason?

    @ObservationIgnored private let handles = CarbonHotKeyHandles()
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

    deinit {
        handles.tearDownAll()
    }

    public func updateShortcut(carbonKeyCode: Int?, carbonModifiers: Int?) {
        let d = UserDefaults.standard
        unregisterHotKey()
        guard let kc = carbonKeyCode, let mods = carbonModifiers else {
            isEnabled = false; conflict = nil; d.set(true, forKey: Self.disabledKey); return
        }
        self.carbonKeyCode = kc; self.carbonModifiers = mods; self.isEnabled = true
        d.set(false, forKey: Self.disabledKey); d.set(kc, forKey: Self.keyCodeKey); d.set(mods, forKey: Self.modifiersKey)
        registerHotKey()
    }

    public func unregister() {
        unregisterHotKey()
    }

    public func unregisterHotKey() {
        handles.replaceHotKey(nil)
        isRegistered = false
    }

    public func tearDown() {
        handles.tearDownAll()
        isRegistered = false
    }

    private func installHandler() {
        guard !handles.hasHandler else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var installedRef: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let paramStatus = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard paramStatus == noErr,
                  hotKeyID.signature == GlobalHotKeyController.hotKeySignature,
                  hotKeyID.id == GlobalHotKeyController.hotKeyIdentifier else {
                return OSStatus(eventNotHandledErr)
            }
            let ctrl = Unmanaged<GlobalHotKeyController>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in ctrl.onTrigger?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &installedRef)
        if status == noErr {
            handles.replaceHandler(installedRef)
        }
    }

    private func registerHotKey() {
        unregisterHotKey()
        installHandler()
        let hkID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyIdentifier)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(carbonKeyCode), UInt32(carbonModifiers), hkID, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        if status == noErr, let ref {
            handles.replaceHotKey(ref)
            isRegistered = true
            conflict = nil
        } else {
            handles.replaceHotKey(nil)
            isRegistered = false
            conflict = status == OSStatus(eventHotKeyExistsErr) ? .alreadyClaimed : .osStatus(Int32(status))
        }
    }
}
#endif
