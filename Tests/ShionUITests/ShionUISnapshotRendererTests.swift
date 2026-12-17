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
            XCTAssertEqual(store.pendingCards.count, 4, "Missing cards for \(lang.rawValue)")
            XCTAssertFalse(store.undoableAudits.isEmpty, "Missing audits for \(lang.rawValue)")
            XCTAssertGreaterThanOrEqual(store.sidebarThreads.count, 4, "Missing threads for \(lang.rawValue)")
            XCTAssertFalse(store.activeScratchTurns.isEmpty, "Missing scratch turns for \(lang.rawValue)")
            XCTAssertGreaterThanOrEqual(store.watches.count, 2, "Missing watches for \(lang.rawValue)")
            XCTAssertGreaterThanOrEqual(store.referenceShelf.count, 3, "Missing shelf docs for \(lang.rawValue)")
        }

        let configuredDir = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let outputDirectoryURL: URL
        let cleanupAfterTest: Bool
        if let configuredDir, !configuredDir.isEmpty {
            outputDirectoryURL = URL(fileURLWithPath: configuredDir, isDirectory: true)
            cleanupAfterTest = false
        } else {
            outputDirectoryURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("shion-ui-snapshots-\(UUID().uuidString)", isDirectory: true)
            cleanupAfterTest = true
        }

        try FileManager.default.createDirectory(at: outputDirectoryURL, withIntermediateDirectories: true)
        defer {
            if cleanupAfterTest {
                try? FileManager.default.removeItem(at: outputDirectoryURL)
            }
        }

        let specs: [SnapshotSpec] =
            makeLanguageSuite(prefixStart: 1, suffix: "", language: .en)
            + makeLanguageSuite(prefixStart: 8, suffix: "-zh-Hans", language: .zhHans)
            + makeLanguageSuite(prefixStart: 15, suffix: "-ja", language: .ja)

        for spec in specs {
            let store = try XCTUnwrap(storesByLanguage[spec.language])
            let fileURL = outputDirectoryURL.appendingPathComponent(spec.filename)
            try renderHighDPISnapshot(spec: spec, store: store, destinationURL: fileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Missing rendered PNG: \(spec.filename)")
        }
    }

    @MainActor
    private func makeLanguageSuite(
        prefixStart: Int,
        suffix: String,
        language: ShionLanguage
    ) -> [SnapshotSpec] {
        func num(_ offset: Int) -> String {
            String(format: "%02d", prefixStart + offset)
        }

        return [
            SnapshotSpec(
                filename: "\(num(0))-macos-inbox-cards\(suffix)-dark.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .inboxCards))
                }
            ),
            SnapshotSpec(
                filename: "\(num(1))-macos-inbox-cards\(suffix)-light.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .light,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .inboxCards))
                }
            ),
            SnapshotSpec(
                filename: "\(num(2))-macos-threads-multimodel\(suffix)-dark.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .threads))
                }
            ),
            SnapshotSpec(
                filename: "\(num(3))-macos-quickask-panel\(suffix)-dark.png",
                language: language,
                width: 760,
                height: 520,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(QuickAskFloatingView(store: previewStore, onClosePanel: {}))
                }
            ),
            SnapshotSpec(
                filename: "\(num(4))-macos-watches-shelf\(suffix)-dark.png",
                language: language,
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .watchesAndShelf))
                }
            ),
            SnapshotSpec(
                filename: "\(num(5))-ios-compact-workspace\(suffix)-dark.png",
                language: language,
                width: 393,
                height: 852,
                colorScheme: .dark,
                layoutMode: .compactIOS,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .inboxCards))
                }
            )
        ]
    }

    @MainActor
    private func renderHighDPISnapshot(
        spec: SnapshotSpec,
        store: ShionStore,
        destinationURL: URL
    ) throws {
        let scale: CGFloat = 2.0
        let expectedPixelWidth = Int(spec.width * scale)
        let expectedPixelHeight = Int(spec.height * scale)

        let framedContent = spec.makeView(store)
            .frame(width: spec.width, height: spec.height)
            .background(ShionTheme.windowBackground(for: spec.colorScheme))
            .background(Color(nsColor: .windowBackgroundColor))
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

        let appearanceName: NSAppearance.Name = (spec.colorScheme == .dark) ? .darkAqua : .aqua
        let appearance = NSAppearance(named: appearanceName)

        var renderedCGImage: CGImage?
        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                renderedCGImage = renderer.cgImage
                    ?? renderer.nsImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
        } else {
            renderedCGImage = renderer.cgImage
                ?? renderer.nsImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }

        let rawCGImage = try XCTUnwrap(renderedCGImage, "ImageRenderer returned nil image for \(spec.filename)")

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = expectedPixelWidth * 4
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: expectedPixelWidth,
                height: expectedPixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ),
            "Failed to allocate opaque @2x sRGB CGContext for \(spec.filename)"
        )

        if spec.colorScheme == .dark {
            ctx.setFillColor(red: 0.094, green: 0.098, blue: 0.118, alpha: 1.0)
        } else {
            ctx.setFillColor(red: 0.953, green: 0.957, blue: 0.973, alpha: 1.0)
        }
        let fullRect = CGRect(x: 0, y: 0, width: expectedPixelWidth, height: expectedPixelHeight)
        ctx.fill(fullRect)
        ctx.draw(rawCGImage, in: fullRect)

        // Audit pixel statistics to guarantee non-blank, properly themed, opaque rendering
        if let rawBuffer = ctx.data {
            let bytePtr = rawBuffer.assumingMemoryBound(to: UInt8.self)
            let totalPixels = expectedPixelWidth * expectedPixelHeight
            let sampleStep = max(1, totalPixels / 20_000)
            var sumLum: Double = 0
            var sumSqLum: Double = 0
            var sampleCount: Double = 0
            var minAlpha: UInt8 = 255

            var pixelIndex = 0
            while pixelIndex < totalPixels {
                let offset = pixelIndex * 4
                let r = Double(bytePtr[offset]) / 255.0
                let g = Double(bytePtr[offset + 1]) / 255.0
                let b = Double(bytePtr[offset + 2]) / 255.0
                let a = bytePtr[offset + 3]
                if a < minAlpha {
                    minAlpha = a
                }
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                sumLum += lum
                sumSqLum += lum * lum
                sampleCount += 1
                pixelIndex += sampleStep
            }

            let meanLum = sumLum / max(1, sampleCount)
            let variance = max(0, (sumSqLum / max(1, sampleCount)) - (meanLum * meanLum))
            let stdDev = variance.squareRoot()

            XCTAssertEqual(minAlpha, 255, "\(spec.filename) must be 100% opaque with zero transparent pixels")
            XCTAssertGreaterThan(stdDev, 0.03, "\(spec.filename) has suspiciously low contrast/variance (\(stdDev)) — blank render?")
            if spec.colorScheme == .dark {
                XCTAssertLessThan(meanLum, 0.42, "\(spec.filename) expected dark mode background luminance, got \(meanLum)")
            } else {
                XCTAssertGreaterThan(meanLum, 0.65, "\(spec.filename) expected light mode background luminance, got \(meanLum)")
            }
        }

        let opaqueCGImage = try XCTUnwrap(ctx.makeImage(), "Failed to extract composited CGImage for \(spec.filename)")
        let bitmapRep = NSBitmapImageRep(cgImage: opaqueCGImage)
        bitmapRep.size = NSSize(width: spec.width, height: spec.height)

        XCTAssertEqual(bitmapRep.pixelsWide, expectedPixelWidth, "\(spec.filename) width must be @2x")
        XCTAssertEqual(bitmapRep.pixelsHigh, expectedPixelHeight, "\(spec.filename) height must be @2x")

        let pngData = try XCTUnwrap(
            bitmapRep.representation(using: .png, properties: [:]),
            "Failed to encode PNG bytes for \(spec.filename)"
        )
        XCTAssertGreaterThan(pngData.count, 25_000, "\(spec.filename) PNG byte size unexpectedly small (\(pngData.count) B)")

        try pngData.write(to: destinationURL, options: .atomic)
    }
    #endif
}
