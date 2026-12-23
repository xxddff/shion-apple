import Foundation
import SwiftUI
import XCTest
@testable import ShionProtocol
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

                for surface in [p.paperRGB, p.paperGradientTopRGB, p.paperGradientBottomRGB] {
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

        let dark = RebornPalette(.dark)
        XCTAssertGreaterThan(dark.inkPrimaryRGB.contrastRatio(against: dark.paperRGB), 14.0)
        XCTAssertGreaterThan(dark.inkSecondaryRGB.contrastRatio(against: dark.paperRGB), 6.5)
        XCTAssertGreaterThanOrEqual(dark.accentRGB.contrastRatio(against: dark.paperRGB), 6.2)

        XCTAssertEqual(ShionTheme.editorialSerifFontName(for: .zhHans), "Songti SC")
        XCTAssertEqual(ShionTheme.editorialSerifFontName(for: .ja), "Hiragino Mincho ProN")
        XCTAssertNil(ShionTheme.editorialSerifFontName(for: .en))
        XCTAssertGreaterThanOrEqual(ShionTheme.editorialLineSpacing(for: 15.5, language: .zhHans), 6.0)
        XCTAssertGreaterThanOrEqual(ShionTheme.editorialLineSpacing(for: 15.5, language: .ja), 6.0)
    }

    #if os(macOS)
    private struct SnapshotSpec {
        let filename: String
        let language: ShionLanguage
        let width: CGFloat
        let height: CGFloat
        let colorScheme: ColorScheme
        let makeView: @MainActor () -> AnyView
    }

    @MainActor
    func testRenderRebornEmptyDeskAndVariantHighDPISnapshots() throws {
        let configuredDir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let outputDirectoryURL: URL?
        if let configuredDir, !configuredDir.isEmpty {
            let dirURL = URL(fileURLWithPath: configuredDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            outputDirectoryURL = dirURL
        } else {
            outputDirectoryURL = nil
        }

        let onlineAddress = try XCTUnwrap(URL(string: "https://shion.local:8443"))
        let zhSampleTurn = RebornPreviewTurn.editorialSample(in: .zhHans)
        let jaSampleTurn = RebornPreviewTurn.editorialSample(in: .ja)

        let specs: [SnapshotSpec] = [
            // Empty Desk — Variant B: flatEditorialPaper (post-2025.03 flat warm linen paper)
            SnapshotSpec(
                filename: "01-reborn-empty-desk-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                makeView: {
                    AnyView(ShionRootWorkspaceView(shion: Shion(), deskStyle: .flatEditorialPaper))
                }
            ),
            SnapshotSpec(
                filename: "02-reborn-empty-desk-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                makeView: {
                    AnyView(ShionRootWorkspaceView(shion: Shion(), deskStyle: .flatEditorialPaper))
                }
            ),
            // Empty Desk — Variant A: cardedWarmGradient (2024.10–2025.03 subtle warm paper gradient)
            SnapshotSpec(
                filename: "06-reborn-empty-desk-carded-gradient-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                makeView: {
                    AnyView(ShionRootWorkspaceView(shion: Shion(), deskStyle: .cardedWarmGradient))
                }
            ),
            SnapshotSpec(
                filename: "07-reborn-empty-desk-carded-gradient-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                makeView: {
                    AnyView(ShionRootWorkspaceView(shion: Shion(), deskStyle: .cardedWarmGradient))
                }
            ),
            // 1-Turn Preview — Variant A: cardedWarmGradient (boxed assistant card + subtle warm paper gradient)
            SnapshotSpec(
                filename: "08-reborn-1turn-carded-gradient-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                makeView: {
                    let paired = Shion(link: .online, serverAddress: onlineAddress)
                    return AnyView(
                        ShionRootWorkspaceView(
                            shion: paired,
                            deskStyle: .cardedWarmGradient,
                            previewTurns: [zhSampleTurn]
                        )
                    )
                }
            ),
            SnapshotSpec(
                filename: "09-reborn-1turn-carded-gradient-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                makeView: {
                    let paired = Shion(link: .online, serverAddress: onlineAddress)
                    return AnyView(
                        ShionRootWorkspaceView(
                            shion: paired,
                            deskStyle: .cardedWarmGradient,
                            previewTurns: [zhSampleTurn]
                        )
                    )
                }
            ),
            // 1-Turn Preview — Variant B: flatEditorialPaper (unboxed assistant prose directly on warm paper)
            SnapshotSpec(
                filename: "10-reborn-1turn-flat-paper-light.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .light,
                makeView: {
                    let paired = Shion(link: .online, serverAddress: onlineAddress)
                    return AnyView(
                        ShionRootWorkspaceView(
                            shion: paired,
                            deskStyle: .flatEditorialPaper,
                            previewTurns: [zhSampleTurn]
                        )
                    )
                }
            ),
            SnapshotSpec(
                filename: "11-reborn-1turn-flat-paper-dark.png",
                language: .zhHans,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                makeView: {
                    let paired = Shion(link: .online, serverAddress: onlineAddress)
                    return AnyView(
                        ShionRootWorkspaceView(
                            shion: paired,
                            deskStyle: .flatEditorialPaper,
                            previewTurns: [zhSampleTurn]
                        )
                    )
                }
            ),
            // English & Japanese + Pairing Sheet verification snapshots
            SnapshotSpec(
                filename: "12-reborn-empty-desk-en-light.png",
                language: .en,
                width: 1080,
                height: 735,
                colorScheme: .light,
                makeView: {
                    let paired = Shion(link: .online, serverAddress: onlineAddress, pendingActionCount: 2)
                    return AnyView(ShionRootWorkspaceView(shion: paired, deskStyle: .flatEditorialPaper))
                }
            ),
            SnapshotSpec(
                filename: "13-reborn-1turn-flat-paper-ja-dark.png",
                language: .ja,
                width: 1080,
                height: 735,
                colorScheme: .dark,
                makeView: {
                    let paired = Shion(link: .online, serverAddress: onlineAddress)
                    return AnyView(
                        ShionRootWorkspaceView(
                            shion: paired,
                            deskStyle: .flatEditorialPaper,
                            previewTurns: [jaSampleTurn],
                            initialSidebarOpen: false
                        )
                    )
                }
            ),
            SnapshotSpec(
                filename: "14-reborn-pairing-sheet-light.png",
                language: .zhHans,
                width: 560,
                height: 540,
                colorScheme: .light,
                makeView: {
                    AnyView(PairingSettingsView(shion: Shion(), onDismiss: {}))
                }
            )
        ]

        for spec in specs {
            let destinationURL = outputDirectoryURL?.appendingPathComponent(spec.filename)
            try renderHighDPISnapshot(spec: spec, destinationURL: destinationURL)
            if let destinationURL {
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: destinationURL.path),
                    "Missing rendered PNG: \(spec.filename)"
                )
            }
        }
    }

    @MainActor
    private func renderHighDPISnapshot(spec: SnapshotSpec, destinationURL: URL?) throws {
        let scale: CGFloat = 2.0
        let expectedPixelWidth = Int(spec.width * scale)
        let expectedPixelHeight = Int(spec.height * scale)

        let framedContent = spec.makeView()
            .frame(width: spec.width, height: spec.height)
            .background(ShionTheme.windowBackground(for: spec.colorScheme))
            .environment(\.colorScheme, spec.colorScheme)
            .environment(\.shionSnapshotRendering, true)
            .environment(\.shionLanguageOverride, spec.language)
            .environment(\.shionLanguage, spec.language)
            .environment(\.locale, spec.language.locale)

        let renderer = ImageRenderer(content: framedContent)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: spec.width, height: spec.height)
        renderer.isOpaque = true

        let appearance = NSAppearance(named: spec.colorScheme == .dark ? .darkAqua : .aqua)
        var renderedCGImage: CGImage?
        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                renderedCGImage = renderer.cgImage ?? renderer.nsImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
        } else {
            renderedCGImage = renderer.cgImage ?? renderer.nsImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }

        let rawCGImage = try XCTUnwrap(renderedCGImage, "ImageRenderer returned nil image for \(spec.filename)")
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: expectedPixelWidth,
                height: expectedPixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: expectedPixelWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )

        let paperRGB = ShionTheme.paperRGB(for: spec.colorScheme)
        ctx.setFillColor(red: paperRGB.red, green: paperRGB.green, blue: paperRGB.blue, alpha: 1.0)
        let fullRect = CGRect(x: 0, y: 0, width: expectedPixelWidth, height: expectedPixelHeight)
        ctx.fill(fullRect)
        ctx.draw(rawCGImage, in: fullRect)

        if let rawBuffer = ctx.data {
            let bytePtr = rawBuffer.assumingMemoryBound(to: UInt8.self)
            let totalPixels = expectedPixelWidth * expectedPixelHeight
            let sampleStep = max(1, totalPixels / 20_000)
            var sumLum = 0.0
            var sumSqLum = 0.0
            var sampleCount = 0.0
            var minAlpha: UInt8 = 255
            var pixelIndex = 0

            while pixelIndex < totalPixels {
                let offset = pixelIndex * 4
                let r = Double(bytePtr[offset]) / 255.0
                let g = Double(bytePtr[offset + 1]) / 255.0
                let b = Double(bytePtr[offset + 2]) / 255.0
                let a = bytePtr[offset + 3]
                if a < minAlpha { minAlpha = a }
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                sumLum += lum
                sumSqLum += lum * lum
                sampleCount += 1
                pixelIndex += sampleStep
            }

            let meanLum = sumLum / max(1, sampleCount)
            let stdDev = max(0, (sumSqLum / max(1, sampleCount)) - (meanLum * meanLum)).squareRoot()

            XCTAssertEqual(minAlpha, 255, "\(spec.filename) must be 100% opaque")
            XCTAssertGreaterThan(stdDev, 0.025, "\(spec.filename) contrast too low (\(stdDev))")
            if spec.colorScheme == .dark {
                XCTAssertLessThan(meanLum, 0.45, "\(spec.filename) dark mean luminance too bright (\(meanLum))")
            } else {
                XCTAssertGreaterThan(meanLum, 0.62, "\(spec.filename) light mean luminance too dim (\(meanLum))")
            }
        }

        let opaqueCGImage = try XCTUnwrap(ctx.makeImage())
        let bitmapRep = NSBitmapImageRep(cgImage: opaqueCGImage)
        bitmapRep.size = NSSize(width: spec.width, height: spec.height)
        XCTAssertEqual(bitmapRep.pixelsWide, expectedPixelWidth)
        XCTAssertEqual(bitmapRep.pixelsHigh, expectedPixelHeight)

        let pngData = try XCTUnwrap(bitmapRep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(pngData.count, min(20_000, expectedPixelWidth * expectedPixelHeight / 20), spec.filename)

        if let destinationURL {
            try pngData.write(to: destinationURL, options: .atomic)
        }
    }
    #endif
}
