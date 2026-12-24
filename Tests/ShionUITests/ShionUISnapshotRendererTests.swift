import Foundation
import SwiftUI
import XCTest
@testable import ShionKit
@testable import ShionUI

#if os(macOS)
import AppKit
import CoreGraphics
#endif

final class ShionUISnapshotRendererTests: XCTestCase {
    func testOriginalShionPaletteWCAGAAContrastAndTypography() {
        func packRGB(_ r: UInt32, _ g: UInt32, _ b: UInt32) -> UInt32 { (r << 16) | (g << 8) | b }
        let disallowedThirdPartyHexes: Set<UInt32> = [
            packRGB(250, 249, 245),
            packRGB(20, 20, 19),
            packRGB(217, 119, 87),
            packRGB(232, 230, 220)
        ]

        for scheme in [ColorScheme.light, .dark] {
            for contrast in [ColorSchemeContrast.standard, .increased] {
                let p = RebornPalette(scheme, contrast: contrast)
                let allHexes: [UInt32] = [
                    p.paperRGB.hexValue,
                    p.paperGradientTopRGB.hexValue,
                    p.paperGradientBottomRGB.hexValue,
                    p.composerCardRGB.hexValue,
                    p.userBubbleRGB.hexValue,
                    p.codeBlockRGB.hexValue,
                    p.inkPrimaryRGB.hexValue,
                    p.inkSecondaryRGB.hexValue,
                    p.accentRGB.hexValue,
                    p.hairlineRGB.hexValue
                ]
                for hex in allHexes {
                    XCTAssertFalse(
                        disallowedThirdPartyHexes.contains(hex),
                        String(format: "Palette must not use third-party brand hex 0x%06X", hex)
                    )
                }

                for surface in [p.paperRGB, p.paperGradientTopRGB, p.paperGradientBottomRGB, p.codeBlockRGB] {
                    let primaryRatio = p.inkPrimaryRGB.contrastRatio(against: surface)
                    let secondaryRatio = p.inkSecondaryRGB.contrastRatio(against: surface)
                    let accentRatio = p.accentRGB.contrastRatio(against: surface)

                    XCTAssertGreaterThanOrEqual(primaryRatio, 4.5, "inkPrimary failed WCAG AA on \(scheme)")
                    XCTAssertGreaterThanOrEqual(secondaryRatio, 4.5, "inkSecondary failed WCAG AA on \(scheme)")
                    XCTAssertGreaterThanOrEqual(accentRatio, 4.5, "accent failed WCAG AA on \(scheme)")
                }
            }
        }

        let light = RebornPalette(.light)
        XCTAssertGreaterThan(light.inkPrimaryRGB.contrastRatio(against: light.paperRGB), 13.0)
        XCTAssertGreaterThan(light.inkSecondaryRGB.contrastRatio(against: light.paperRGB), 6.2)
        XCTAssertGreaterThanOrEqual(light.accentRGB.contrastRatio(against: light.paperRGB), 5.3)
        XCTAssertGreaterThan(light.inkPrimaryRGB.contrastRatio(against: light.codeBlockRGB), 14.0)

        let dark = RebornPalette(.dark)
        XCTAssertGreaterThan(dark.inkPrimaryRGB.contrastRatio(against: dark.paperRGB), 14.0)
        XCTAssertGreaterThan(dark.inkSecondaryRGB.contrastRatio(against: dark.paperRGB), 6.5)
        XCTAssertGreaterThanOrEqual(dark.accentRGB.contrastRatio(against: dark.paperRGB), 6.2)
        XCTAssertGreaterThan(dark.inkPrimaryRGB.contrastRatio(against: dark.codeBlockRGB), 14.0)

        XCTAssertEqual(ShionTheme.editorialSerifFontName(for: .zhHans), "Songti SC")
        XCTAssertEqual(ShionTheme.editorialSerifFontName(for: .ja), "Hiragino Mincho ProN")
        XCTAssertNil(ShionTheme.editorialSerifFontName(for: .en))
        XCTAssertGreaterThanOrEqual(ShionTheme.editorialLineSpacing(for: 15.5, language: .zhHans), 6.0)
        XCTAssertGreaterThanOrEqual(ShionTheme.editorialLineSpacing(for: 15.5, language: .ja), 6.0)
    }

