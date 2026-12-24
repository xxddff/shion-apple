import Foundation
import XCTest
@testable import ShionKit
@testable import ShionUI

final class RebornLocalizationTests: XCTestCase {
    func testLocalizableStringCatalogValidJSONAnd100PercentParity() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let xcstringsURL = repoRoot
            .appendingPathComponent("Sources/ShionUI/Resources/Localizable.xcstrings")

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: xcstringsURL.path),
            "Missing Sources/ShionUI/Resources/Localizable.xcstrings"
        )

        let rawData = try Data(contentsOf: xcstringsURL)
        let rootObject = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: rawData) as? [String: Any],
            "Localizable.xcstrings must be a valid JSON object"
        )
        XCTAssertEqual(rootObject["sourceLanguage"] as? String, "en")

        let stringsDict = try XCTUnwrap(
            rootObject["strings"] as? [String: [String: Any]],
            "Localizable.xcstrings must contain a 'strings' dictionary"
        )
        XCTAssertGreaterThanOrEqual(stringsDict.count, 45)

        let requiredLanguages = ["en", "zh-Hans", "ja"]
        for (key, entry) in stringsDict {
            let localizations = try XCTUnwrap(
                entry["localizations"] as? [String: [String: Any]],
                "Missing 'localizations' for key '\(key)'"
            )
            XCTAssertEqual(
                Set(localizations.keys),
                Set(requiredLanguages),
                "Key '\(key)' must define exact localizations for en, zh-Hans, and ja"
            )

            var placeholderSets: [String: Set<String>] = [:]
            for lang in requiredLanguages {
                let unit = try XCTUnwrap(
                    localizations[lang]?["stringUnit"] as? [String: Any],
                    "Missing stringUnit for '\(key)' in '\(lang)'"
                )
                let value = try XCTUnwrap(unit["value"] as? String)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                XCTAssertFalse(value.isEmpty, "Empty translation for '\(key)' in '\(lang)'")
                placeholderSets[lang] = extractPlaceholderTokens(in: value)
            }

            XCTAssertEqual(placeholderSets["en"], placeholderSets["zh-Hans"], "Placeholder mismatch in '\(key)' (zh-Hans)")
            XCTAssertEqual(placeholderSets["en"], placeholderSets["ja"], "Placeholder mismatch in '\(key)' (ja)")
        }

        // Verify ShionL10n runtime catalogs loaded from Bundle.module match 100%
        let enCatalog = ShionL10n.catalog(for: .en)
        let zhCatalog = ShionL10n.catalog(for: .zhHans)
        let jaCatalog = ShionL10n.catalog(for: .ja)

        XCTAssertEqual(Set(enCatalog.keys), Set(stringsDict.keys))
        XCTAssertEqual(Set(enCatalog.keys), Set(zhCatalog.keys))
        XCTAssertEqual(Set(enCatalog.keys), Set(jaCatalog.keys))

        XCTAssertEqual(ShionL10n.string("desk.welcome.heading", language: .zhHans), "今天想一起梳理什么？")
        XCTAssertEqual(ShionL10n.string("desk.welcome.heading", language: .en), "What shall we work through today?")
        XCTAssertEqual(ShionL10n.string("desk.welcome.heading", language: .ja), "今日は何を一緒に整理しましょうか？")

        // Verify every literal localization key referenced in ShionUI and ShionMacApp exists in the catalog
        let catalogKeys = Set(stringsDict.keys)
        let sourceDirs = [
            repoRoot.appendingPathComponent("Sources/ShionUI"),
            repoRoot.appendingPathComponent("Apps/ShionMac")
        ]
        let keyPattern = try NSRegularExpression(
            pattern: #"(?:tr|ShionL10n\.string|ShionL10n\.format)\(\s*"([a-z0-9_.-]+)""#
        )
        for dir in sourceDirs {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                let range = NSRange(source.startIndex..<source.endIndex, in: source)
                for match in keyPattern.matches(in: source, range: range) {
                    if let keyRange = Range(match.range(at: 1), in: source) {
                        let referencedKey = String(source[keyRange])
                        XCTAssertTrue(
                            catalogKeys.contains(referencedKey),
                            "Referenced key '\(referencedKey)' in \(file.lastPathComponent) is missing from Localizable.xcstrings"
                        )
                    }
                }
            }
        }
    }

    func testDetectLaunchOverrideAndLocaleResolution() {
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn", "--shion-lang", "zh-Hans"],
                environment: [:]
            ),
            .zhHans
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn", "--shion-lang=ja"],
                environment: [:]
            ),
            .ja
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn"],
                environment: ["SHION_LANG": "zh_CN"]
            ),
            .zhHans
        )
        XCTAssertEqual(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn"],
                environment: ["SHION_LANG": "en-US"]
            ),
            .en
        )
        XCTAssertNil(
            ShionLanguage.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn"],
                environment: [:]
            )
        )

        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zhHans)
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["ja-JP", "en-US"]), .ja)
        XCTAssertEqual(ShionLanguage.system.resolved(preferredLanguages: ["fr-FR", "de-DE"]), .en)
    }

    @MainActor
    func testLocaleManagerPersistenceAndLinkProblemTranslations() throws {
        let suiteName = "org.shion.reborn.locale.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = ShionLocaleManager(
            userDefaults: defaults,
            preferredLanguagesProvider: { ["ja-JP", "en-US"] },
            synchronizesGlobalLanguage: false
        )
        XCTAssertEqual(manager.selectedLanguage, .system)
        XCTAssertEqual(manager.resolvedLanguage, .ja)

        manager.selectedLanguage = .zhHans
        XCTAssertEqual(manager.resolvedLanguage, .zhHans)
        XCTAssertEqual(defaults.string(forKey: ShionLocaleManager.userDefaultsKey), "zh-Hans")

        let serverURL = try XCTUnwrap(URL(string: "https://shion.local:8443"))
        let links: [LinkState] = [
            .unpaired(),
            .unpaired(problem: Problem(.revoked)),
            .connecting,
            .online,
            .offline(since: Date(), problem: Problem(.serverFault, ["status": "502"])),
            .needsUpdate
        ]
        for lang in ShionLanguage.concreteCases {
            for link in links {
                XCTAssertFalse(link.shortTitle(in: lang).isEmpty)
                XCTAssertFalse(link.detailDescription(serverAddress: serverURL, in: lang).isEmpty)
            }
            for local in LocalProblem.allCases {
                let text = Problem(local, ["status": "502"]).localizedDescription(in: lang)
                XCTAssertNotEqual(text, ShionL10n.format("problem.generic", local.rawValue, language: lang), "还没有 \(lang) 的说法")
                XCTAssertFalse(text.contains("{"), "\(local.rawValue) 有没填上的空")
            }
            let sample = RebornPreviewTurn.editorialSample(in: lang)
            XCTAssertFalse(sample.title.isEmpty)
            XCTAssertFalse(sample.userPrompt.isEmpty)
            XCTAssertFalse(sample.assistantIntro.isEmpty)
            XCTAssertEqual(sample.assistantPoints.count, 2)
            XCTAssertFalse(sample.assistantOutro.isEmpty)
        }
    }

    private func extractPlaceholderTokens(in template: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "\\{\\w+\\}") else { return [] }
        let range = NSRange(template.startIndex..<template.endIndex, in: template)
        return Set(regex.matches(in: template, range: range).compactMap {
            Range($0.range, in: template).map { String(template[$0]) }
        })
    }
}
