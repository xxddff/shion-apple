import Foundation
import Observation
import ShionKit

/// Supported UI languages backed by `Sources/ShionUI/Resources/Localizable.xcstrings`.
public enum ShionLanguage: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case ja = "ja"
    case en = "en"

    public var id: Self { self }
    public static let concreteCases: [ShionLanguage] = [.en, .zhHans, .ja]

    public static func parse(_ raw: String?) -> ShionLanguage? {
        guard let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased(),
            !normalized.isEmpty
        else {
            return nil
        }
        if ["system", "auto", "default"].contains(normalized) { return .system }
        if normalized.hasPrefix("zh") { return .zhHans }
        if normalized.hasPrefix("ja") { return .ja }
        if normalized.hasPrefix("en") { return .en }
        return nil
    }

    /// Detects `--shion-lang <code|system>`, `--shion-lang=<code|system>`, or `SHION_LANG` environment override.
    public static func detectLaunchOverride(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ShionLanguage? {
        for idx in arguments.indices {
            if arguments[idx] == "--shion-lang", idx + 1 < arguments.count, let hit = parse(arguments[idx + 1]) {
                return hit
            }
            if arguments[idx].hasPrefix("--shion-lang="), let hit = parse(String(arguments[idx].dropFirst(13))) {
                return hit
            }
        }
        return environment["SHION_LANG"].flatMap(parse)
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ShionLanguage {
        if self == .system {
            return preferredLanguages.lazy.compactMap(Self.parse).first { $0 != .system } ?? .en
        }
        return self
    }

    public var locale: Locale {
        Locale(identifier: resolved().rawValue)
    }

    public func compactBadgeLabel() -> String {
        displayName(in: resolved())
    }

    public func displayName(in displayLanguage: ShionLanguage) -> String {
        switch self {
        case .system:
            return ShionL10n.string("language.follow_system", language: displayLanguage)
        case .zhHans:
            return "简体中文"
        case .ja:
            return "日本語"
        case .en:
            return "English"
        }
    }
}

private final class ShionActiveLanguageBox: @unchecked Sendable {
    static let shared = ShionActiveLanguageBox()
    private let lock = NSLock()
    private var current: ShionLanguage = {
        let saved = UserDefaults.standard
            .string(forKey: ShionLocaleManager.userDefaultsKey)
            .flatMap(ShionLanguage.parse)
        return ShionLanguage.detectLaunchOverride() ?? saved ?? .system
    }()

    func get() -> ShionLanguage {
        lock.withLock { current }
    }

    func set(_ value: ShionLanguage) {
        lock.withLock { current = value }
    }
}

@MainActor
@Observable
public final class ShionLocaleManager {
    public nonisolated static let userDefaultsKey = "org.shion.reborn.preferences.language"
    public static let shared = ShionLocaleManager()

    public var selectedLanguage: ShionLanguage {
        didSet {
            guard selectedLanguage != oldValue else { return }
            defaultsStore.set(selectedLanguage.rawValue, forKey: Self.userDefaultsKey)
            if syncGlobal {
                ShionActiveLanguageBox.shared.set(selectedLanguage)
            }
        }
    }

    @ObservationIgnored private let defaultsStore: UserDefaults
    @ObservationIgnored private let preferredProvider: @Sendable () -> [String]
    @ObservationIgnored private let syncGlobal: Bool

    public init(
        initialLanguage: ShionLanguage? = nil,
        userDefaults: UserDefaults? = nil,
        preferredLanguagesProvider: @escaping @Sendable () -> [String] = { Locale.preferredLanguages },
        synchronizesGlobalLanguage: Bool? = nil
    ) {
        self.preferredProvider = preferredLanguagesProvider
        self.defaultsStore = userDefaults ?? .standard
        self.syncGlobal = synchronizesGlobalLanguage ?? (userDefaults == nil)
        let persisted = self.defaultsStore.string(forKey: Self.userDefaultsKey).flatMap(ShionLanguage.parse)
        self.selectedLanguage = initialLanguage ?? persisted ?? (userDefaults == nil ? ShionActiveLanguageBox.shared.get() : .system)
        if syncGlobal {
            ShionActiveLanguageBox.shared.set(selectedLanguage)
        }
    }

    public var resolvedLanguage: ShionLanguage {
        selectedLanguage.resolved(preferredLanguages: preferredProvider())
    }

    public var locale: Locale {
        resolvedLanguage.locale
    }
}

/// String Catalog helper residing in `ShionUI`, parsing `.loctable`, `.strings`, or `.xcstrings` from `Bundle.module`.
public enum ShionL10n: Sendable {
    public static var resourceBundle: Bundle { .module }
    public static var currentLanguage: ShionLanguage { ShionActiveLanguageBox.shared.get().resolved() }

    private static let bundleTables: [String: [String: String]] = {
        if let url = Bundle.module.url(forResource: "Localizable", withExtension: "loctable"),
           let data = try? Data(contentsOf: url),
           let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
            let mapped = Dictionary(uniqueKeysWithValues: ShionLanguage.concreteCases.compactMap { lang in
                let alt = lang.rawValue.replacingOccurrences(of: "-", with: "_")
                return ((dict[lang.rawValue] ?? dict[alt]) as? [String: String]).map { (lang.rawValue, $0) }
            })
            if !mapped.isEmpty { return mapped }
        }

        let stringsMapped = Dictionary(uniqueKeysWithValues: ShionLanguage.concreteCases.compactMap { lang -> (String, [String: String])? in
            let url = Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: lang.rawValue)
                ?? Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: "\(lang.rawValue).lproj")
                ?? Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: "Contents/Resources/\(lang.rawValue).lproj")
            guard let url,
                  let data = try? Data(contentsOf: url),
                  let table = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String]
            else {
                return nil
            }
            return (lang.rawValue, table)
        })
        if !stringsMapped.isEmpty { return stringsMapped }

        if let xcURL = Bundle.module.url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Bundle.module.url(forResource: "Localizable", withExtension: "Resources"),
           let parsed = parseStringCatalog(at: xcURL) {
            return parsed
        }
        if let xcURL = Bundle.module.url(forResource: "Localizable", withExtension: "xcstrings", subdirectory: "Resources"),
           let parsed = parseStringCatalog(at: xcURL) {
            return parsed
        }

        return [:]
    }()

    public static func parseStringCatalog(at url: URL) -> [String: [String: String]]? {
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let strings = root["strings"] as? [String: [String: Any]]
        else {
            return nil
        }
        var perLang: [String: [String: String]] = ["en": [:], "zh-Hans": [:], "ja": [:]]
        for (key, entry) in strings {
            guard let locs = entry["localizations"] as? [String: [String: Any]] else { continue }
            for lang in ShionLanguage.concreteCases {
                if let unit = locs[lang.rawValue]?["stringUnit"] as? [String: Any],
                   let val = unit["value"] as? String {
                    perLang[lang.rawValue, default: [:]][key] = val
                }
            }
        }
        return (perLang["en"] ?? [:]).isEmpty ? nil : perLang
    }

    public static func catalog(for language: ShionLanguage) -> [String: String] {
        bundleTables[language.resolved().rawValue] ?? [:]
    }

    public static func string(_ key: String, language: ShionLanguage? = nil) -> String {
        let target = (language ?? ShionActiveLanguageBox.shared.get()).resolved()
        if let hit = bundleTables[target.rawValue]?[key], !hit.isEmpty {
            return hit
        }
        let localized = String(localized: String.LocalizationValue(key), bundle: .module, locale: target.locale)
        return localized != key ? localized : (bundleTables[ShionLanguage.en.rawValue]?[key] ?? localized)
    }

    public static func format(_ key: String, _ arguments: CustomStringConvertible..., language: ShionLanguage? = nil) -> String {
        arguments.enumerated().reduce(string(key, language: language)) { partial, pair in
            partial.replacingOccurrences(of: "{\(pair.offset)}", with: pair.element.description)
        }
    }

    public static func effortDisplayName(_ effort: String?, in language: ShionLanguage) -> String {
        guard let raw = effort?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return string("talk.effort.default", language: language)
        }
        switch raw.lowercased() {
        case "off", "none":
            return string("talk.effort.off", language: language)
        case "minimal":
            return string("talk.effort.minimal", language: language)
        case "low":
            return string("talk.effort.low", language: language)
        case "medium":
            return string("talk.effort.medium", language: language)
        case "high":
            return string("talk.effort.high", language: language)
        case "xhigh":
            return string("talk.effort.xhigh", language: language)
        case "max":
            return string("talk.effort.max", language: language)
        default:
            return raw
        }
    }
}

