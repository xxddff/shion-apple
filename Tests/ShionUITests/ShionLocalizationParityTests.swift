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

        XCTAssertGreaterThan(enCatalog.count, 150, "Expected comprehensive Localizable.strings catalog, got \(enCatalog.count)")
        XCTAssertEqual(Set(enCatalog.keys), Set(zhCatalog.keys), "zh-Hans key set must match en 100%")
        XCTAssertEqual(Set(enCatalog.keys), Set(jaCatalog.keys), "ja key set must match en 100%")

        for key in enCatalog.keys.sorted() {
            let enValue = (enCatalog[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let zhValue = (zhCatalog[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let jaValue = (jaCatalog[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            XCTAssertFalse(enValue.isEmpty, "Empty en translation for key '\(key)'")
            XCTAssertFalse(zhValue.isEmpty, "Empty zh-Hans translation for key '\(key)'")
            XCTAssertFalse(jaValue.isEmpty, "Empty ja translation for key '\(key)'")

            // Verify `{0}`, `{1}`, ... positional placeholder parity across all 3 languages.
            let enTokens = extractPlaceholderTokens(in: enValue)
            let zhTokens = extractPlaceholderTokens(in: zhValue)
            let jaTokens = extractPlaceholderTokens(in: jaValue)

            XCTAssertEqual(enTokens, zhTokens, "Placeholder mismatch between en and zh-Hans for key '\(key)'")
            XCTAssertEqual(enTokens, jaTokens, "Placeholder mismatch between en and ja for key '\(key)'")
        }
    }

    func testSystemLocaleResolutionAndLaunchArgumentParsing() {
        XCTAssertEqual(
            ShionLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]),
            .zhHans
        )
        XCTAssertEqual(
            ShionLanguage.system.resolved(preferredLanguages: ["zh_CN"]),
            .zhHans
        )
        XCTAssertEqual(
            ShionLanguage.system.resolved(preferredLanguages: ["ja-JP", "en-US"]),
            .ja
        )
        XCTAssertEqual(
            ShionLanguage.system.resolved(preferredLanguages: ["en-US", "ja-JP"]),
            .en
        )
        XCTAssertEqual(
            ShionLanguage.system.resolved(preferredLanguages: ["de-DE", "fr-FR"]),
            .en
        )

        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionIOS.app/ShionIOS", "--shion-demo-preview", "--shion-lang", "zh-Hans"],
                environment: [:]
            ),
            .zhHans
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionIOS.app/ShionIOS", "--shion-lang=ja"],
                environment: [:]
            ),
            .ja
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionIOS.app/ShionIOS"],
                environment: ["SHION_LANG": "zh_CN"]
            ),
            .zhHans
        )
    }

    @MainActor
    func testLocaleManagerPersistenceAndLiveSwitching() throws {
        let suiteName = "org.shion.tests.locale.\(UUID().uuidString)"
        let customDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            customDefaults.removePersistentDomain(forName: suiteName)
        }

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

        // Reloading a second manager from the same UserDefaults suite restores `zh-Hans`.
        let reloaded = ShionLocaleManager(
            userDefaults: customDefaults,
            preferredLanguagesProvider: { ["en-US"] },
            synchronizesGlobalLanguage: false
        )
        XCTAssertEqual(reloaded.selectedLanguage, .zhHans)
        XCTAssertEqual(reloaded.resolvedLanguage, .zhHans)
    }

    func testIdiomaticTerminologyAndEnumDisplayTitlesAcrossAllLanguages() {
        XCTAssertEqual(ShionWorkspaceSection.inboxCards.title(in: .zhHans), "收件匣卡片")
        XCTAssertEqual(ShionWorkspaceSection.threads.title(in: .zhHans), "话题会话")
        XCTAssertEqual(ShionWorkspaceSection.watchesAndShelf.title(in: .zhHans), "守望与资料架")

        XCTAssertEqual(ShionWorkspaceSection.inboxCards.title(in: .ja), "受信カード")
        XCTAssertEqual(ShionWorkspaceSection.threads.title(in: .ja), "スレッド")
        XCTAssertEqual(ShionWorkspaceSection.watchesAndShelf.title(in: .ja), "ウォッチ & 資料棚")

        XCTAssertEqual(ShionL10n.string("card.why_now", language: .zhHans), "为什么是现在")
        XCTAssertEqual(ShionL10n.string("card.why_now", language: .ja), "今通知する理由")
        XCTAssertEqual(ShionL10n.string("card.action.discuss_with_shion", language: .zhHans), "与シオン探讨")
        XCTAssertEqual(ShionL10n.string("card.action.discuss_with_shion", language: .ja), "シオンと議論する")
        XCTAssertEqual(ShionL10n.string("quickask.pin_as_topic", language: .zhHans), "钉为正式话题")
        XCTAssertEqual(ShionL10n.string("quickask.pin_as_topic", language: .ja), "トピックとして固定")

        for lang in ShionLanguage.concreteCases {
            for tag in DomainTag.allCases {
                XCTAssertFalse(tag.displayTitle(in: lang).isEmpty)
            }
            for kind in ShionCardKind.allCases {
                XCTAssertFalse(kind.displayTitle(in: lang).isEmpty)
            }
            for priority in ShionCardPriority.allCases {
                XCTAssertFalse(priority.displayTitle(in: lang).isEmpty)
            }
            for status in ShionCardStatus.allCases {
                XCTAssertFalse(status.displayTitle(in: lang).isEmpty)
            }
            for presence in ShionPresenceState.allCases {
                XCTAssertFalse(presence.displayTitle(in: lang).isEmpty)
            }
            for stageStatus in WatchStageStatus.allCases {
                XCTAssertFalse(stageStatus.displayTitle(in: lang).isEmpty)
            }
            for watchStatus in LongHorizonWatchStatus.allCases {
                XCTAssertFalse(watchStatus.displayTitle(in: lang).isEmpty)
            }
            for docCat in ReferenceDocumentCategory.allCases {
                XCTAssertFalse(docCat.displayTitle(in: lang).isEmpty)
            }
            for connState in [ShionConnectionState.connected, .connecting, .reconnecting, .disconnected] {
                XCTAssertFalse(connState.shortTitle(in: lang, isConfigured: true).isEmpty)
                XCTAssertFalse(connState.displayTitle(in: lang, isConfigured: false).isEmpty)
            }

            let notifSpecs = ShionNotificationSupport.defaultCategorySpecs(language: lang)
            XCTAssertEqual(notifSpecs.count, 4)
            for spec in notifSpecs {
                for action in spec.actions {
                    XCTAssertFalse(action.title.isEmpty)
                }
            }
        }
    }

    @MainActor
    func testLocalizedPreviewStoresAreCohesiveAndComplete() {
        for lang in ShionLanguage.concreteCases {
            let store = ShionStore.previewStore(language: lang)
            XCTAssertEqual(store.pendingCards.count, 4, "previewStore(\(lang.rawValue)) must have 4 pending cards")
            XCTAssertEqual(store.undoableAudits.count, 1)
            XCTAssertEqual(store.sidebarThreads.count, 4)
            XCTAssertFalse(store.activeScratchTurns.isEmpty)
            XCTAssertEqual(store.watches.count, 2)
            XCTAssertEqual(store.referenceShelf.count, 3)
        }
    }

    private func extractPlaceholderTokens(in template: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "\\{[0-9]+\\}") else {
            return []
        }
        let range = NSRange(template.startIndex..<template.endIndex, in: template)
        let matches = regex.matches(in: template, range: range)
        var tokens: Set<String> = []
        for match in matches {
            if let swiftRange = Range(match.range, in: template) {
                tokens.insert(String(template[swiftRange]))
            }
        }
        return tokens
    }
}
