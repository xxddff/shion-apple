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

    private static let requiredDictationUIKeys: [String: (en: String, ja: String, zhHans: String)] = [
        "desk.dictate.start": (
            en: "Dictate",
            ja: "音声入力",
            zhHans: "听写"
        ),
        "desk.dictate.start_help": (
            en: "Dictate into your draft on this Mac (audio stays on device)",
            ja: "この Mac 上で音声を下書き文字に変換します（音声は送信されません）",
            zhHans: "在本机将语音转为草稿文字（音频不出本机）"
        ),
        "desk.dictate.stop": (
            en: "Stop Dictation",
            ja: "音声入力を停止",
            zhHans: "停止听写"
        ),
        "desk.dictate.stop_help": (
            en: "Stop dictation and keep recognized words",
            ja: "音声入力を停止し、認識した文字を残します",
            zhHans: "停止听写并保留已识别的文字"
        ),
        "desk.dictate.listening_placeholder": (
            en: "Listening — speak naturally…",
            ja: "聞き取り中…そのまま話してください",
            zhHans: "正在聆听，请直接说话…"
        ),
        "desk.dictate.preparing": (
            en: "Preparing on-device dictation…",
            ja: "この Mac の音声入力を準備しています…",
            zhHans: "正在准备本机听写…"
        ),
        "desk.dictate.finishing": (
            en: "Finishing final words…",
            ja: "最後の言葉を確定しています…",
            zhHans: "正在收尾最后几个字…"
        ),
        "desk.dictate.downloading": (
            en: "Downloading dictation files (over 1 GB, first use only)…",
            ja: "音声入力のファイルをダウンロード中（初回のみ、1 GB 以上）…",
            zhHans: "正在下载听写文件，一个多 GB，只下这一次…"
        ),
        "desk.dictate.cancel_download": (
            en: "Cancel",
            ja: "キャンセル",
            zhHans: "取消"
        )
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

        // Verify all 9 desk.dictate.* keys exist in Localizable.xcstrings with exact parity across en, ja, and zh-Hans
        XCTAssertEqual(Self.requiredDictationUIKeys.count, 9)
        for (key, expected) in Self.requiredDictationUIKeys {
            XCTAssertNotNil(
                stringsDict[key],
                "Missing required dictation UI key '\(key)' in Localizable.xcstrings"
            )
            XCTAssertEqual(ShionL10n.string(key, language: .en), expected.en, "Unexpected en value for '\(key)'")
            XCTAssertEqual(ShionL10n.string(key, language: .ja), expected.ja, "Unexpected ja value for '\(key)'")
            XCTAssertEqual(ShionL10n.string(key, language: .zhHans), expected.zhHans, "Unexpected zh-Hans value for '\(key)'")
        }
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
        // Verify all 31 M3 recording & transcript localization keys across en, ja, and zh-Hans
        let expectedRecordingAndTranscriptTranslations: [String: (en: String, ja: String, zhHans: String)] = [
            "desk.record.consent_body": (
                "Shion records from this Mac without joining your call. Please make sure others know before recording.",
                "Shion は会議に参加せずこの Mac の音声を録音します。相手の了承を得てから始めてください。",
                "Shion 不进入会议，仅在本机录制麦克风与电脑声音。涉及他人发言时，请先问过对方。"
            ),
            "desk.record.consent_cancel": ("Cancel", "キャンセル", "取消"),
            "desk.record.consent_confirm": ("Got It, Start Recording", "了解して録音を開始", "知道了，开始录"),
            "desk.record.consent_title": (
                "Ask before recording others",
                "録音の前に相手の同意を得てください",
                "开始录音前请先征得对方同意"
            ),
            "desk.record.copy_transcript": ("Copy Transcript", "全文をコピー", "复制全文"),
            "desk.record.discard": ("Discard", "破棄", "丢弃"),
            "desk.record.discard_confirm_action": ("Discard Recording", "録音を破棄", "确认丢弃"),
            "desk.record.discard_confirm_prompt": (
                "Discard this recording? It cannot be recovered.",
                "この録音を破棄しますか？元に戻せません。",
                "确定丢弃这段录音吗？丢弃后无法找回。"
            ),
            "desk.record.finish_to_draft": ("Finish into Draft", "完了して下書きへ", "录好了，放进草稿"),
            "desk.record.menu_active": ("Recording ({0})…", "録音中（{0}）…", "正在录音（{0}）…"),
            "desk.record.menu_start": ("Record Audio…", "音声を録音…", "录音…"),
            "desk.record.name_prefix": ("Recording", "録音", "录音"),
            "desk.record.no_sound": ("No sound", "音が入っていません", "没有声音"),
            "desk.record.open_settings": ("Open System Settings", "システム設定を開く", "打开系统设置"),
            "desk.record.recovered_attach": ("Add to Draft", "下書きに入れる", "放入草稿"),
            "desk.record.recovered_title": (
                "Recovered unfinished recording ({0})",
                "中断された録音を復元しました（{0}）",
                "找回上次未保存的录音（{0}）"
            ),
            "desk.record.source_computer": ("Computer Sound", "コンピュータ音声", "电脑声音"),
            "desk.record.source_mic": ("Microphone", "マイク", "麦克风"),
            "desk.record.status_recording": ("Recording", "録音中", "正在录音"),
            "talk.audio.hide_transcript": ("Hide Transcript", "文字起こしを隠す", "收起转写稿"),
            "talk.audio.read_until": ("Read through {0}", "{0} まで読み取り済み", "本次读到 {0}"),
            "talk.audio.show_transcript": ("View Transcript", "文字起こしを表示", "查看转写稿"),
            "talk.audio.side_computer": ("Computer", "コンピュータ", "电脑"),
            "talk.audio.side_mic": ("Mic", "マイク", "麦克风"),
            "talk.audio.transcript_done": ("Transcribed", "文字起こし済み", "已转写"),
            "talk.audio.transcript_empty": (
                "No speech recognized in this recording.",
                "この録音から音声は検出されませんでした。",
                "这段录音没有识别到说话内容。"
            ),
            "talk.audio.transcript_loading": ("Loading transcript…", "文字起こしを読み込み中…", "正在载入转写稿…"),
            "talk.audio.transcript_queued": ("Queued for transcription…", "文字起こし待機中…", "排队转写中…"),
            "talk.audio.transcript_retry_load": ("Retry", "再試行", "重试"),
            "talk.audio.transcript_running": ("Transcribing…", "文字起こし中…", "正在转写…"),
            "talk.audio.transcript_running_until": (
                "Transcribing ({0})…",
                "文字起こし中（{0}）…",
                "正在转写（已到 {0}）…"
            )
        ]
        XCTAssertEqual(expectedRecordingAndTranscriptTranslations.count, 31)
        for (key, expected) in expectedRecordingAndTranscriptTranslations {
            XCTAssertEqual(ShionL10n.string(key, language: .en), expected.en, "EN mismatch for \(key)")
            XCTAssertEqual(ShionL10n.string(key, language: .ja), expected.ja, "JA mismatch for \(key)")
            XCTAssertEqual(ShionL10n.string(key, language: .zhHans), expected.zhHans, "zh-Hans mismatch for \(key)")
        }
        XCTAssertEqual(ShionL10n.format("talk.audio.read_until", "01:34", language: .zhHans), "本次读到 01:34")
        XCTAssertEqual(ShionL10n.format("talk.audio.read_until", "01:34", language: .en), "Read through 01:34")
        XCTAssertEqual(ShionL10n.format("talk.audio.read_until", "01:34", language: .ja), "01:34 まで読み取り済み")
        XCTAssertEqual(
            ShionL10n.format("talk.audio.transcript_running_until", "00:40", language: .zhHans),
            "正在转写（已到 00:40）…"
        )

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
            "name": "讲义 第3回.pdf",
            "reason": "SFSpeechErrorDomain 7"
        ]

        XCTAssertEqual(DictationProblem.allCases.count, 6, "Expected all 6 DictationProblem cases to be covered")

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
            let recorderCodes = RecorderProblem.allCases.map(\.rawValue)
            XCTAssertFalse(recorderCodes.isEmpty)
            let macCodes = TakeError.Reason.allCases.map(\.rawValue) + FolderProblem.allCases.map(\.rawValue) + DictationProblem.allCases.map(\.rawValue)
                + recorderCodes
            XCTAssertTrue(Set(recorderCodes).isSubset(of: Set(macCodes)))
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
