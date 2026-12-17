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
        let width: CGFloat
        let height: CGFloat
        let colorScheme: ColorScheme
        let layoutMode: ShionSnapshotLayoutMode
        let makeView: @MainActor (ShionStore) -> AnyView
    }

    @MainActor
    func testRenderAllWorkspaceHighDPISnapshots() throws {
        let store = ShionStore.previewStore()

        // Verify previewStore is richly populated yet 100% generic
        XCTAssertEqual(store.pendingCards.count, 4)
        XCTAssertFalse(store.undoableAudits.isEmpty)
        XCTAssertGreaterThanOrEqual(store.sidebarThreads.count, 4)
        XCTAssertFalse(store.activeScratchTurns.isEmpty)
        XCTAssertGreaterThanOrEqual(store.watches.count, 2)
        XCTAssertGreaterThanOrEqual(store.referenceShelf.count, 3)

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

        let specs: [SnapshotSpec] = [
            SnapshotSpec(
                filename: "01-macos-inbox-cards-dark.png",
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .inboxCards))
                }
            ),
            SnapshotSpec(
                filename: "02-macos-inbox-cards-light.png",
                width: 1360,
                height: 860,
                colorScheme: .light,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .inboxCards))
                }
            ),
            SnapshotSpec(
                filename: "03-macos-threads-multimodel-dark.png",
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .threads))
                }
            ),
            SnapshotSpec(
                filename: "04-macos-quickask-panel-dark.png",
                width: 760,
                height: 520,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(QuickAskFloatingView(store: previewStore, onClosePanel: {}))
                }
            ),
            SnapshotSpec(
                filename: "05-macos-watches-shelf-dark.png",
                width: 1360,
                height: 860,
                colorScheme: .dark,
                layoutMode: .desktopSplit,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .watchesAndShelf))
                }
            ),
            SnapshotSpec(
                filename: "06-ios-compact-workspace-dark.png",
                width: 393,
                height: 852,
                colorScheme: .dark,
                layoutMode: .compactIOS,
                makeView: { previewStore in
                    AnyView(ShionRootWorkspaceView(store: previewStore, initialSection: .inboxCards))
                }
            )
        ]

        for spec in specs {
            let fileURL = outputDirectoryURL.appendingPathComponent(spec.filename)
            try renderHighDPISnapshot(spec: spec, store: store, destinationURL: fileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Missing rendered PNG: \(spec.filename)")
        }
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
