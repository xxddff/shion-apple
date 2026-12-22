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
    #if os(macOS)
    private struct SnapshotSpec {
        let filename: String
        let language: ShionLanguage
        let width: CGFloat
        let height: CGFloat
        let colorScheme: ColorScheme
        let layoutMode: ShionSnapshotLayoutMode
        let makeView: @MainActor (ShionStore) -> AnyView
    }

    @MainActor
    func testRenderAllWorkspaceHighDPISnapshots() throws {
        let storesByLanguage: [ShionLanguage: ShionStore] = [
            .en: ShionStore.previewStore(language: .en),
            .zhHans: ShionStore.previewStore(language: .zhHans),
            .ja: ShionStore.previewStore(language: .ja)
        ]

        for (lang, store) in storesByLanguage {
            XCTAssertFalse(store.undoableAudits.isEmpty, "Missing audits for \(lang.rawValue)")
            XCTAssertFalse(store.sidebarThreads.isEmpty, "Missing threads for \(lang.rawValue)")
            XCTAssertFalse(store.activeScratchTurns.isEmpty, "Missing scratch turns for \(lang.rawValue)")
            XCTAssertEqual(store.insights.count, 3, "Missing insights for \(lang.rawValue)")
            XCTAssertEqual(store.libraryFiles.count, 3, "Missing library files for \(lang.rawValue)")
            XCTAssertFalse(store.extensions.isEmpty, "Missing extensions for \(lang.rawValue)")
        }

        guard let configuredDir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !configuredDir.isEmpty
        else {
            return
        }

        let outputDirectoryURL = URL(fileURLWithPath: configuredDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectoryURL, withIntermediateDirectories: true)

        var specs: [SnapshotSpec] =
            makeLanguageSuite(prefixStart: 1, suffix: "", language: .en)
            + makeLanguageSuite(prefixStart: 8, suffix: "-zh-Hans", language: .zhHans)
            + makeLanguageSuite(prefixStart: 15, suffix: "-ja", language: .ja)

        specs.append(
            SnapshotSpec(
                filename: "22-macos-methods-extension-panel-dark.png",
                language: .en,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { _ in
                    let panelStore = ShionStore.previewStore(language: .en)
                    panelStore.focusExtensionPanel("demo-methods")
                    return AnyView(ShionRootWorkspaceView(store: panelStore))
                }
            )
        )

        specs.append(SnapshotSpec(filename: "23-reading-zh.png", language: .zhHans, width: 1110, height: 740,
                                  colorScheme: .light, layoutMode: .desktopSplit, makeView: { _ in
            let sample = ShionStore.previewStore(language: .zhHans)
            sample.readBesideConversation("file-pdf-1", location: sample.selectedThread?.location)
            return AnyView(ShionRootWorkspaceView(store: sample))
        }))
        specs.append(SnapshotSpec(filename: "24-empty-quick-zh.png", language: .zhHans, width: 628, height: 74,
                                  colorScheme: .light, layoutMode: .desktopSplit, makeView: { _ in
            let sample = ShionStore.previewStore(language: .zhHans)
            sample.activeScratchThreadId = nil
            return AnyView(QuickAskFloatingView(store: sample, onClosePanel: {}))
        }))

        for spec in specs {
            let store = try XCTUnwrap(storesByLanguage[spec.language])
            let fileURL = outputDirectoryURL.appendingPathComponent(spec.filename)
            try renderHighDPISnapshot(spec: spec, store: store, destinationURL: fileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Missing rendered PNG: \(spec.filename)")
        }
    }

    @MainActor
    private func makeLanguageSuite(prefixStart: Int, suffix: String, language: ShionLanguage) -> [SnapshotSpec] {
        func num(_ offset: Int) -> String { String(format: "%02d", prefixStart + offset) }

        return [
            SnapshotSpec(
                filename: "\(num(0))-macos-conversation-multimodel\(suffix)-dark.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { AnyView(ShionRootWorkspaceView(store: $0, initialSection: .conversation)) }
            ),
            SnapshotSpec(
                filename: "\(num(1))-macos-conversation-multimodel\(suffix)-light.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .light,
                layoutMode: .desktopSplit,
                makeView: { AnyView(ShionRootWorkspaceView(store: $0, initialSection: .conversation)) }
            ),
            SnapshotSpec(
                filename: "\(num(2))-macos-insights-workspace\(suffix)-dark.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { AnyView(ShionRootWorkspaceView(store: $0, initialSection: .insights)) }
            ),
            SnapshotSpec(
                filename: "\(num(3))-macos-quickask-panel\(suffix)-dark.png",
                language: language,
                width: 760,
                height: 520,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { AnyView(QuickAskFloatingView(store: $0, onClosePanel: {})) }
            ),
            SnapshotSpec(
                filename: "\(num(4))-macos-library-workspace\(suffix)-dark.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { AnyView(ShionRootWorkspaceView(store: $0, initialSection: .library)) }
            ),
            SnapshotSpec(
                filename: "\(num(5))-ios-compact-workspace\(suffix)-dark.png",
                language: language,
                width: 393,
                height: 852,
                colorScheme: .dark,
                layoutMode: .compactIOS,
                makeView: { AnyView(ShionRootWorkspaceView(store: $0, initialSection: .conversation)) }
            )
        ]
    }

    @MainActor
    private func renderHighDPISnapshot(spec: SnapshotSpec, store: ShionStore, destinationURL: URL) throws {
        let scale: CGFloat = 2.0
        let expectedPixelWidth = Int(spec.width * scale)
        let expectedPixelHeight = Int(spec.height * scale)

        let framedContent = spec.makeView(store)
            .frame(width: spec.width, height: spec.height)
            .background(ShionTheme.windowBackground(for: spec.colorScheme))
            .environment(\.colorScheme, spec.colorScheme)
            .environment(\.shionSnapshotRendering, true)
            .environment(\.shionSnapshotLayoutMode, spec.layoutMode)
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

        if spec.colorScheme == .dark {
            ctx.setFillColor(red: 0.088, green: 0.094, blue: 0.114, alpha: 1.0)
        } else {
            ctx.setFillColor(red: 0.955, green: 0.960, blue: 0.975, alpha: 1.0)
        }
        let fullRect = CGRect(x: 0, y: 0, width: expectedPixelWidth, height: expectedPixelHeight)
        ctx.fill(fullRect)
        ctx.draw(rawCGImage, in: fullRect)

        if let rawBuffer = ctx.data {
            let bytePtr = rawBuffer.assumingMemoryBound(to: UInt8.self)
            let totalPixels = expectedPixelWidth * expectedPixelHeight
            let sampleStep = max(1, totalPixels / 20_000)
            var sumLum = 0.0, sumSqLum = 0.0, sampleCount = 0.0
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
                sumLum += lum; sumSqLum += lum * lum; sampleCount += 1
                pixelIndex += sampleStep
            }
            let meanLum = sumLum / max(1, sampleCount)
            let stdDev = max(0, (sumSqLum / max(1, sampleCount)) - (meanLum * meanLum)).squareRoot()
            XCTAssertEqual(minAlpha, 255, "\(spec.filename) must be 100% opaque")
            XCTAssertGreaterThan(stdDev, 0.025, "\(spec.filename) contrast too low (\(stdDev))")
            if spec.colorScheme == .dark { XCTAssertLessThan(meanLum, 0.45) } else { XCTAssertGreaterThan(meanLum, 0.62) }
        }

        let opaqueCGImage = try XCTUnwrap(ctx.makeImage())
        let bitmapRep = NSBitmapImageRep(cgImage: opaqueCGImage)
        bitmapRep.size = NSSize(width: spec.width, height: spec.height)
        XCTAssertEqual(bitmapRep.pixelsWide, expectedPixelWidth)
        XCTAssertEqual(bitmapRep.pixelsHigh, expectedPixelHeight)

        let pngData = try XCTUnwrap(bitmapRep.representation(using: .png, properties: [:]))
        // The empty floating panel is only 74 pt tall. Bound the file check by
        // area, in addition to the per-pixel contrast, opacity and size tests.
        XCTAssertGreaterThan(pngData.count, min(20_000, expectedPixelWidth * expectedPixelHeight / 20), spec.filename)
        try pngData.write(to: destinationURL, options: .atomic)
    }
    #endif
}
