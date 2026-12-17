import Foundation
#if canImport(Security)
import Security
#endif
import SwiftUI
import XCTest
@testable import ShionProtocol
@testable import ShionKit
@testable import ShionUI

/// Mock `KeychainBackend` simulating an unsigned/ad-hoc build that rejects `accessGroup != nil` with `OSStatus -34018` (`errSecMissingEntitlement`).
private final class UnsignedEntitlementRejectingKeychainBackend: KeychainBackend, @unchecked Sendable {
    private let fallback = InMemoryKeychainBackend()
    private let lock = NSLock()
    private(set) var rejectedAccessGroupCalls: Int = 0
    private(set) var fallbackUngroupedCalls: Int = 0

    func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        if let accessGroup, !accessGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recordRejected()
            throw ShionKeychainError.unexpectedStatus(SecurityKeychainBackend.missingEntitlementStatus)
        }
        recordFallback()
        return try fallback.readData(service: service, account: account, accessGroup: nil)
    }

    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        if let accessGroup, !accessGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recordRejected()
            throw ShionKeychainError.unexpectedStatus(SecurityKeychainBackend.missingEntitlementStatus)
        }
        recordFallback()
        try fallback.writeData(data, service: service, account: account, accessGroup: nil)
    }

    func deleteData(service: String, account: String, accessGroup: String?) throws {
        if let accessGroup, !accessGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recordRejected()
            throw ShionKeychainError.unexpectedStatus(SecurityKeychainBackend.missingEntitlementStatus)
        }
        recordFallback()
        try fallback.deleteData(service: service, account: account, accessGroup: nil)
    }

    private func recordRejected() {
        lock.lock()
        rejectedAccessGroupCalls += 1
        lock.unlock()
    }

    private func recordFallback() {
        lock.lock()
        fallbackUngroupedCalls += 1
        lock.unlock()
    }
}

#if canImport(Security)
/// Thread-safe simulated `SecItem*` store rejecting queries containing `kSecAttrAccessGroup` with `-34018` (`errSecMissingEntitlement`).
private final class SimulatedSecItemBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private(set) var missingEntitlementCount: Int = 0
    private(set) var ungroupedSuccessCount: Int = 0

    private func key(for query: [String: Any]) -> String {
        let service = (query[kSecAttrService as String] as? String) ?? ""
        let account = (query[kSecAttrAccount as String] as? String) ?? ""
        return "\(service)::\(account)"
    }

    func makeOperations() -> SecurityItemOperations {
        SecurityItemOperations(
            copyMatching: { [weak self] query in
                guard let self else { return (errSecItemNotFound, nil, false) }
                self.lock.lock()
                defer { self.lock.unlock() }
                if query[kSecAttrAccessGroup as String] != nil {
                    self.missingEntitlementCount += 1
                    return (SecurityKeychainBackend.missingEntitlementStatus, nil, false)
                }
                self.ungroupedSuccessCount += 1
                guard let stored = self.items[self.key(for: query)] else {
                    return (errSecItemNotFound, nil, false)
                }
                return (errSecSuccess, stored, true)
            },
            add: { [weak self] query in
                guard let self else { return errSecParam }
                self.lock.lock()
                defer { self.lock.unlock() }
                if query[kSecAttrAccessGroup as String] != nil {
                    self.missingEntitlementCount += 1
                    return SecurityKeychainBackend.missingEntitlementStatus
                }
                let itemKey = self.key(for: query)
                if self.items[itemKey] != nil {
                    return errSecDuplicateItem
                }
                self.ungroupedSuccessCount += 1
                self.items[itemKey] = query[kSecValueData as String] as? Data
                return errSecSuccess
            },
            update: { [weak self] query, attributes in
                guard let self else { return errSecParam }
                self.lock.lock()
                defer { self.lock.unlock() }
                if query[kSecAttrAccessGroup as String] != nil {
                    self.missingEntitlementCount += 1
                    return SecurityKeychainBackend.missingEntitlementStatus
                }
                let itemKey = self.key(for: query)
                guard self.items[itemKey] != nil else {
                    return errSecItemNotFound
                }
                self.ungroupedSuccessCount += 1
                if let updated = attributes[kSecValueData as String] as? Data {
                    self.items[itemKey] = updated
                }
                return errSecSuccess
            },
            delete: { [weak self] query in
                guard let self else { return errSecParam }
                self.lock.lock()
                defer { self.lock.unlock() }
                if query[kSecAttrAccessGroup as String] != nil {
                    self.missingEntitlementCount += 1
                    return SecurityKeychainBackend.missingEntitlementStatus
                }
                self.ungroupedSuccessCount += 1
                self.items.removeValue(forKey: self.key(for: query))
                return errSecSuccess
            }
        )
    }
}
#endif

