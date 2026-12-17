import Foundation
import Observation

/// Supported UI language preferences for Shion across macOS, iOS, iPadOS, and App Extensions.
public enum ShionLanguage: String, Codable, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case ja = "ja"
    case en = "en"

    public var id: Self { self }

    /// Concrete localization bundle codes (excluding `.system`).
    public static let concreteCases: [ShionLanguage] = [.en, .zhHans, .ja]

    /// Parses flexible BCP-47 / POSIX / CLI language identifiers (`zh-Hans`, `zh_CN`, `zh`, `ja-JP`, `en-US`, `system`).
    public static func parse(_ raw: String?) -> ShionLanguage? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let normalized = trimmed
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()

        if normalized == "system" || normalized == "auto" || normalized == "default" {
            return .system
        }
        if normalized.hasPrefix("zh") {
            return .zhHans
        }
        if normalized.hasPrefix("ja") {
            return .ja
        }
        if normalized.hasPrefix("en") {
            return .en
        }
        return nil
    }

    /// Detects an explicit launch language override from `--shion-lang <code>`, `--shion-lang=<code>`, or `SHION_LANG`.
    public static func detectLaunchOverride(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ShionLanguage? {
        for index in arguments.indices {
            let arg = arguments[index]
            if arg == "--shion-lang", index + 1 < arguments.count {
                if let parsed = parse(arguments[index + 1]) {
                    return parsed
                }
            } else if arg.hasPrefix("--shion-lang=") {
                let value = String(arg.dropFirst("--shion-lang=".count))
                if let parsed = parse(value) {
                    return parsed
                }
            }
        }
        if let envLang = environment["SHION_LANG"], let parsed = parse(envLang) {
            return parsed
        }
        return nil
    }

    /// Resolves `.system` against ordered system `preferredLanguages` (`zh*` -> `.zhHans`, `ja*` -> `.ja`, otherwise `.en`).
    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ShionLanguage {
        switch self {
        case .zhHans, .ja, .en:
            return self
        case .system:
            return Self.resolveSystemLanguage(preferredLanguages: preferredLanguages)
        }
    }

    /// Determines the best concrete language (`zh-Hans`, `ja`, or `en`) from Apple's ordered `Locale.preferredLanguages`.
    public static func resolveSystemLanguage(
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ShionLanguage {
        for identifier in preferredLanguages {
            let normalized = identifier
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_", with: "-")
                .lowercased()
            if normalized.hasPrefix("zh") {
                return .zhHans
            }
            if normalized.hasPrefix("ja") {
                return .ja
            }
            if normalized.hasPrefix("en") {
                return .en
            }
        }
        return .en
    }

    /// Canonical `.lproj` directory / BCP-47 identifier (`"en"`, `"zh-Hans"`, or `"ja"`).
    public var bundleCode: String {
        resolved().rawValue
    }

    /// `Foundation.Locale` matching the resolved concrete language for CJK glyph shaping and formatting.
    public var locale: Locale {
        Locale(identifier: bundleCode)
    }

    /// Native endonym for concrete languages, or localized `"Follow System"` label in `displayLanguage`.
    public func displayName(
        in displayLanguage: ShionLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        switch self {
        case .system:
            return ShionL10n.string("language.follow_system", language: displayLanguage, preferredLanguages: preferredLanguages)
        case .zhHans:
            return "简体中文"
        case .ja:
            return "日本語"
        case .en:
            return "English"
        }
    }

    /// Compact badge label for toolbar language indicator pills.
    public func compactBadgeLabel(
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        switch resolved(preferredLanguages: preferredLanguages) {
        case .zhHans:
            return "简体中文"
        case .ja:
            return "日本語"
        case .en, .system:
            return "English"
        }
    }
}

/// Thread-safe active language box synchronizing `@MainActor` `ShionLocaleManager` with nonisolated extension callers.
private final class ShionActiveLanguageBox: @unchecked Sendable {
    static let shared = ShionActiveLanguageBox()

    private let lock = NSLock()
    private var cachedSelection: ShionLanguage

    private init() {
        if let launchOverride = ShionLanguage.detectLaunchOverride() {
            self.cachedSelection = launchOverride
        } else {
            self.cachedSelection = Self.readPersistedSelection() ?? .system
        }
    }

    func selection() -> ShionLanguage {
        lock.lock()
        defer { lock.unlock() }
        return cachedSelection
    }

    func update(_ language: ShionLanguage) {
        lock.lock()
        cachedSelection = language
        lock.unlock()
    }

    static func readPersistedSelection(
        primaryDefaults: UserDefaults? = UserDefaults(suiteName: ShionEndpointConfig.defaultAppGroupIdentifier),
        fallbackDefaults: UserDefaults = .standard
    ) -> ShionLanguage? {
        if let raw = primaryDefaults?.string(forKey: ShionLocaleManager.userDefaultsKey),
           let parsed = ShionLanguage.parse(raw) {
            return parsed
        }
        if let raw = fallbackDefaults.string(forKey: ShionLocaleManager.userDefaultsKey),
           let parsed = ShionLanguage.parse(raw) {
            return parsed
        }
        return nil
    }
}

/// Observable `@MainActor` localization controller persisted in `UserDefaults` (shared App Group suite when available)
/// enabling zero-restart live in-app UI language switching across SwiftUI scenes.
@MainActor
@Observable
public final class ShionLocaleManager {
    public nonisolated static let userDefaultsKey = "org.shion.preferences.language"

    /// Process-wide shared locale manager driving main apps and panels.
    public static let shared = ShionLocaleManager()

    /// User-selected language preference (`.system`, `.zhHans`, `.ja`, or `.en`).
    public var selectedLanguage: ShionLanguage {
        didSet {
            if selectedLanguage != oldValue {
                persistSelection(selectedLanguage)
                if synchronizesGlobalLanguage {
                    ShionActiveLanguageBox.shared.update(selectedLanguage)
                }
            }
        }
    }

    @ObservationIgnored private let primaryDefaults: UserDefaults?
    @ObservationIgnored private let fallbackDefaults: UserDefaults?
    @ObservationIgnored private let preferredLanguagesProvider: @Sendable () -> [String]
    @ObservationIgnored private let synchronizesGlobalLanguage: Bool

    public init(
        initialLanguage: ShionLanguage? = nil,
        userDefaults: UserDefaults? = nil,
        preferredLanguagesProvider: @escaping @Sendable () -> [String] = { Locale.preferredLanguages },
        synchronizesGlobalLanguage: Bool? = nil
    ) {
        self.preferredLanguagesProvider = preferredLanguagesProvider

        if let userDefaults {
            self.primaryDefaults = userDefaults
            self.fallbackDefaults = nil
            self.synchronizesGlobalLanguage = synchronizesGlobalLanguage ?? false
            let persisted = userDefaults.string(forKey: Self.userDefaultsKey).flatMap(ShionLanguage.parse)
            self.selectedLanguage = initialLanguage ?? persisted ?? .system
        } else {
            let appGroupDefaults = UserDefaults(suiteName: ShionEndpointConfig.defaultAppGroupIdentifier)
            self.primaryDefaults = appGroupDefaults
            self.fallbackDefaults = .standard
            self.synchronizesGlobalLanguage = synchronizesGlobalLanguage ?? true

            if let initialLanguage {
                self.selectedLanguage = initialLanguage
            } else if let launchOverride = ShionLanguage.detectLaunchOverride() {
                self.selectedLanguage = launchOverride
            } else {
                self.selectedLanguage = ShionActiveLanguageBox.readPersistedSelection(
                    primaryDefaults: appGroupDefaults,
                    fallbackDefaults: .standard
                ) ?? .system
            }
        }

        if self.synchronizesGlobalLanguage {
            ShionActiveLanguageBox.shared.update(self.selectedLanguage)
        }
    }

    /// Resolved concrete UI language (`.zhHans`, `.ja`, or `.en`) accounting for `.system` locale detection.
    public var resolvedLanguage: ShionLanguage {
        selectedLanguage.resolved(preferredLanguages: preferredLanguagesProvider())
    }

    /// Resolved `Foundation.Locale` for SwiftUI `.environment(\.locale, ...)` injection.
    public var locale: Locale {
        resolvedLanguage.locale
    }

    private func persistSelection(_ language: ShionLanguage) {
        primaryDefaults?.set(language.rawValue, forKey: Self.userDefaultsKey)
        fallbackDefaults?.set(language.rawValue, forKey: Self.userDefaultsKey)
    }
}

/// Zero-crash, `Sendable` localization catalog loader backed by standard `.lproj/Localizable.strings` resources in `ShionKit`.
public enum ShionL10n: Sendable {
    /// Underlying SwiftPM / Xcode resource bundle containing `en.lproj`, `zh-Hans.lproj`, and `ja.lproj`.
    public static var resourceBundle: Bundle {
        Bundle.module
    }

    /// Preloaded immutable catalogs keyed by canonical `bundleCode` (`"en"`, `"zh-Hans"`, `"ja"`).
    private static let preloadedCatalogs: [String: [String: String]] = {
        var result: [String: [String: String]] = [:]
        for lang in ShionLanguage.concreteCases {
            result[lang.rawValue] = loadCatalogFromBundle(code: lang.rawValue, in: Bundle.module)
        }
        return result
    }()

    /// Current resolved concrete language safe to query from any actor or background app extension.
    public static var currentLanguage: ShionLanguage {
        ShionActiveLanguageBox.shared.selection().resolved()
    }

    /// Returns the parsed `[key: localizedValue]` dictionary for a concrete language (`en`, `zh-Hans`, or `ja`).
    public static func catalog(for language: ShionLanguage) -> [String: String] {
        let code = language.resolved().rawValue
        return preloadedCatalogs[code] ?? [:]
    }

    /// Looks up a localized string for `key` in `language` (falling back to English, then `key` itself — never crashes).
    public static func string(
        _ key: String,
        language: ShionLanguage? = nil,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        let target = (language ?? ShionActiveLanguageBox.shared.selection())
            .resolved(preferredLanguages: preferredLanguages)
        if let hit = preloadedCatalogs[target.rawValue]?[key], !hit.isEmpty {
            return hit
        }
        if let englishFallback = preloadedCatalogs[ShionLanguage.en.rawValue]?[key], !englishFallback.isEmpty {
            return englishFallback
        }
        return key
    }

    /// Memory-safe positional `{0}`, `{1}`, `{2}` formatter over localized `Localizable.strings` templates (zero `va_list` crash risk).
    public static func format(
        _ key: String,
        _ arguments: CustomStringConvertible...,
        language: ShionLanguage? = nil,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        var output = string(key, language: language, preferredLanguages: preferredLanguages)
        for (index, argument) in arguments.enumerated() {
            output = output.replacingOccurrences(of: "{\(index)}", with: argument.description)
        }
        return output
    }

    private static func loadCatalogFromBundle(code: String, in bundle: Bundle) -> [String: String] {
        let stringsURL: URL? = {
            if let lprojURL = locateLprojDirectory(code: code, in: bundle) {
                return lprojURL.appendingPathComponent("Localizable.strings")
            }
            return bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: code)
        }()
        guard let stringsURL else {
            return [:]
        }
        if let data = try? Data(contentsOf: stringsURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: String] {
            return dict
        }
        if let nsDict = NSDictionary(contentsOf: stringsURL) as? [String: String] {
            return nsDict
        }
        return [:]
    }

    private static func locateLprojDirectory(code: String, in bundle: Bundle) -> URL? {
        let candidates = [
            code,
            code.lowercased(),
            code.replacingOccurrences(of: "-", with: "_")
        ]
        for candidate in candidates {
            if let direct = bundle.url(forResource: candidate, withExtension: "lproj") {
                return direct
            }
        }
        if let allLprojs = bundle.urls(forResourcesWithExtension: "lproj", subdirectory: nil) {
            let normalizedTarget = code.replacingOccurrences(of: "_", with: "-").lowercased()
            for url in allLprojs {
                let name = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: "_", with: "-")
                    .lowercased()
                if name == normalizedTarget {
                    return url
                }
            }
        }
        return nil
    }
}
