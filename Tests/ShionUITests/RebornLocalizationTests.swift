import Foundation
import XCTest
@testable import ShionKit
import ShionMacSystem
@testable import ShionUI

final class RebornLocalizationTests: XCTestCase {
    private static let allServerProblemCodes: [String] = [
        "account_unavailable",
        "audio_too_large",
        "audio_unsupported",
        "body_too_large",
        "branch_changed",
        "empty_input",
        "file_mismatch",
        "file_missing",
        "file_size_conflict",
        "file_too_large",
        "generation_failed",
        "internal_error",
        "invalid_request",
        "invalid_session",
        "model_busy",
        "model_credentials_missing",
        "model_credentials_rejected",
        "native_client_only",
        "page_unavailable",
        "pairing_code_invalid",
        "provider_unavailable",
        "request_id_conflict",
        "retry_unavailable",
        "search_rate_limited",
        "search_unavailable",
        "session_exists",
        "storage_full",
        "transcript_missing",
        "transcription_failed",
        "transcription_unavailable",
        "transcription_uncertain",
        "unavailable",
        "unsupported_effort"
    ]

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
        XCTAssertGreaterThanOrEqual(stringsDict.count, 80)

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

        // Onboarding walkthrough copy regressions (Issue #27)
        XCTAssertEqual(
            ShionL10n.string("desk.composer.steer_help", language: .zhHans),
            "在她下一步之前补充，已经开始的这一步会先做完。"
        )
        XCTAssertEqual(
            ShionL10n.string("desk.composer.steer_help", language: .en),
            "Add before her next step; the step already underway finishes first."
        )
        XCTAssertEqual(
            ShionL10n.string("desk.composer.steer_help", language: .ja),
            "次のステップの前に補足します（進行中のステップは先に完了します）。"
        )
        XCTAssertEqual(
            ShionL10n.string("pairing.code_once_hint", language: .zhHans),
            "配对码 10 分钟内有效，仅可使用一次。"
        )
        XCTAssertEqual(
            ShionL10n.string("pairing.code_once_hint", language: .en),
            "Pairing codes expire in 10 minutes and can only be used once."
        )
        XCTAssertEqual(
            ShionL10n.string("pairing.code_once_hint", language: .ja),
            "ペアリングコードは 10 分間有効で、1 回のみ使用できます。"
        )
        XCTAssertEqual(
            ShionL10n.string("quickask.shortcut_conflict_hint", language: .zhHans),
            "⌥Space 已被占用"
        )
        XCTAssertEqual(
            ShionL10n.string("quickask.shortcut_conflict_hint", language: .en),
            "⌥Space in use"
        )
        XCTAssertEqual(
            ShionL10n.string("quickask.shortcut_conflict_hint", language: .ja),
            "⌥Space 使用中"
        )
        XCTAssertEqual(ShionL10n.string("desk.composer.model_none", language: .zhHans), "无可用模型")
        XCTAssertEqual(ShionL10n.string("desk.composer.model_none", language: .en), "No models")
        XCTAssertEqual(ShionL10n.string("desk.composer.model_none", language: .ja), "モデルなし")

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

