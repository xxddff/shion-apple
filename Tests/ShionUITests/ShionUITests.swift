import Foundation
import SwiftUI
import XCTest
@testable import ShionProtocol
@testable import ShionKit
@testable import ShionUI

final class ShionUITests: XCTestCase {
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