// MARK: - Link & Problem Localization Helpers

extension Problem {
    /// 每种原因一句，写在 `problem.<code>` 里，`{名字}` 换成 `params` 里的值（有模型目录时把 `modelId` 换成模型名字，缺参数时不把 `{名字}` 原样露出来）。没写过的给一句通用的。
    public func localizedDescription(in language: ShionLanguage, models: [Model] = []) -> String {
        let key = "problem." + code
        let text = ShionL10n.string(key, language: language)
        guard text != key else { return ShionL10n.format("problem.generic", code, language: language) }

        var resolvedParams = params
        if let rawModelID = resolvedParams["modelId"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawModelID.isEmpty {
            if let matched = models.first(where: { $0.id == rawModelID }),
               !matched.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolvedParams["modelId"] = matched.name
            }
        } else if text.contains("{modelId}") {
            resolvedParams["modelId"] = ShionL10n.string("problem.fallback.model", language: language)
        }

        if (resolvedParams["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           text.contains("{name}") {
            resolvedParams["name"] = ShionL10n.string("problem.fallback.file", language: language)
        }

        var output = resolvedParams.reduce(text) {
            $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value)
        }

        if output.contains("{") {
            output = output
                .replacingOccurrences(of: "（\\{[A-Za-z0-9_]+\\}）", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\s*\\(\\{[A-Za-z0-9_]+\\}\\)", with: "", options: .regularExpression)
                .replacingOccurrences(of: "「\\{[A-Za-z0-9_]+\\}」", with: "", options: .regularExpression)
                .replacingOccurrences(of: "“\\{[A-Za-z0-9_]+\\}”", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\{[A-Za-z0-9_]+\\}", with: "", options: .regularExpression)
        }
        return output
    }
}

extension LinkState {
    /// Wake & network-switch reconnect grace window (`Values.swift`: suppress offline chrome during the first ~2s).
    public static let offlineGraceInterval: TimeInterval = 2.0

    public func isWithinOfflineGrace(
        at now: Date = .now,
        graceInterval: TimeInterval = Self.offlineGraceInterval
    ) -> Bool {
        guard case .offline(let since, _) = self else { return false }
        let elapsed = now.timeIntervalSince(since)
        return elapsed >= -0.25 && elapsed < graceInterval
    }

    public func remainingOfflineGrace(
        at now: Date = .now,
        graceInterval: TimeInterval = Self.offlineGraceInterval
    ) -> TimeInterval? {
        guard case .offline(let since, _) = self else { return nil }
        let remaining = graceInterval - max(0, now.timeIntervalSince(since))
        return remaining > 0 ? remaining : nil
    }

    /// Smooths brief (<2s) `.offline` drops during wake or network switches:
    /// returns `.online` when this pairing session has already connected at least once (`hasConnectedOnce == true`),
    /// or `.connecting` during cold-launch initial attempts (`hasConnectedOnce == false`) so an unreachable server
    /// never falsely displays "Connected". Returns `self` once the grace window has elapsed.
    public func effectiveState(
        at now: Date = .now,
        graceInterval: TimeInterval = Self.offlineGraceInterval,
        hasConnectedOnce: Bool = false
    ) -> LinkState {
        guard isWithinOfflineGrace(at: now, graceInterval: graceInterval) else {
            return self
        }
        return hasConnectedOnce ? .online : .connecting
    }

    public func shortTitle(in language: ShionLanguage) -> String {
        switch self {
        case .unpaired:
            return ShionL10n.string("link.short.unpaired", language: language)
        case .connecting:
            return ShionL10n.string("link.short.connecting", language: language)
        case .online:
            return ShionL10n.string("link.short.online", language: language)
        case .offline:
            return ShionL10n.string("link.short.offline", language: language)
        case .needsUpdate:
            return ShionL10n.string("link.short.needs_update", language: language)
        }
    }

    public func detailDescription(serverAddress: URL?, in language: ShionLanguage) -> String {
        switch self {
        case .unpaired(let problem):
            if let problem { return problem.localizedDescription(in: language) }
            return ShionL10n.string("link.detail.unpaired", language: language)
        case .connecting:
            return ShionL10n.string("link.detail.connecting", language: language)
        case .online:
            if let host = serverAddress?.host(), !host.isEmpty {
                return ShionL10n.format("link.detail.online", host, language: language)
            }
            return ShionL10n.string("link.detail.online_default", language: language)
        case .offline(_, let problem):
            return problem.localizedDescription(in: language)
        case .needsUpdate:
            return ShionL10n.string("link.detail.needs_update", language: language)
        }
    }
}