    func testDetectLaunchOverrideForLanguageAndDeskStyle() {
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

        // RebornDeskStyle launch override & parsing tests
        XCTAssertEqual(
            RebornDeskStyle.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn", "--shion-desk-style", "carded"],
                environment: ["SHION_DESK_STYLE": "flat"]
            ),
            .cardedWarmGradient
        )
        XCTAssertEqual(
            RebornDeskStyle.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn", "--shion-desk-style=flat-editorial-paper"],
                environment: [:]
            ),
            .flatEditorialPaper
        )
        XCTAssertEqual(
            RebornDeskStyle.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn"],
                environment: ["SHION_DESK_STYLE": "carded-warm-gradient"]
            ),
            .cardedWarmGradient
        )
        XCTAssertEqual(
            RebornDeskStyle.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn"],
                environment: ["SHION_DESK_STYLE": "paper"]
            ),
            .flatEditorialPaper
        )
        XCTAssertNil(
            RebornDeskStyle.detectLaunchOverride(
                arguments: ["/Applications/ShionReborn.app/Contents/MacOS/ShionReborn", "--shion-desk-style", "neon"],
                environment: [:]
            )
        )
    }

    @MainActor
    func testLocaleManagerPersistenceAndAllServerAndLocalProblemTranslations() throws {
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

        let sampleParams: [String: String] = [
            "status": "502",
            "account": "研究组",
            "modelId": "anthropic/claude-sonnet-4-6",
            "app": "Safari",
            "name": "讲义 第3回.pdf"
        ]

        for lang in ShionLanguage.concreteCases {
            for link in links {
                XCTAssertFalse(link.shortTitle(in: lang).isEmpty)
                XCTAssertFalse(link.detailDescription(serverAddress: serverURL, in: lang).isEmpty)
            }

            // Verify every LocalProblem translates cleanly without falling back to problem.generic or leaving {param}
            for local in LocalProblem.allCases {
                let text = Problem(local, sampleParams).localizedDescription(in: lang)
                let genericFallback = ShionL10n.format("problem.generic", local.rawValue, language: lang)
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertNotEqual(text, genericFallback, "LocalProblem '\(local.rawValue)' fell back to generic in \(lang)")
                XCTAssertFalse(text.contains("{") || text.contains("}"), "LocalProblem '\(local.rawValue)' has unfilled placeholder in \(lang): \(text)")
            }

            // Verify all server Problem.code strings translate cleanly in en, zh-Hans, and ja (both with and without params)
            let macCodes = TakeError.Reason.allCases.map(\.rawValue) + FolderProblem.allCases.map(\.rawValue) + DictationProblem.allCases.map(\.rawValue)
                + RecorderProblem.allCases.map(\.rawValue)
            for serverCode in Self.allServerProblemCodes + macCodes {
                let text = Problem(code: serverCode, params: sampleParams).localizedDescription(in: lang)
                let genericFallback = ShionL10n.format("problem.generic", serverCode, language: lang)
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertNotEqual(text, genericFallback, "Server Problem '\(serverCode)' fell back to generic in \(lang)")
                XCTAssertFalse(text.contains("{") || text.contains("}"), "Server Problem '\(serverCode)' has unfilled placeholder in \(lang): \(text)")

                let withoutParams = Problem(code: serverCode, params: [:]).localizedDescription(in: lang)
                XCTAssertFalse(withoutParams.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(withoutParams.contains("{") || withoutParams.contains("}"), "Missing params leaked raw placeholder for '\(serverCode)' in \(lang): \(withoutParams)")
            }

            // Verify modelId resolves to human-readable Model.name when catalog is provided
            let sampleModel = Model(
                id: "anthropic/claude-sonnet-4-6",
                name: "Claude Sonnet 4.6",
                provider: "Anthropic",
                account: "研究组",
                billing: "api",
                supportsImages: true,
                efforts: ["low", "medium", "high"],
                available: true,
                problem: nil
            )
            let namedProviderProblem = Problem(
                code: "provider_unavailable",
                params: ["modelId": "anthropic/claude-sonnet-4-6"]
            ).localizedDescription(in: lang, models: [sampleModel])
            XCTAssertTrue(namedProviderProblem.contains("Claude Sonnet 4.6"))
            XCTAssertFalse(namedProviderProblem.contains("anthropic/claude-sonnet-4-6"))

            // Verify unknown future problem code falls back cleanly to problem.generic with zero unfilled placeholders
            let unknown = Problem(code: "future_unknown_code", params: [:]).localizedDescription(in: lang)
            XCTAssertEqual(unknown, ShionL10n.format("problem.generic", "future_unknown_code", language: lang))
            XCTAssertFalse(unknown.contains("{") || unknown.contains("}"))

            // Verify effort localization labels (and ensure xhigh and max have distinct labels)
            for effort in [nil, "off", "minimal", "low", "medium", "high", "xhigh", "max"] {
                let label = ShionL10n.effortDisplayName(effort, in: lang)
                XCTAssertFalse(label.isEmpty)
                XCTAssertFalse(label.hasPrefix("talk.effort."))
            }
            XCTAssertNotEqual(
                ShionL10n.effortDisplayName("xhigh", in: lang),
                ShionL10n.effortDisplayName("max", in: lang),
                "xhigh and max must have distinct localized labels in \(lang)"
            )
            XCTAssertEqual(
                ShionL10n.string("talk.phase.running", language: lang),
                ShionL10n.string("sidebar.busy", language: lang),
                "Running status copy must stay unified between sidebar and answer rows in \(lang)"
            )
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