final class ShionUITests: XCTestCase {
    func testWorkspaceSectionAndLanguageIdentifiableTagParity() {
        // CRITICAL: ForEach(ShionWorkspaceSection.allCases) inside List(selection: Binding<ShionWorkspaceSection?>)
        // requires `Identifiable.ID == Self` so ForEach's implicit row tag type matches the selection binding value type.
        XCTAssertTrue(ShionWorkspaceSection.ID.self == ShionWorkspaceSection.self)
        XCTAssertEqual(ShionWorkspaceSection.inboxCards.id, ShionWorkspaceSection.inboxCards)
        XCTAssertEqual(ShionWorkspaceSection.threads.id, ShionWorkspaceSection.threads)
        XCTAssertEqual(ShionWorkspaceSection.watchesAndShelf.id, ShionWorkspaceSection.watchesAndShelf)

        XCTAssertTrue(ShionLanguage.ID.self == ShionLanguage.self)
        for language in ShionLanguage.allCases {
            XCTAssertEqual(language.id, language)
        }

        let watchSelection = WatchesAndShelfListColumnView.SelectionItem.watch("watch-1")
        let drawerSelection = WatchesAndShelfListColumnView.SelectionItem.uploadDrawer
        let docSelection = WatchesAndShelfListColumnView.SelectionItem.document("doc-1")
        XCTAssertNotEqual(watchSelection, drawerSelection)
        XCTAssertNotEqual(docSelection, drawerSelection)
    }

    @MainActor
    func testCrossSurfaceNavigationAndOptimisticThreadTransitions() async throws {
        let store = ShionStore.previewStore(language: .zhHans)
        XCTAssertEqual(store.activeWorkspaceSection, .inboxCards)

        // 1. MenuBarExtra pending card navigation switches to `.inboxCards` and selects the target card.
        store.focusWatchesAndShelf()
        XCTAssertEqual(store.activeWorkspaceSection, .watchesAndShelf)

        store.focusInboxCard("card-disc-1")
        XCTAssertEqual(store.activeWorkspaceSection, .inboxCards)
        XCTAssertEqual(store.selectedCardId, "card-disc-1")

        // 2. Creating a brand-new pinned topic immediately switches to `.threads` and selects the optimistic thread
        //    with zero dead delay, then reconciles seamlessly when `thread.updated` echoes back from the server.
        let initialSidebarCount = store.sidebarThreads.count
        _ = try await store.createThread(
            mode: .pinned,
            title: "新纵向队列敏感性分析",
            domain: .research,
            primaryModel: .claudeOpus,
            initialPrompt: "对比随机斜率与分层先验"
        )

        XCTAssertEqual(store.activeWorkspaceSection, .threads)
        let optimisticId = try XCTUnwrap(store.selectedThreadId)
        XCTAssertTrue(optimisticId.hasPrefix("pending-pinned-"))
        XCTAssertEqual(store.sidebarThreads.count, initialSidebarCount + 1)
        XCTAssertEqual(store.turns(for: optimisticId).first?.userPrompt, "对比随机斜率与分层先验")

        let serverConfirmed = ThreadSummary(
            threadId: "thr-server-confirmed-1",
            mode: .pinned,
            title: "新纵向队列敏感性分析",
            domain: .research,
            activeBranchId: "main",
            updatedAt: "2026-12-16T10:30:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_new_topic_1",
                timestamp: "2026-12-16T10:30:00Z",
                type: .threadUpdated,
                payload: try ShionJSONValue.encodeModel(serverConfirmed)
            )
        )

