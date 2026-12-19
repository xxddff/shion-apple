import Foundation
import Observation

/// Supported UI languages backed by `Resources/Localizable.xcstrings`.
public enum ShionLanguage: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case system = "system", zhHans = "zh-Hans", ja = "ja", en = "en"
    public var id: Self { self }
    public static let concreteCases: [ShionLanguage] = [.en, .zhHans, .ja]

    public static func parse(_ raw: String?) -> ShionLanguage? {
        guard let n = raw?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-").lowercased(), !n.isEmpty else { return nil }
        if ["system", "auto", "default"].contains(n) { return .system }
        if n.hasPrefix("zh") { return .zhHans }
        if n.hasPrefix("ja") { return .ja }
        if n.hasPrefix("en") { return .en }
        return nil
    }

    public static func detectLaunchOverride(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment) -> ShionLanguage? {
        for idx in arguments.indices {
            if arguments[idx] == "--shion-lang", idx + 1 < arguments.count, let hit = parse(arguments[idx + 1]) { return hit }
            if arguments[idx].hasPrefix("--shion-lang="), let hit = parse(String(arguments[idx].dropFirst(13))) { return hit }
        }
        return environment["SHION_LANG"].flatMap(parse)
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ShionLanguage {
        self == .system ? (preferredLanguages.lazy.compactMap(Self.parse).first { $0 != .system } ?? .en) : self
    }

    public var locale: Locale { Locale(identifier: resolved().rawValue) }
    public func compactBadgeLabel() -> String { displayName(in: resolved()) }
    public func displayName(in displayLanguage: ShionLanguage) -> String {
        switch self {
        case .system: return ShionL10n.string("language.follow_system", language: displayLanguage)
        case .zhHans: return "简体中文"
        case .ja: return "日本語"
        case .en: return "English"
        }
    }
}

private final class ShionActiveLanguageBox: @unchecked Sendable {
    static let shared = ShionActiveLanguageBox()
    private let lock = NSLock()
    private var current: ShionLanguage = {
        let gd = UserDefaults(suiteName: ShionEndpointConfig.defaultAppGroupIdentifier)
        let saved = (gd?.string(forKey: ShionLocaleManager.userDefaultsKey) ?? UserDefaults.standard.string(forKey: ShionLocaleManager.userDefaultsKey)).flatMap(ShionLanguage.parse)
        return ShionLanguage.detectLaunchOverride() ?? saved ?? .system
    }()
    func get() -> ShionLanguage { lock.withLock { current } }
    func set(_ value: ShionLanguage) { lock.withLock { current = value } }
}

@MainActor
@Observable
public final class ShionLocaleManager {
    public nonisolated static let userDefaultsKey = "org.shion.preferences.language"
    public static let shared = ShionLocaleManager()

    public var selectedLanguage: ShionLanguage {
        didSet {
            guard selectedLanguage != oldValue else { return }
            primaryDefaults?.set(selectedLanguage.rawValue, forKey: Self.userDefaultsKey)
            fallbackDefaults?.set(selectedLanguage.rawValue, forKey: Self.userDefaultsKey)
            if syncGlobal { ShionActiveLanguageBox.shared.set(selectedLanguage) }
        }
    }

    @ObservationIgnored private let primaryDefaults: UserDefaults?
    @ObservationIgnored private let fallbackDefaults: UserDefaults?
    @ObservationIgnored private let preferredProvider: @Sendable () -> [String]
    @ObservationIgnored private let syncGlobal: Bool

    public init(initialLanguage: ShionLanguage? = nil, userDefaults: UserDefaults? = nil, preferredLanguagesProvider: @escaping @Sendable () -> [String] = { Locale.preferredLanguages }, synchronizesGlobalLanguage: Bool? = nil) {
        self.preferredProvider = preferredLanguagesProvider
        self.primaryDefaults = userDefaults ?? UserDefaults(suiteName: ShionEndpointConfig.defaultAppGroupIdentifier)
        self.fallbackDefaults = userDefaults == nil ? .standard : nil
        self.syncGlobal = synchronizesGlobalLanguage ?? (userDefaults == nil)
        let persisted = userDefaults?.string(forKey: Self.userDefaultsKey).flatMap(ShionLanguage.parse)
        self.selectedLanguage = initialLanguage ?? persisted ?? (userDefaults == nil ? ShionActiveLanguageBox.shared.get() : .system)
        if syncGlobal { ShionActiveLanguageBox.shared.set(selectedLanguage) }
    }

    public var resolvedLanguage: ShionLanguage { selectedLanguage.resolved(preferredLanguages: preferredProvider()) }
    public var locale: Locale { resolvedLanguage.locale }
}

/// String Catalog helper (`String(localized:bundle:locale:)`) working across SwiftUI views, XCTest, and Notification Service Extension.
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
            guard let url, let data = try? Data(contentsOf: url),
                  let table = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String] else { return nil }
            return (lang.rawValue, table)
        })
        if !stringsMapped.isEmpty { return stringsMapped }
        if let xcURL = Bundle.module.url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Bundle.module.url(forResource: "Localizable", withExtension: "xcstrings", subdirectory: "Resources"),
           let data = try? Data(contentsOf: xcURL),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let strings = root["strings"] as? [String: [String: Any]] {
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
            if !(perLang["en"] ?? [:]).isEmpty { return perLang }
        }
        return [:]
    }()

    public static func catalog(for language: ShionLanguage) -> [String: String] {
        bundleTables[language.resolved().rawValue] ?? [:]
    }

    public static func string(_ key: String, language: ShionLanguage? = nil) -> String {
        let target = (language ?? ShionActiveLanguageBox.shared.get()).resolved()
        if let hit = bundleTables[target.rawValue]?[key], !hit.isEmpty { return hit }
        let localized = String(localized: String.LocalizationValue(key), bundle: .module, locale: target.locale)
        return localized != key ? localized : (bundleTables[ShionLanguage.en.rawValue]?[key] ?? localized)
    }

    public static func format(_ key: String, _ arguments: CustomStringConvertible..., language: ShionLanguage? = nil) -> String {
        arguments.enumerated().reduce(string(key, language: language)) { $0.replacingOccurrences(of: "{\($1.offset)}", with: $1.element.description) }
    }
}