    #if os(macOS)
    private struct WindowSnapshotSpec {
        let filename: String
        let language: ShionLanguage
        let width: CGFloat
        let height: CGFloat
        let colorScheme: ColorScheme
        let hasSidebar: Bool
        let useDesktopBackdrop: Bool
        let prepareView: @MainActor () async throws -> (view: AnyView, cleanup: (@MainActor () -> Void)?)
    }

    @MainActor
    func testCapture01And02UnpairedEmptyDesk() async throws {
        try await runSnapshotBatch([
            WindowSnapshotSpec(
                filename: "01-reborn-unpaired-empty-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay()
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)), nil)
                }
            ),
            WindowSnapshotSpec(
                filename: "02-reborn-unpaired-empty-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay()
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)), nil)
                }
            )
        ])
    }

    @MainActor
    func testCapture03And04OnlineFlatEditorialPaper() async throws {
        try await runSnapshotBatch([
            WindowSnapshotSpec(
                filename: "03-reborn-online-flat-paper-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay(
                        M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
                        address: M2SampleFixtures.serverURL
                    )
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)), nil)
                }
            ),
            WindowSnapshotSpec(
                filename: "04-reborn-online-flat-paper-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay(
                        M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
                        address: M2SampleFixtures.serverURL
                    )
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)), nil)
                }
            )
        ])
    }

    @MainActor
    func testCapture06And07OnlineCardedWarmGradient() async throws {
        try await runSnapshotBatch([
            WindowSnapshotSpec(
                filename: "06-reborn-online-carded-gradient-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay(
                        M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
                        address: M2SampleFixtures.serverURL
                    )
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .cardedWarmGradient)), nil)
                }
            ),
            WindowSnapshotSpec(
                filename: "07-reborn-online-carded-gradient-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay(
                        M2SampleFixtures.onlineEditorialConversation(language: .zhHans),
                        address: M2SampleFixtures.serverURL
                    )
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .cardedWarmGradient)), nil)
                }
            )
        ])
    }

    @MainActor
    func testCapture08OfflineDraftPreserved() async throws {
        try await runSnapshotBatch([
            WindowSnapshotSpec(
                filename: "08-reborn-offline-draft-preserved-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try await M2SampleFixtures.makeOfflineDraftPreservedShion(
                        language: .zhHans,
                        draftText: "断网时写下的这段回信草稿会安稳留在桌上，重连后即可继续发送。"
                    )
                    return (
                        AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)),
                        { shion.stop() }
                    )
                }
            )
        ])
    }

    @MainActor
    func testCapture09And10MinimumEnglishAndJapaneseDark() async throws {
        try await runSnapshotBatch([
            WindowSnapshotSpec(
                filename: "09-reborn-empty-en-minwindow-light.png",
                language: .en,
                width: 780,
                height: 540,
                colorScheme: .light,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay(
                        M2SampleFixtures.onlineEditorialConversation(language: .en),
                        address: M2SampleFixtures.serverURL
                    )
                    shion.show(shion.newTalk(in: .main), in: .main)
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)), nil)
                }
            ),
            WindowSnapshotSpec(
                filename: "10-reborn-online-ja-dark.png",
                language: .ja,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                hasSidebar: true,
                useDesktopBackdrop: true,
                prepareView: {
                    let shion = try Shion.replay(
                        M2SampleFixtures.onlineEditorialConversation(language: .ja),
                        address: M2SampleFixtures.serverURL
                    )
                    return (AnyView(ShionRootWorkspaceView(shion: shion, deskStyle: .flatEditorialPaper)), nil)
                }
            )
        ])
    }

    @MainActor
    func testCapture11PairingSheetProxy() async throws {
        try await runSnapshotBatch([
            WindowSnapshotSpec(
                filename: "11-reborn-pairing-sheet-proxy-light.png",
                language: .zhHans,
                width: 560,
                height: 560,
                colorScheme: .light,
                hasSidebar: false,
                useDesktopBackdrop: false,
                prepareView: {
                    let unpaired = try Shion.replay()
                    return (
                        AnyView(PairingSettingsView(shion: unpaired, expandProxyByDefault: true, onDismiss: {})),
                        nil
                    )
                }
            )
        ])
    }

    @MainActor
    private func runSnapshotBatch(_ specs: [WindowSnapshotSpec]) async throws {
        WindowPicture.activateApp()
        let previousLang = ShionLocaleManager.shared.selectedLanguage
        defer { ShionLocaleManager.shared.selectedLanguage = previousLang }
        for spec in specs {
            try await captureAndVerifyWindowSnapshot(spec)
        }
    }

    @MainActor
    private func captureAndVerifyWindowSnapshot(_ spec: WindowSnapshotSpec) async throws {
        WindowPicture.log("[start] \(spec.filename)")
        ShionLocaleManager.shared.selectedLanguage = spec.language
        let (baseView, cleanup) = try await spec.prepareView()
        defer { cleanup?() }

        let size = NSSize(width: spec.width, height: spec.height)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: spec.colorScheme == .dark ? .darkAqua : .aqua)

        let rootView = baseView
            .environment(\.colorScheme, spec.colorScheme)
            .environment(\.shionLanguageOverride, spec.language)
            .environment(\.shionLanguage, spec.language)
            .environment(\.locale, spec.language.locale)

        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.sceneBridgingOptions = [.all]
        window.contentView = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)

        var backdrop: NSWindow?
        if spec.useDesktopBackdrop {
            backdrop = WindowPicture.makeWarmDesktopBackdrop(behind: window, scheme: spec.colorScheme, inset: 28)
        }
        defer {
            window.orderOut(nil)
            window.close()
            backdrop?.orderOut(nil)
            backdrop?.close()
        }

        try await WindowPicture.settle(0.85)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        window.makeFirstResponder(nil)
        try await WindowPicture.settle(0.2)
        WindowPicture.log("[window-ready] \(spec.filename) window=\(window.windowNumber) frame=\(NSStringFromRect(window.frame))")

        let capturedImage: CGImage
        let captureRegion: NSRect
        let scale: CGFloat

        if let backdrop, let screen = window.screen ?? NSScreen.main {
            captureRegion = backdrop.frame
            scale = screen.backingScaleFactor
            capturedImage = try await WindowPicture.capture(
                windows: [backdrop, window],
                in: captureRegion,
                on: screen
            )
        } else {
            captureRegion = window.frame
            scale = window.backingScaleFactor
            capturedImage = try await WindowPicture.capture(window: window)
        }

        let metrics = try WindowPicture.analyze(
            capturedImage,
            windowFrame: window.frame,
            captureRegion: captureRegion,
            hasSidebar: spec.hasSidebar
        )

        XCTAssertGreaterThan(
            metrics.luminanceStdDev,
            0.02,
            "\(spec.filename): Luminance variance too low (\(metrics.luminanceStdDev)) — window appears blank"
        )
        if spec.colorScheme == .dark {
            XCTAssertLessThan(
                metrics.meanLuminance,
                0.48,
                "\(spec.filename): Dark window mean luminance too bright (\(metrics.meanLuminance))"
            )
        } else {
            XCTAssertGreaterThan(
                metrics.meanLuminance,
                0.48,
                "\(spec.filename): Light window mean luminance too dim (\(metrics.meanLuminance))"
            )
        }

        if spec.hasSidebar {
            XCTAssertGreaterThan(
                metrics.sidebarLuminanceStdDev,
                0.008,
                "\(spec.filename): Sidebar column has near-zero luminance variance (\(metrics.sidebarLuminanceStdDev)) — sidebar appears blank"
            )
            XCTAssertGreaterThan(
                metrics.sidebarToPaperRGBDistance,
                0.01,
                "\(spec.filename): Sidebar pixels indistinguishable from detail paper (\(metrics.sidebarToPaperRGBDistance))"
            )
        }

        try WindowPicture.savePNG(
            capturedImage,
            named: spec.filename,
            expectedPointSize: captureRegion.size,
            backingScaleFactor: scale
        )
    }
    #endif
}