        XCTAssertEqual(store.selectedThreadId, "thr-server-confirmed-1")
        XCTAssertFalse(store.allThreads.contains(where: { $0.threadId == optimisticId }))
        XCTAssertEqual(store.sidebarThreads.count, initialSidebarCount + 1)
        XCTAssertEqual(store.turns(for: "thr-server-confirmed-1").first?.userPrompt, "对比随机斜率与分层先验")

        // 3. Upgrading an Inbox Card to a Thread immediately navigates to `.threads` with an optimistic thread,
        //    then reconciles to the server's canonical spawned thread ID.
        store.focusInboxCard("card-disc-1")
        let cardToUpgrade = try XCTUnwrap(store.pendingCards.first(where: { $0.cardId == "card-disc-1" }))
        try await store.upgradeCardToThread(cardToUpgrade)

        XCTAssertEqual(store.activeWorkspaceSection, .threads)
        XCTAssertEqual(store.selectedThreadId, "pending-card-thread-card-disc-1")

        let upgradedThread = ThreadSummary(
            threadId: "thr-from-card-disc-1",
            mode: .pinned,
            title: cardToUpgrade.title,
            domain: cardToUpgrade.domain,
            originCardId: "card-disc-1",
            activeBranchId: "main",
            updatedAt: "2026-12-16T10:35:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_card_upgrade_1",
                timestamp: "2026-12-16T10:35:00Z",
                type: .threadUpdated,
                payload: try ShionJSONValue.encodeModel(upgradedThread)
            )
        )
        XCTAssertEqual(store.selectedThreadId, "thr-from-card-disc-1")
        XCTAssertFalse(store.allThreads.contains(where: { $0.threadId == "pending-card-thread-card-disc-1" }))

        // 4. Pinning a Quick Ask scratch thread promotes it and switches workspace section to `.threads`.
        store.focusInboxCard()
        let scratch = try XCTUnwrap(store.activeScratchThread)
        try await store.pinThread(
            threadId: scratch.threadId,
            pinned: true,
            title: "钉选的速问话题",
            domain: .academicAdmin
        )
        XCTAssertEqual(store.activeWorkspaceSection, .threads)
        XCTAssertEqual(store.selectedThreadId, scratch.threadId)

        // 5. Quick Ask focus trigger & closed-window Settings request latching.
        let prevFocus = store.quickAskFocusTrigger
        store.requestQuickAskFocus()
        XCTAssertEqual(store.quickAskFocusTrigger, prevFocus + 1)

        XCTAssertFalse(store.consumePendingSettingsRequest())
        store.requestOpenSettings()
        XCTAssertTrue(store.hasPendingSettingsRequest)
        XCTAssertTrue(store.consumePendingSettingsRequest())
        XCTAssertFalse(store.consumePendingSettingsRequest())
    }

    @MainActor
    func testLiveConnectionRequirementSurfacesErrorsAndRollsBackOptimisticState() async throws {
        let store = ShionStore(keychainStore: .inMemory())
        store.requiresLiveConnection = true

        let seedThread = ThreadSummary(
            threadId: "thr-live-1",
            mode: .pinned,
            title: "Live Check",
            domain: .general,
            activeBranchId: "main",
            updatedAt: "2026-12-16T09:00:00Z"
        )
        store.apply(
            ServerEnvelope(
                v: "1.0",
                cursor: "cur_seed_1",
                timestamp: "2026-12-16T09:00:00Z",
                type: .threadUpdated,
                payload: try ShionJSONValue.encodeModel(seedThread)
            )
        )

        // Attempting sendPrompt while unconfigured/disconnected must throw and roll back the optimistic turn
        // so the thread does not remain stuck in a fake streaming state.
        do {
            try await store.sendPrompt(threadId: "thr-live-1", content: "Are we online?")
            XCTFail("Expected ShionWebSocketError.notConnected when requiresLiveConnection == true and disconnected")
        } catch {
            let message = store.recordClientError(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertEqual(store.lastError?.code, "NOT_CONFIGURED")
        }
        XCTAssertFalse(store.isThreadStreaming("thr-live-1"))
        XCTAssertTrue(store.turns(for: "thr-live-1").isEmpty)

        // Configuring an endpoint without an active WebSocket connection reports NOT_CONNECTED.
        try store.saveConfiguration(
            ShionEndpointConfig(baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")))
        )
        do {
            _ = try await store.createThread(mode: .pinned, title: "Should Roll Back")
            XCTFail("Expected ShionWebSocketError.notConnected while offline")
        } catch {
            _ = store.recordClientError(error)
            XCTAssertEqual(store.lastError?.code, "NOT_CONNECTED")
        }
        XCTAssertFalse(store.allThreads.contains(where: { $0.title == "Should Roll Back" }))
    }

    func testUnsignedKeychainMissingEntitlement34018Fallback() throws {
        let config = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion.example.org")),
            cfAccessClientId: "cf-id.access",
            cfAccessClientSecret: "cf-secret",
            deviceBearerToken: "bearer-token"
        )

        // 1. Verify ShionKeychainStore fallback when a backend throws OSStatus -34018 on grouped queries.
        let rejectingBackend = UnsignedEntitlementRejectingKeychainBackend()
        let storeKeychain = ShionKeychainStore(
            service: "org.shion.tests.unsigned",
            accessGroup: ShionEndpointConfig.defaultAppGroupIdentifier,
            backend: rejectingBackend
        )
        try storeKeychain.saveEndpointConfig(config)
        XCTAssertEqual(try storeKeychain.loadEndpointConfig(), config)
        try storeKeychain.deleteEndpointConfig()
        XCTAssertNil(try storeKeychain.loadEndpointConfig())
        XCTAssertGreaterThanOrEqual(rejectingBackend.rejectedAccessGroupCalls, 4)
        XCTAssertGreaterThanOrEqual(rejectingBackend.fallbackUngroupedCalls, 4)

        // 2. Verify SecurityKeychainBackend directly retries without kSecAttrAccessGroup on -34018 (add, update, read, delete).
        #if canImport(Security)
        let secBox = SimulatedSecItemBox()
        let secBackend = SecurityKeychainBackend(operations: secBox.makeOperations())
        let secKeychain = ShionKeychainStore(
            service: "org.shion.tests.secitem",
            accessGroup: ShionEndpointConfig.defaultAppGroupIdentifier,
            backend: secBackend
        )

        try secKeychain.saveEndpointConfig(config)
        XCTAssertEqual(try secKeychain.loadEndpointConfig(), config)

        let updatedConfig = ShionEndpointConfig(
            baseURL: try XCTUnwrap(URL(string: "https://shion-updated.example.org")),
            deviceBearerToken: "updated-bearer"
        )
        try secKeychain.saveEndpointConfig(updatedConfig)
        XCTAssertEqual(try secKeychain.loadEndpointConfig(), updatedConfig)

        try secKeychain.deleteEndpointConfig()
        XCTAssertNil(try secKeychain.loadEndpointConfig())
        XCTAssertGreaterThanOrEqual(secBox.missingEntitlementCount, 5)
        XCTAssertGreaterThanOrEqual(secBox.ungroupedSuccessCount, 5)
        #endif
    }

    func testSidebarThreadFilterExcludesScratchAndGroupsByDomain() {
        let filtered = ShionThreadFilter.sidebarThreads(from: ShionSampleFixtures.sampleThreads)
        XCTAssertEqual(filtered.count, 2)
        XCTAssertFalse(filtered.contains(where: { $0.threadId == "thread-scratch-hidden" }))

        let cardUpgradedScratch = ThreadSummary(
            threadId: "thread-upgraded-from-card",
            mode: .scratch,
            title: "Upgraded Discussion",
            domain: .academicAdmin,
            originCardId: "card-proposal-1",
            activeBranchId: "main",
            updatedAt: "2026-12-16T11:00:00Z"
        )
        let groups = ShionThreadFilter.groupedByDomain(ShionSampleFixtures.sampleThreads + [cardUpgradedScratch])
        XCTAssertEqual(groups.map(\.domain), [.research, .academicAdmin, .points])
    }

    func testCompareModelSelectionCapsAtThreeModels() {
        var selection: [ModelSlotId] = []
        selection = ShionCompareModelSelection.toggle(.auto, in: selection)
        XCTAssertTrue(selection.isEmpty, ".auto must not be added to explicit compareModels list")

        selection = ShionCompareModelSelection.toggle(.gptCodex, in: selection)
        selection = ShionCompareModelSelection.toggle(.claudeOpus, in: selection)
        selection = ShionCompareModelSelection.toggle(.geminiNeon, in: selection)
        XCTAssertEqual(selection, [.gptCodex, .claudeOpus, .geminiNeon])

        // 4th model must be rejected when maxCount == 3
        selection = ShionCompareModelSelection.toggle(.gpt63Astra, in: selection)
        XCTAssertEqual(selection.count, 3)

        // Toggling an existing model removes it
        selection = ShionCompareModelSelection.toggle(.claudeOpus, in: selection)
        XCTAssertEqual(selection, [.gptCodex, .geminiNeon])
    }

    func testUnifiedDiffLineParserClassifiesDiffMarkers() {
        let diff = """
        --- a/extensions/checker/index.ts
        +++ b/extensions/checker/index.ts
        @@ -1,3 +1,4 @@
         const strictMode = true;
        -return false;
        +return strictMode;
        """
        let parsed = ShionUnifiedDiffLine.parse(diff)
        XCTAssertEqual(parsed.count, 6)
        XCTAssertEqual(parsed[0].kind, .fileHeader)
        XCTAssertEqual(parsed[1].kind, .fileHeader)
        XCTAssertEqual(parsed[2].kind, .hunkHeader)
        XCTAssertEqual(parsed[3].kind, .context)
        XCTAssertEqual(parsed[4].kind, .deletion)
        XCTAssertEqual(parsed[5].kind, .addition)
    }

    func testHighPriorityMicroAskFilter() {
        let urgent = ShionThreadFilter.highPriorityMicroAsks(from: ShionSampleFixtures.sampleCards)
        XCTAssertEqual(urgent.map(\.cardId), ["card-micro-1"])
    }

    @MainActor
    func testAllMultiplatformViewsInstantiateWithPreviewStore() {
        let store = ShionStore.previewStore()

        _ = ShionRootWorkspaceView(store: store)
        _ = InboxCardsView(store: store)
        _ = SilentUndoBanner(store: store)
        _ = ThreadsWorkspaceView(store: store)
        _ = ThreadsSidebarColumnView(store: store)
        _ = NewTopicComposerSheet(store: store, onFinish: {})
        _ = QuickAskFloatingView(store: store)
        _ = WatchesAndShelfView(store: store)
        _ = ConnectionSettingsView(store: store)

        for card in ShionSampleFixtures.sampleCards {
            _ = ShionCardRendererView(card: card, store: store)
        }
        if let firstThread = store.sidebarThreads.first {
            _ = ThreadConversationDetailView(thread: firstThread, store: store)
        }
    }
}
