import Foundation
import SwiftUI
import XCTest
@testable import ShionProtocol
@testable import ShionKit
@testable import ShionUI

final class ShionLocalizationParityTests: XCTestCase {
    func testCompleteKeyAndPlaceholderParityAcrossEnglishChineseAndJapanese() {
        let enCatalog = ShionL10n.catalog(for: .en)
        let zhCatalog = ShionL10n.catalog(for: .zhHans)
        let jaCatalog = ShionL10n.catalog(for: .ja)

        XCTAssertGreaterThan(enCatalog.count, 200, "Expected comprehensive Localizable.xcstrings catalog, got \(enCatalog.count)")
        XCTAssertEqual(Set(enCatalog.keys), Set(zhCatalog.keys), "zh-Hans key set must match en 100%")
        XCTAssertEqual(Set(enCatalog.keys), Set(jaCatalog.keys), "ja key set must match en 100%")

        for key in enCatalog.keys.sorted() {
            let enValue = (enCatalog[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let zhValue = (zhCatalog[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let jaValue = (jaCatalog[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            XCTAssertFalse(enValue.isEmpty, "Empty en translation for key '\(key)'")
            XCTAssertFalse(zhValue.isEmpty, "Empty zh-Hans translation for key '\(key)'")
            XCTAssertFalse(jaValue.isEmpty, "Empty ja translation for key '\(key)'")

            let enTokens = extractPlaceholderTokens(in: enValue)
            let zhTokens = extractPlaceholderTokens(in: zhValue)
            let jaTokens = extractPlaceholderTokens(in: jaValue)

            XCTAssertEqual(enTokens, zhTokens, "Placeholder mismatch between en and zh-Hans for key '\(key)'")
            XCTAssertEqual(enTokens, jaTokens, "Placeholder mismatch between en and ja for key '\(key)'")
        }
    }

    func testSystemLocaleResolutionAndLaunchArgumentParsing() {
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zhHans)
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["zh_CN"]), .zhHans)
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["ja-JP", "en-US"]), .ja)
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["en-US", "ja-JP"]), .en)
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["de-DE", "fr-FR"]), .en)

        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(arguments: ["/Applications/ShionIOS.app/ShionIOS", "--shion-demo-preview", "--shion-lang", "zh-Hans"], environment: [:]),
            .zhHans
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(arguments: ["/Applications/ShionIOS.app/ShionIOS", "--shion-lang=ja"], environment: [:]),
            .ja
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(arguments: ["/Applications/ShionIOS.app/ShionIOS"], environment: ["SHION_LANG": "zh_CN"]),
            .zhHans
        )
    }

    @MainActor
    func testLocaleManagerPersistenceAndLiveSwitching() throws {
        let suiteName = "org.shion.tests.locale.\(UUID().uuidString)"
        let customDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { customDefaults.removePersistentDomain(forName: suiteName) }

        let manager = ShionLocaleManager(
            userDefaults: customDefaults,
            preferredLanguagesProvider: { ["ja-JP", "en-US"] },
            synchronizesGlobalLanguage: false
        )
        XCTAssertEqual(manager.selectedLanguage, .system)
        XCTAssertEqual(manager.resolvedLanguage, .ja)
        XCTAssertEqual(manager.locale.identifier, "ja")

        manager.selectedLanguage = .zhHans
        XCTAssertEqual(manager.resolvedLanguage, .zhHans)
        XCTAssertEqual(customDefaults.string(forKey: ShionLocaleManager.userDefaultsKey), "zh-Hans")

        let reloaded = ShionLocaleManager(
            userDefaults: customDefaults,
            preferredLanguagesProvider: { ["en-US"] },
            synchronizesGlobalLanguage: false
        )
        XCTAssertEqual(reloaded.selectedLanguage, .zhHans)
        XCTAssertEqual(reloaded.resolvedLanguage, .zhHans)
    }

    func testIdiomaticTerminologyAndEnumDisplayTitlesAcrossAllLanguages() {
        XCTAssertEqual(ShionWorkspaceSection.conversation.title(in: .zhHans), "对话与速记")
        XCTAssertEqual(ShionWorkspaceSection.insights.title(in: .zhHans), "问题与洞见")
        XCTAssertEqual(ShionWorkspaceSection.library.title(in: .zhHans), "文件知识库")

        XCTAssertEqual(ShionWorkspaceSection.conversation.title(in: .ja), "対話・キャプチャ")
        XCTAssertEqual(ShionWorkspaceSection.insights.title(in: .ja), "課題・アイデア")
        XCTAssertEqual(ShionWorkspaceSection.library.title(in: .ja), "ファイル書庫")

        XCTAssertEqual(ShionL10n.string("insights.promote_to_thread", language: .zhHans), "展开专题对话")
        XCTAssertEqual(ShionL10n.string("insights.promote_to_extension", language: .zhHans), "生成自扩展")
        XCTAssertEqual(ShionL10n.string("quickask.pin_as_topic", language: .ja), "トピック固定")

        for lang in ShionLanguage.concreteCases {
            for sec in ShionWorkspaceSection.allCases {
                XCTAssertFalse(sec.title(in: lang).isEmpty)
                XCTAssertFalse(sec.subtitle(in: lang).isEmpty)
            }
            for tag in DomainTag.allCases { XCTAssertFalse(tag.displayTitle(in: lang).isEmpty) }
            for kind in InsightItemKind.allCases { XCTAssertFalse(kind.displayTitle(in: lang).isEmpty) }
            for st in InsightItemStatus.allCases { XCTAssertFalse(st.displayTitle(in: lang).isEmpty) }
            for media in LibraryFileItemMediaKind.allCases { XCTAssertFalse(media.displayTitle(in: lang).isEmpty) }
            for idxSt in LibraryFileItemIndexStatus.allCases { XCTAssertFalse(idxSt.displayTitle(in: lang).isEmpty) }
            for src in EvidenceCiteSourceType.allCases { XCTAssertFalse(src.displayTitle(in: lang).isEmpty) }
            for target in SilentAuditEntryTargetSystem.allCases { XCTAssertFalse(target.displayTitle(in: lang).isEmpty) }
            for kind in ShionCardKind.allCases { XCTAssertFalse(kind.displayTitle(in: lang).isEmpty) }
            for priority in ShionCardPriority.allCases { XCTAssertFalse(priority.displayTitle(in: lang).isEmpty) }
            for status in ShionCardStatus.allCases { XCTAssertFalse(status.displayTitle(in: lang).isEmpty) }
            for presence in ShionPresenceState.allCases { XCTAssertFalse(presence.displayTitle(in: lang).isEmpty) }
            for stageStatus in WatchStageStatus.allCases { XCTAssertFalse(stageStatus.displayTitle(in: lang).isEmpty) }
            for watchStatus in LongHorizonWatchStatus.allCases { XCTAssertFalse(watchStatus.displayTitle(in: lang).isEmpty) }
            for connState in [ShionConnectionState.connected, .connecting, .reconnecting, .disconnected] {
                XCTAssertFalse(connState.shortTitle(in: lang, isConfigured: true).isEmpty)
                XCTAssertFalse(connState.displayTitle(in: lang, isConfigured: false).isEmpty)
            }
            for spec in ShionNotificationSupport.defaultCategorySpecs(language: lang) {
                for action in spec.actions { XCTAssertFalse(action.title.isEmpty) }
            }
        }
    }

    @MainActor
    func testLocalizedPreviewStoresShowcase3ViewsAndExtensionSlots() {
        for lang in ShionLanguage.concreteCases {
            let store = ShionStore.previewStore(language: lang)
            XCTAssertTrue(store.pendingCards.isEmpty, "Zero duplicate GTD task-approval backlog in \(lang.rawValue)")
            XCTAssertEqual(store.undoableAudits.count, 1)
            XCTAssertEqual(store.sidebarThreads.count, 2)
            XCTAssertEqual(store.sidebarThreads.filter { $0.mode == .pinned }.count, 1)
            XCTAssertEqual(store.sidebarThreads.filter { $0.inWorkspace == true && $0.mode == .scratch }.count, 1)
            XCTAssertFalse(store.activeScratchTurns.isEmpty)
            XCTAssertEqual(store.insights.count, 3)
            XCTAssertEqual(store.libraryFiles.count, 3)
            XCTAssertEqual(store.watches.count, 1)
            XCTAssertTrue(store.isDemoPreview)
            XCTAssertFalse(store.isConfigured)
            XCTAssertNil(store.makeRESTClient())
            XCTAssertEqual(store.extensions.map(\.extId), ["demo-methods"])
            XCTAssertNotNil(store.extensionPanels["demo-methods"])
            XCTAssertTrue(store.availableContextPills.allSatisfy { $0.sourceExtId == "demo-methods" })
            XCTAssertEqual(store.availableContextPills.count, 2)
            XCTAssertTrue(store.activeContextPillIds.isEmpty)
        }
    }

    private func extractPlaceholderTokens(in template: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "\\{[0-9]+\\}") else { return [] }
        let matches = regex.matches(in: template, range: NSRange(template.startIndex..<template.endIndex, in: template))
        return Set(matches.compactMap { Range($0.range, in: template).map { String(template[$0]) } })
    }
}
