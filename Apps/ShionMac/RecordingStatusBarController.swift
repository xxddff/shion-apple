#if os(macOS)
import AppKit
import Observation
import SwiftUI
import ShionKit
import ShionMacSystem
import ShionUI

@MainActor
final class RecordingStatusBarController: NSObject {
    private let coordinator: ShionRecordingCoordinator
    private let shion: Shion
    private var openWorkspaceHandler: (@MainActor () -> Void)?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var lastObservedTroubleCode: String?

    init(
        coordinator: ShionRecordingCoordinator,
        shion: Shion,
        onOpenWorkspace: (@MainActor () -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.shion = shion
        self.openWorkspaceHandler = onOpenWorkspace
        super.init()
        syncStatusItem()
        observeCoordinator()
    }

    func setOpenWorkspaceHandler(_ handler: @escaping @MainActor () -> Void) {
        self.openWorkspaceHandler = handler
    }

    private func observeCoordinator() {
        withObservationTracking {
            _ = coordinator.isRecording
            _ = coordinator.recorder.seconds
            _ = coordinator.recoveredRecordings
            _ = coordinator.recorder.trouble
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleCoordinatorChanged()
                self.observeCoordinator()
            }
        }
    }

    private func handleCoordinatorChanged() {
        let currentTroubleCode = coordinator.recorder.trouble?.code
        if let currentTroubleCode, currentTroubleCode != lastObservedTroubleCode {
            lastObservedTroubleCode = currentTroubleCode
            Task { @MainActor [weak self] in
                await self?.coordinator.recoverUnfinished()
            }
        } else if currentTroubleCode == nil {
            lastObservedTroubleCode = nil
        }
        syncStatusItem()
    }

    func syncStatusItem() {
        let shouldShow = coordinator.isRecording || !coordinator.recoveredRecordings.isEmpty
        guard shouldShow else {
            if let popover, popover.isShown {
                popover.performClose(nil)
            }
            popover = nil
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
            return
        }

        let item: NSStatusItem
        if let existing = statusItem {
            item = existing
        } else {
            let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = created.button {
                button.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
                button.target = self
                button.action = #selector(togglePopover(_:))
                button.setAccessibilityIdentifier("shion.menubar.recordingStatus")
            }
            statusItem = created
            item = created
        }

        let nextTitle = Self.statusItemTitle(
            isRecording: coordinator.isRecording,
            recordingSeconds: coordinator.recorder.seconds,
            recoveredRecordings: coordinator.recoveredRecordings
        )
        if let button = item.button, button.title != nextTitle {
            button.title = nextTitle
        }
    }

    static func statusItemTitle(
        isRecording: Bool,
        recordingSeconds: Int,
        recoveredRecordings: [Recording]
    ) -> String {
        if isRecording {
            return "● \(ShionRecordingCoordinator.formatElapsedSeconds(recordingSeconds))"
        }
        let formatted: String
        if let seconds = recoveredRecordings.last?.seconds {
            formatted = ShionRecordingCoordinator.formatElapsedSeconds(Int(seconds.rounded()))
        } else {
            formatted = "--:--"
        }
        return "◌ \(formatted)"
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }
        let pop = ensurePopover()
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func ensurePopover() -> NSPopover {
        if let popover {
            return popover
        }
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true

        let rootView = RecordingControlPopoverView(
            coordinator: coordinator,
            resolveTalk: { [weak self] in
                guard let self else { return nil }
                if let quick = self.shion.shown(in: .quick), !quick.removed {
                    return quick
                }
                if let main = self.shion.shown(in: .main), !main.removed {
                    return main
                }
                let fresh = self.shion.newTalk(in: .main)
                self.shion.show(fresh, in: .main)
                return fresh
            },
            onClose: { [weak self] in
                guard let self else { return }
                self.popover?.performClose(nil)
                if self.shion.shown(in: .quick) == nil {
                    self.openWorkspaceHandler?()
                }
            }
        )
        .shionLocaleScope()

        pop.contentViewController = NSHostingController(rootView: rootView)
        self.popover = pop
        return pop
    }
}
#endif
