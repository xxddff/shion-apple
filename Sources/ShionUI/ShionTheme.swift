import Foundation
import SwiftUI
import ShionKit

// MARK: - Reborn Desk Style Variants (Issue #2 Visual Comparison)

/// Historical classic editorial desktop variants supported by the Reborn canvas:
/// - `cardedWarmGradient`: 2024.10–2025.03 style — subtle warm linen gradient backdrop,
///   assistant reply inside a soft `#FFFDF9` / `#23201D` card with `1pt` hairline, user prompt in warm rounded pill.
/// - `flatEditorialPaper`: post-2025.03 style — flat warm linen paper (`#FBF7F0` / `#191715`),
///   assistant reply unboxed directly on the paper, user prompt in warm rounded pill.
public enum RebornDeskStyle: String, CaseIterable, Identifiable, Sendable, Equatable {
    case cardedWarmGradient
    case flatEditorialPaper

    public var id: Self { self }

    public static func parse(_ raw: String?) -> RebornDeskStyle? {
        guard let normalized = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !normalized.isEmpty
        else {
            return nil
        }
        switch normalized {
        case "carded", "card", "gradient", "cardedwarmgradient", "carded-warm-gradient":
            return .cardedWarmGradient
        case "flat", "paper", "flateditorialpaper", "flat-editorial-paper":
            return .flatEditorialPaper
        default:
            return nil
        }
    }

    /// Detects `--shion-desk-style <flat|carded>`, `--shion-desk-style=<flat|carded>`, or `SHION_DESK_STYLE`.
    public static func detectLaunchOverride(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> RebornDeskStyle? {
        for idx in arguments.indices {
            if arguments[idx] == "--shion-desk-style", idx + 1 < arguments.count, let hit = parse(arguments[idx + 1]) {
                return hit
            }
            if arguments[idx].hasPrefix("--shion-desk-style="), let hit = parse(String(arguments[idx].dropFirst(19))) {
                return hit
            }
        }
        return environment["SHION_DESK_STYLE"].flatMap(parse)
    }
}

// MARK: - Exact sRGB Color Triple & WCAG 2.1 Contrast Calculation

/// Exact sRGB `[0, 1]` color components with WCAG 2.1 relative luminance and contrast ratio math.
public struct RebornRGB: Sendable, Equatable {
    public let hexValue: UInt32
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(hex: UInt32) {
        self.hexValue = hex
        self.red = Double((hex >> 16) & 0xFF) / 255.0
        self.green = Double((hex >> 8) & 0xFF) / 255.0
        self.blue = Double(hex & 0xFF) / 255.0
    }

    public func color(opacity: Double = 1.0) -> Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }

    /// WCAG 2.1 linearized relative luminance.
    public var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.04045 ? (channel / 12.92) : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    /// WCAG 2.1 contrast ratio (`1.0 ... 21.0`) between `self` and `other`.
    public func contrastRatio(against other: RebornRGB) -> Double {
        let l1 = max(self.relativeLuminance, other.relativeLuminance)
        let l2 = min(self.relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

// MARK: - Original Shion Warm Linen-Paper & Russet Ink Palette

/// Shion's original warm linen-paper & high-contrast russet ink palette.
///
/// Design & HIG rules:
/// - **Detail / Conversation Canvas**: Matte warm linen paper (`#FBF7F0` light / `#191715` dark),
///   or subtle warm gradient (`#FCF9F3 -> #F6F1E7` light / `#1D1A17 -> #161412` dark) for `cardedWarmGradient`.
/// - **System Sidebar & Toolbar**: Live macOS windows use `NavigationSplitView` so macOS 26/27 renders
///   genuine system sidebar and toolbar material without painting custom opaque backgrounds over window chrome.
/// - **WCAG AA Contrast**: `inkPrimary` (>13:1), `inkSecondary` (>6.2:1), and `accent` (>=5.3:1) all exceed
///   WCAG AA 4.5:1 against `paper` in both Light and Dark appearances.
public struct RebornPalette: Sendable, Equatable {
    public let colorScheme: ColorScheme
    public let contrast: ColorSchemeContrast

    public init(_ colorScheme: ColorScheme, contrast: ColorSchemeContrast = .standard) {
        self.colorScheme = colorScheme
        self.contrast = contrast
    }

    private func pick(_ lightHex: UInt32, _ darkHex: UInt32) -> RebornRGB {
        RebornRGB(hex: colorScheme == .dark ? darkHex : lightHex)
    }

    // Exact RGB tokens (inspected by WCAG contrast tests and UI rendering)
    public var paperRGB: RebornRGB { pick(0xFBF7F0, 0x191715) }
    public var paperGradientTopRGB: RebornRGB { pick(0xFCF9F3, 0x1D1A17) }
    public var paperGradientBottomRGB: RebornRGB { pick(0xF6F1E7, 0x161412) }
    public var composerCardRGB: RebornRGB { pick(0xFFFDF9, 0x23201D) }
    public var userBubbleRGB: RebornRGB { pick(0xEFE9DE, 0x2A2622) }
    public var codeBlockRGB: RebornRGB { pick(0xF4EFE5, 0x211E1B) }
    public var inkPrimaryRGB: RebornRGB { pick(0x1D1B18, 0xF3EFE8) }
    public var inkSecondaryRGB: RebornRGB {
        contrast == .increased ? pick(0x45413A, 0xC8C2B8) : pick(0x5E5950, 0xABA59B)
    }
    public var accentRGB: RebornRGB {
        contrast == .increased ? pick(0x8E3B1E, 0xF0A489) : pick(0xA34828, 0xE89578)
    }
    public var hairlineRGB: RebornRGB {
        contrast == .increased ? pick(0xBEB6A8, 0x575149) : pick(0xE3DDD2, 0x34302B)
    }

    /// Main reading & empty-desk linen-paper canvas (`#FBF7F0` light / `#191715` dark).
    public var paper: Color { paperRGB.color() }
    public var paperGradientTop: Color { paperGradientTopRGB.color() }
    public var paperGradientBottom: Color { paperGradientBottomRGB.color() }

    /// Elevated composer card & Variant-A assistant reply card (`#FFFDF9` light / `#23201D` dark).
    public var composerCard: Color { composerCardRGB.color() }

    /// Composer & card `1pt` hairline (`#E3DDD2` light / `#34302B` dark; strengthened under `.increased` contrast).
    public var composerHairline: Color { hairlineRGB.color() }

    /// User prompt & starter chip pill surface (`#EFE9DE` light / `#2A2622` dark).
    public var userBubble: Color { userBubbleRGB.color() }

    /// Warm tinted surface for fenced code blocks & inert fallback notes (`#F4EFE5` light / `#211E1B` dark).
    public var codeBlock: Color { codeBlockRGB.color() }

    /// Primary editorial ink (`#1D1B18` light / `#F3EFE8` dark, >13:1 contrast).
    public var inkPrimary: Color { inkPrimaryRGB.color() }

    /// Secondary calm ink (`#5E5950` light / `#ABA59B` dark, >6.2:1 contrast).
    public var inkSecondary: Color { inkSecondaryRGB.color() }

    /// Quiet placeholder & metadata ink (still readable without competing with primary prose).
    public var inkMuted: Color {
        contrast == .increased
            ? inkSecondary
            : pick(0x756F65, 0x8F897F).color()
    }

    /// High-contrast Shion russet accent (`#A34828` light >=5.3:1 / `#E89578` dark >=6.2:1).
    public var accent: Color { accentRGB.color() }

    /// Soft petal highlight paired with `accent` inside `ShionMark`.
    public var accentSoft: Color { pick(0xC96E4B, 0xF2B29B).color() }

    /// Foreground ink drawn over solid `accent` fills (e.g. send button glyph).
    public var onAccent: Color {
        colorScheme == .dark ? RebornRGB(hex: 0x191715).color() : Color.white
    }

    /// Subtle structural divider hairline (`#E3DDD2` light / `#34302B` dark).
    public var hairline: Color { hairlineRGB.color() }

    /// Crisp opaque fallback fill for floating chrome when `accessibilityReduceTransparency` is active.
    public var opaqueFloatingChromeFill: Color { composerCard }

    /// Crisp border for opaque floating chrome fallbacks.
    public var opaqueFloatingChromeBorder: Color { hairline }

    /// Subtle warm elevation shadow beneath cards.
    public var composerShadow: Color {
        colorScheme == .dark
            ? Color(.sRGB, red: 0.0, green: 0.0, blue: 0.0, opacity: 0.32)
            : Color(.sRGB, red: 0.14, green: 0.12, blue: 0.09, opacity: 0.065)
    }
}

// MARK: - ShionTheme Typography, F6 External Image Scrubbing & Surface Helpers

public enum ShionTheme {
    public static func palette(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> RebornPalette {
        RebornPalette(scheme, contrast: contrast)
    }

    public static func windowBackground(for scheme: ColorScheme) -> Color {
        RebornPalette(scheme).paper
    }

    public static func elevatedCardFill(for scheme: ColorScheme) -> Color {
        RebornPalette(scheme).composerCard
    }

    /// Exact sRGB components for `paper` (`#FBF7F0` light / `#191715` dark).
    public static func paperRGB(for scheme: ColorScheme) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let rgb = RebornPalette(scheme).paperRGB
        return (CGFloat(rgb.red), CGFloat(rgb.green), CGFloat(rgb.blue))
    }

    /// Explicit CJK & Latin system editorial serif font selection:
    /// - `.zhHans`: `Songti SC`
    /// - `.ja`: `Hiragino Mincho ProN`
    /// - `.en` / `.system`: `.system(..., design: .serif)` (`New York`)
    public static func editorialSerifFontName(for language: ShionLanguage) -> String? {
        switch language.resolved() {
        case .zhHans:
            return "Songti SC"
        case .ja:
            return "Hiragino Mincho ProN"
        case .en, .system:
            return nil
        }
    }

    public static func editorialSerifFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        language: ShionLanguage
    ) -> Font {
        if let family = editorialSerifFontName(for: language) {
            return .custom(family, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .serif)
    }

    /// Comfortable editorial line spacing (~6pt / ~1.6x for CJK body prose, scaled proportionally for headings).
    public static func editorialLineSpacing(for size: CGFloat, language: ShionLanguage) -> CGFloat {
        switch language.resolved() {
        case .zhHans, .ja:
            return max(6.0, round(size * 0.36))
        case .en, .system:
            return max(5.0, round(size * 0.28))
        }
    }

    /// Enforces checklist `F6`: never automatically load external image URLs embedded in Markdown prose (`![alt](url)`
    /// or reference-style `![alt][ref]`), replacing them with an inert plain-text marker before parsing.
    public static func scrubExternalMarkdownImages(_ raw: String, language: ShionLanguage = .zhHans) -> String {
        guard raw.contains("![") else { return raw }
        let inlinePattern = #"!\[([^\]]*)\]\((?:[^()\s]|\([^\s()]*\))+(?:\s+"[^"]*")?\)"#
        let refPattern = #"!\[([^\]]*)\]\[[^\]]*\]"#
        var current = raw

        for pattern in [inlinePattern, refPattern] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: current, range: NSRange(current.startIndex..<current.endIndex, in: current)).reversed()
            for match in matches {
                guard let fullRange = Range(match.range, in: current) else { continue }
                let altText: String
                if match.numberOfRanges > 1, let altRange = Range(match.range(at: 1), in: current) {
                    altText = String(current[altRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    altText = ""
                }
                let replacement = altText.isEmpty
                    ? ShionL10n.string("markdown.external_image_blocked", language: language)
                    : ShionL10n.format("markdown.external_image_blocked_named", altText, language: language)
                current.replaceSubrange(fullRange, with: replacement)
            }
        }
        return current
    }

    public static func inlineMarkdownAttributedString(_ raw: String, language: ShionLanguage = .zhHans) -> AttributedString {
        let scrubbed = scrubExternalMarkdownImages(raw, language: language)
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if var parsed = try? AttributedString(markdown: scrubbed, options: opts) {
            // Strip any residual imageURL presentation intents defensively (F6).
            for run in parsed.runs where run.imageURL != nil {
                parsed[run.range].imageURL = nil
            }
            return parsed
        }
        return AttributedString(scrubbed)
    }

    public static func inlineMarkdownText(_ raw: String, language: ShionLanguage = .zhHans) -> Text {
        Text(inlineMarkdownAttributedString(raw, language: language))
    }
}

// MARK: - Environment Keys & Locale Scope

private struct ShionLanguageKey: EnvironmentKey {
    static let defaultValue: ShionLanguage = .system
}

private struct ShionLanguageOverrideKey: EnvironmentKey {
    static let defaultValue: ShionLanguage? = nil
}

private struct ShionDeskStyleKey: EnvironmentKey {
    static let defaultValue: RebornDeskStyle = .flatEditorialPaper
}

private struct ShionQuickAskShortcutConflictKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    public var shionLanguage: ShionLanguage {
        get { self[ShionLanguageKey.self] }
        set { self[ShionLanguageKey.self] = newValue }
    }

    public var shionLanguageOverride: ShionLanguage? {
        get { self[ShionLanguageOverrideKey.self] }
        set { self[ShionLanguageOverrideKey.self] = newValue }
    }

    public var shionDeskStyle: RebornDeskStyle {
        get { self[ShionDeskStyleKey.self] }
        set { self[ShionDeskStyleKey.self] = newValue }
    }

    public var shionQuickAskShortcutConflict: Bool {
        get { self[ShionQuickAskShortcutConflictKey.self] }
        set { self[ShionQuickAskShortcutConflictKey.self] = newValue }
    }
}

private struct ShionLocaleScopeModifier: ViewModifier {
    let localeManager: ShionLocaleManager
    @Environment(\.shionLanguageOverride) private var overrideLang

    func body(content: Content) -> some View {
        let effective = (overrideLang ?? localeManager.resolvedLanguage).resolved()
        content
            .environment(\.shionLanguage, effective)
            .environment(\.locale, effective.locale)
    }
}

extension View {
    @MainActor
    public func shionLocaleScope(_ localeManager: ShionLocaleManager = .shared) -> some View {
        modifier(ShionLocaleScopeModifier(localeManager: localeManager))
    }

    /// Applies language-aware editorial serif font (`Songti SC` / `Hiragino Mincho ProN` / `New York`) and comfortable line spacing.
    public func shionEditorialSerif(
        size: CGFloat,
        weight: Font.Weight = .regular,
        language: ShionLanguage
    ) -> some View {
        self
            .font(ShionTheme.editorialSerifFont(size: size, weight: weight, language: language))
            .lineSpacing(ShionTheme.editorialLineSpacing(for: size, language: language))
    }
}

// MARK: - ShionMark (Refined 7-Petal Emblem)

/// Refined 7-petal Shion aster emblem harmonized with Shion's original russet accent and warm gold stamen.
public struct ShionMark: View {
    public var size: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(size: CGFloat = 24) {
        self.size = size
    }

    public var body: some View {
        let p = RebornPalette(colorScheme, contrast: contrast)
        Canvas { context, bounds in
            context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
            context.scaleBy(x: bounds.width / 44, y: bounds.height / 44)

            var petal = Path()
            petal.move(to: CGPoint(x: 0, y: -2.2))
            petal.addCurve(
                to: CGPoint(x: 0, y: -19.8),
                control1: CGPoint(x: -7.4, y: -5.0),
                control2: CGPoint(x: -8.0, y: -14.2)
            )
            petal.addCurve(
                to: CGPoint(x: 0, y: -2.2),
                control1: CGPoint(x: 8.0, y: -14.2),
                control2: CGPoint(x: 7.4, y: -5.0)
            )

            for _ in 0..<7 {
                context.fill(
                    petal,
                    with: .linearGradient(
                        Gradient(colors: [p.accent, p.accentSoft]),
                        startPoint: CGPoint(x: 0, y: -2.0),
                        endPoint: CGPoint(x: 0, y: -19.8)
                    )
                )
                context.rotate(by: .degrees(360.0 / 7.0))
            }

            let stamenRect = CGRect(x: -3.5, y: -3.5, width: 7.0, height: 7.0)
            let stamenColor = colorScheme == .dark
                ? Color(.sRGB, red: 0.96, green: 0.85, blue: 0.64, opacity: 1.0)
                : Color(.sRGB, red: 0.97, green: 0.86, blue: 0.62, opacity: 1.0)
            context.fill(Path(ellipseIn: stamenRect), with: .color(stamenColor))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Floating Liquid Glass Chrome Modifiers (Concentric + Reduce-Transparency Safe)

private struct ShionFloatingGlassPillModifier: ViewModifier {
    let isActive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        let p = RebornPalette(colorScheme, contrast: contrast)
        if reduceTransparency {
            content
                .background(
                    isActive ? p.accent.opacity(0.16) : p.opaqueFloatingChromeFill,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        isActive ? p.accent : p.opaqueFloatingChromeBorder,
                        lineWidth: contrast == .increased ? 1.5 : 1
                    )
                )
                .shadow(color: p.composerShadow, radius: 5, x: 0, y: 2)
        } else if isActive {
            content.glassEffect(.regular.tint(p.accent), in: .capsule)
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}

private struct ShionFloatingGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        let p = RebornPalette(colorScheme, contrast: contrast)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(p.opaqueFloatingChromeFill, in: shape)
                .overlay(
                    shape.strokeBorder(p.opaqueFloatingChromeBorder, lineWidth: contrast == .increased ? 1.5 : 1)
                )
                .shadow(color: p.composerShadow, radius: 10, x: 0, y: 4)
        } else {
            content
                .glassEffect(.regular, in: shape)
        }
    }
}

/// Groups adjacent floating Liquid Glass controls inside a single `GlassEffectContainer` in live mode
/// (avoiding glass-on-glass stacking while honoring `accessibilityReduceTransparency`).
public struct ShionFloatingGlassGroup<Content: View>: View {
    public var spacing: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder private let content: () -> Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if reduceTransparency {
            content()
        } else {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        }
    }
}

extension View {
    /// Applies macOS 26+ Liquid Glass capsule chrome strictly for floating control pills,
    /// falling back to an opaque warm linen card surface when `accessibilityReduceTransparency` is active.
    public func shionFloatingGlassPill(isActive: Bool = false) -> some View {
        modifier(ShionFloatingGlassPillModifier(isActive: isActive))
    }

    /// Applies macOS 26+ Liquid Glass card chrome strictly for floating chrome,
    /// falling back to an opaque warm linen card surface when `accessibilityReduceTransparency` is active.
    public func shionFloatingGlassCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(ShionFloatingGlassCardModifier(cornerRadius: cornerRadius))
    }

    public func shionTechnicalFieldStyle() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled(true)
        #else
        self.autocorrectionDisabled(true)
        #endif
    }
}

// MARK: - Quiet Hover Button Style

public struct RebornQuietButtonStyle: ButtonStyle {
    public var selected: Bool
    public var cornerRadius: CGFloat
    public var horizontalPadding: CGFloat
    public var verticalPadding: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(
        selected: Bool = false,
        cornerRadius: CGFloat = 9,
        horizontalPadding: CGFloat = 8,
        verticalPadding: CGFloat = 6
    ) {
        self.selected = selected
        self.cornerRadius = cornerRadius
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        QuietButtonLabel(
            configuration: configuration,
            selected: selected,
            cornerRadius: cornerRadius,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            palette: RebornPalette(colorScheme, contrast: contrast)
        )
    }

    private struct QuietButtonLabel: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let cornerRadius: CGFloat
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let palette: RebornPalette
        @State private var isHovered = false

        var body: some View {
            let fill: Color = if selected {
                palette.userBubble
            } else if configuration.isPressed {
                palette.inkPrimary.opacity(0.09)
            } else if isHovered {
                palette.inkPrimary.opacity(0.05)
            } else {
                Color.clear
            }

            configuration.label
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Debug-Only Geometry Frame Probe for Zero-TCC In-Process Window Verification

#if DEBUG && os(macOS)
/// Geometry-only AppKit `NSView` probe compiled strictly in `DEBUG` builds so `NativeWindowTests`
/// can inspect real laid-out control coordinates without TCC Accessibility permissions.
/// Carries zero business actions, zero fallback strings, and registers zero `NSAccessibility` identifiers.
@MainActor
final class ShionDebugFrameProbeNSView: NSView {
    var probeID: String = ""

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct ShionDebugFrameProbeRepresentable: NSViewRepresentable {
    let id: String

    func makeNSView(context: Context) -> ShionDebugFrameProbeNSView {
        let view = ShionDebugFrameProbeNSView(frame: .zero)
        configure(view)
        return view
    }

    func updateNSView(_ nsView: ShionDebugFrameProbeNSView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: ShionDebugFrameProbeNSView) {
        view.probeID = id
        let itemID = NSUserInterfaceItemIdentifier("debug.probe.\(id)")
        if view.identifier != itemID {
            view.identifier = itemID
        }
    }
}
#endif

extension View {
    @ViewBuilder
    func shionDebugFrameProbe(_ id: String) -> some View {
        #if DEBUG && os(macOS)
        self.background(
            ShionDebugFrameProbeRepresentable(id: id)
                .allowsHitTesting(false)
        )
        #else
        self
        #endif
    }
}
