#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SwiftUI
import XCTest
@testable import ShionUI

/// Zero-TCC WindowServer screenshot & AppKit event-pump helper for Shion Reborn UI tests.
///
/// Uses `SCShareableContent.currentProcess` + `SCScreenshotManager.captureImage` (macOS 14.4+
/// current-process exemption — no Screen Recording TCC prompt) so macOS 26/27 system sidebar
/// translucency, toolbar chrome, and floating Liquid Glass refraction are captured faithfully
/// through WindowServer compositing at `@2x` HiDPI.
@MainActor
enum WindowPicture {
    struct ImageMetrics: Sendable {
        let pixelWidth: Int
        let pixelHeight: Int
        let meanLuminance: Double
        let luminanceStdDev: Double
        let sidebarLuminanceStdDev: Double
        let sidebarToPaperRGBDistance: Double
    }

    struct LegacyAXNode {
        var identifier: String = ""
        var frame: NSRect = .zero
        var texts: [String] = []
        var role: String = ""
        var children: [AnyObject] = []
    }

    static func log(_ message: String) {
        print("[WindowPicture] \(message)")
        fflush(stdout)
    }

    /// Reads legacy Objective-C `NSAccessibility` attributes (`accessibilityAttributeNames` / `accessibilityAttributeValue:`)
    /// from SwiftUI `AccessibilityNode` objects without triggering deprecated Swift method warnings.
    static func legacyAXSnapshot(of object: NSObject) -> LegacyAXNode? {
        let namesSel = NSSelectorFromString("accessibilityAttributeNames")
        let valueSel = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: namesSel), object.responds(to: valueSel),
              let rawNames = object.perform(namesSel)?.takeUnretainedValue() as? [String],
              !rawNames.isEmpty
        else {
            return nil
        }

        let nameSet = Set(rawNames)
        func attr(_ key: NSAccessibility.Attribute) -> AnyObject? {
            guard nameSet.contains(key.rawValue) else { return nil }
            return object.perform(valueSel, with: key.rawValue)?.takeUnretainedValue()
        }

        var snapshot = LegacyAXNode()
        snapshot.identifier = (attr(.identifier) as? String) ?? ""
        snapshot.role = (attr(.role) as? String) ?? ""

        if let posVal = attr(.position) as? NSValue, let sizeVal = attr(.size) as? NSValue {
            snapshot.frame = NSRect(origin: posVal.pointValue, size: sizeVal.sizeValue)
        }

        for key in [
            NSAccessibility.Attribute.title,
            .description,
            .value,
            .help,
            NSAccessibility.Attribute(rawValue: "AXLabel")
        ] {
            if let text = attr(key) as? String, !text.isEmpty {
                snapshot.texts.append(text)
            }
        }

        for key in [
            NSAccessibility.Attribute.children,
            .visibleChildren,
            .rows
        ] {
            if let items = attr(key) as? [AnyObject] {
                snapshot.children.append(contentsOf: items)
            }
        }
        return snapshot
    }

    static func activateApp() {
        let app = NSApplication.shared
        if app.activationPolicy() != .regular {
            app.setActivationPolicy(.regular)
        }
        app.activate(ignoringOtherApps: true)
    }

    /// Pumps the main `NSApplication` event queue and `RunLoop.main` timers/CoreAnimation observers
    /// because `xctest` does not call `NSApp.run()`.
    static func settle(_ seconds: Double = 0.65) async throws {
        activateApp()
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline {
            while let event = NSApp.nextEvent(
                matching: .any,
                until: Date(timeIntervalSinceNow: 0.008),
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(12))
        }
    }

    /// Captures a single in-process `NSWindow` independent of the desktop (`ignoreShadowsSingleWindow = true`),
    /// waiting briefly if WindowServer's `SCContentFilter.contentRect` is still settling to `window.frame` so analysis,
    /// glyph ink checks, and `savePNG` all inspect the exact same full-resolution frame.
    static func capture(window: NSWindow) async throws -> CGImage {
        let targetID = CGWindowID(window.windowNumber)
        let scale = window.backingScaleFactor
        var lastFilter: SCContentFilter?
        for attempt in 0..<12 {
            let content = try await SCShareableContent.currentProcess
            if let found = content.windows.first(where: { $0.windowID == targetID }) {
                let filter = SCContentFilter(desktopIndependentWindow: found)
                lastFilter = filter
                let expectedW = Int((window.frame.width * scale).rounded())
                let expectedH = Int((window.frame.height * scale).rounded())
                let filterW = Int((filter.contentRect.width * scale).rounded())
                let filterH = Int((filter.contentRect.height * scale).rounded())
                if filterW >= expectedW - 4 && filterH >= expectedH - 4 {
                    let shot = try await captureImage(
                        filter: filter,
                        pointSize: filter.contentRect.size,
                        scale: scale,
                        sourceRect: nil
                    )
                    if shot.width >= expectedW - 4 && shot.height >= expectedH - 4 {
                        return shot
                    }
                }
            }
            if attempt < 11 {
                try await settle(0.15)
            }
        }
        guard let filter = lastFilter else {
            throw CocoaError(.featureUnsupported)
        }
        return try await captureImage(
            filter: filter,
            pointSize: filter.contentRect.size,
            scale: scale,
            sourceRect: nil
        )
    }

    /// Composites multiple in-process `NSWindow`s (e.g., warm desktop backdrop + workspace window + floating QuickAsk panel)
    /// within `region` on `screen` so real macOS 26/27 sidebar vibrancy and Liquid Glass refraction show through.
    static func capture(windows: [NSWindow], in region: NSRect, on screen: NSScreen) async throws -> CGImage {
        let ids = Set(windows.map { CGWindowID($0.windowNumber) })
        let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        var resolvedDisplay: SCDisplay?
        var included: [SCWindow] = []
        for attempt in 0..<3 {
            let content = try await SCShareableContent.currentProcess
            resolvedDisplay = content.displays.first(where: { $0.displayID == screenNumber }) ?? content.displays.first
            included = content.windows.filter { ids.contains($0.windowID) }
            if resolvedDisplay != nil, included.count == ids.count {
                break
            }
            if attempt < 2 {
                try await settle(0.25)
            }
        }
        guard let display = resolvedDisplay, !included.isEmpty else {
            throw CocoaError(.featureUnsupported)
        }
        let filter = SCContentFilter(display: display, including: included)
        let clamped = region.intersection(screen.frame)
        let targetRect = (clamped.isNull || clamped.isEmpty) ? region : clamped
        let fromTop = CGRect(
            x: targetRect.minX - screen.frame.minX,
            y: screen.frame.maxY - targetRect.maxY,
            width: targetRect.width,
            height: targetRect.height
        )
        return try await captureImage(
            filter: filter,
            pointSize: targetRect.size,
            scale: screen.backingScaleFactor,
            sourceRect: fromTop
        )
    }

    private static func captureImage(
        filter: SCContentFilter,
        pointSize: CGSize,
        scale: CGFloat,
        sourceRect: CGRect?
    ) async throws -> CGImage {
        let config = SCStreamConfiguration()
        if let sourceRect {
            config.sourceRect = sourceRect
        }
        config.width = max(1, Int((pointSize.width * scale).rounded()))
        config.height = max(1, Int((pointSize.height * scale).rounded()))
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = (sourceRect == nil)
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Creates a warm editorial desktop wallpaper `NSWindow` ordered directly behind `anchorWindow`
    /// so translucent macOS 26/27 sidebar chrome and floating Liquid Glass visibly refract a warm backdrop.
    static func makeWarmDesktopBackdrop(
        behind anchorWindow: NSWindow,
        scheme: ColorScheme,
        inset: CGFloat = 28
    ) -> NSWindow {
        let rawRect = anchorWindow.frame.insetBy(dx: -inset, dy: -inset)
        let clampedRect: NSRect
        if let screen = anchorWindow.screen {
            let hit = rawRect.intersection(screen.frame)
            clampedRect = (hit.isNull || hit.isEmpty) ? rawRect : hit
        } else {
            clampedRect = rawRect
        }

        let backdrop = NSWindow(
            contentRect: clampedRect,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        backdrop.isReleasedWhenClosed = false
        backdrop.hasShadow = false
        backdrop.isOpaque = true
        backdrop.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

        let gradientColors: [Color] = scheme == .dark
            ? [
                Color(.sRGB, red: 0.27, green: 0.17, blue: 0.13),
                Color(.sRGB, red: 0.16, green: 0.16, blue: 0.23),
                Color(.sRGB, red: 0.11, green: 0.16, blue: 0.20)
            ]
            : [
                Color(.sRGB, red: 0.86, green: 0.75, blue: 0.63),
                Color(.sRGB, red: 0.77, green: 0.68, blue: 0.63),
                Color(.sRGB, red: 0.64, green: 0.71, blue: 0.78)
            ]

        backdrop.contentView = NSHostingView(
            rootView: LinearGradient(
                colors: gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        backdrop.order(.below, relativeTo: anchorWindow.windowNumber)
        backdrop.displayIfNeeded()
        return backdrop
    }

    static func snapshotsOutputDirectory() throws -> URL? {
        guard let raw = ProcessInfo.processInfo.environment["SHION_RENDER_SNAPSHOTS_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else {
            return nil
        }
        let dir = URL(fileURLWithPath: raw, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Encodes `image` as PNG, asserts `@2x` HiDPI pixel dimensions whenever `backingScaleFactor >= 2.0`,
    /// and writes to `SHION_RENDER_SNAPSHOTS_DIR/<filename>` when configured.
    @discardableResult
    static func savePNG(
        _ image: CGImage,
        named filename: String,
        expectedPointSize: CGSize,
        backingScaleFactor: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> URL? {
        if backingScaleFactor >= 2.0 {
            let expectedW = Int((expectedPointSize.width * backingScaleFactor).rounded())
            let expectedH = Int((expectedPointSize.height * backingScaleFactor).rounded())
            XCTAssertGreaterThanOrEqual(
                image.width,
                expectedW - 4,
                "\(filename) expected @2x pixel width >=\(expectedW - 4) (window frame \(expectedPointSize.width)x\(expectedPointSize.height) pt @\(backingScaleFactor)x = \(expectedW)x\(expectedH) px), got \(image.width)x\(image.height) px",
                file: file,
                line: line
            )
            XCTAssertGreaterThanOrEqual(
                image.height,
                expectedH - 4,
                "\(filename) expected @2x pixel height >=\(expectedH - 4) (window frame \(expectedPointSize.width)x\(expectedPointSize.height) pt @\(backingScaleFactor)x = \(expectedW)x\(expectedH) px), got \(image.width)x\(image.height) px",
                file: file,
                line: line
            )
        } else {
            XCTAssertGreaterThanOrEqual(
                image.width,
                max(1, Int(expectedPointSize.width.rounded()) - 2),
                "\(filename) pixel width \(image.width) below 1x point width \(expectedPointSize.width)",
                file: file,
                line: line
            )
            XCTAssertGreaterThanOrEqual(
                image.height,
                max(1, Int(expectedPointSize.height.rounded()) - 2),
                "\(filename) pixel height \(image.height) below 1x point height \(expectedPointSize.height)",
                file: file,
                line: line
            )
        }

        let bitmapRep = NSBitmapImageRep(cgImage: image)
        bitmapRep.size = NSSize(width: expectedPointSize.width, height: expectedPointSize.height)
        let pngData = try XCTUnwrap(
            bitmapRep.representation(using: .png, properties: [:]),
            "Failed to encode PNG data for \(filename)",
            file: file,
            line: line
        )
        XCTAssertGreaterThan(pngData.count, 8_000, "\(filename) PNG unexpectedly small", file: file, line: line)

        log("saved \(filename) (\(image.width)x\(image.height) px, \(pngData.count) bytes)")
        guard let dir = try snapshotsOutputDirectory() else { return nil }
        let destination = dir.appendingPathComponent(filename)
        try pngData.write(to: destination, options: .atomic)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: destination.path),
            "Expected saved screenshot at \(destination.path)",
            file: file,
            line: line
        )
        return destination
    }

    /// Computes luminance variance, light/dark mean luminance, and sidebar-vs-paper pixel separation
    /// inside the captured window interior.
    static func analyze(
        _ image: CGImage,
        windowFrame: NSRect,
        captureRegion: NSRect,
        hasSidebar: Bool
    ) throws -> ImageMetrics {
        let pxW = image.width
        let pxH = image.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
        let rawBuffer = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)

        let regW = max(1.0, Double(captureRegion.width))
        let regH = max(1.0, Double(captureRegion.height))
        let leftRatio = max(0.0, min(1.0, Double(windowFrame.minX - captureRegion.minX) / regW))
        let rightRatio = max(0.0, min(1.0, Double(captureRegion.maxX - windowFrame.maxX) / regW))
        let topRatio = max(0.0, min(1.0, Double(captureRegion.maxY - windowFrame.maxY) / regH))
        let bottomRatio = max(0.0, min(1.0, Double(windowFrame.minY - captureRegion.minY) / regH))

        let winMinX = max(0, min(pxW - 2, Int((leftRatio * Double(pxW)).rounded())))
        let winMaxX = max(winMinX + 2, min(pxW, pxW - Int((rightRatio * Double(pxW)).rounded())))
        let winMinY = max(0, min(pxH - 2, Int((topRatio * Double(pxH)).rounded())))
        let winMaxY = max(winMinY + 2, min(pxH, pxH - Int((bottomRatio * Double(pxH)).rounded())))
        let winW = winMaxX - winMinX
        let winH = winMaxY - winMinY

        func sampleRegion(minX: Int, maxX: Int, minY: Int, maxY: Int) -> (meanLum: Double, stdDevLum: Double, r: Double, g: Double, b: Double) {
            let x0 = max(0, min(pxW - 1, minX))
            let x1 = max(x0 + 1, min(pxW, maxX))
            let y0 = max(0, min(pxH - 1, minY))
            let y1 = max(y0 + 1, min(pxH, maxY))
            let stepX = max(1, (x1 - x0) / 80)
            let stepY = max(1, (y1 - y0) / 80)

            var sumLum = 0.0
            var sumSqLum = 0.0
            var sumR = 0.0, sumG = 0.0, sumB = 0.0
            var count = 0.0

            var y = y0
            while y < y1 {
                var x = x0
                while x < x1 {
                    let offset = (y * pxW + x) * 4
                    let r = Double(rawBuffer[offset]) / 255.0
                    let g = Double(rawBuffer[offset + 1]) / 255.0
                    let b = Double(rawBuffer[offset + 2]) / 255.0
                    let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    sumLum += lum
                    sumSqLum += lum * lum
                    sumR += r
                    sumG += g
                    sumB += b
                    count += 1
                    x += stepX
                }
                y += stepY
            }
            let denom = max(1.0, count)
            let mean = sumLum / denom
            let variance = max(0.0, (sumSqLum / denom) - (mean * mean))
            return (mean, variance.squareRoot(), sumR / denom, sumG / denom, sumB / denom)
        }

        let interior = sampleRegion(
            minX: winMinX + 8,
            maxX: winMaxX - 8,
            minY: winMinY + 8,
            maxY: winMaxY - 8
        )

        var sidebarStd = 0.0
        var rgbDistance = 0.0
        if hasSidebar {
            let sidebar = sampleRegion(
                minX: winMinX + Int(0.025 * Double(winW)),
                maxX: winMinX + Int(0.175 * Double(winW)),
                minY: winMinY + Int(0.07 * Double(winH)),
                maxY: winMinY + Int(0.93 * Double(winH))
            )
            let detailPaper = sampleRegion(
                minX: winMinX + Int(0.935 * Double(winW)),
                maxX: winMinX + Int(0.985 * Double(winW)),
                minY: winMinY + Int(0.25 * Double(winH)),
                maxY: winMinY + Int(0.65 * Double(winH))
            )
            sidebarStd = sidebar.stdDevLum
            let dr = sidebar.r - detailPaper.r
            let dg = sidebar.g - detailPaper.g
            let db = sidebar.b - detailPaper.b
            rgbDistance = (dr * dr + dg * dg + db * db).squareRoot()
        }

        return ImageMetrics(
            pixelWidth: pxW,
            pixelHeight: pxH,
            meanLuminance: interior.meanLum,
            luminanceStdDev: interior.stdDevLum,
            sidebarLuminanceStdDev: sidebarStd,
            sidebarToPaperRGBDistance: rgbDistance
        )
    }

    /// Counts rendered glyph/ink pixels inside `rectInWindow` (AppKit bottom-left window points) whose
    /// sRGB luminance differs from the cropped region's dominant background luminance by at least `minLuminanceDelta`.
    /// Used by `NativeWindowTests` to falsifiably verify that real `Text` glyphs rendered through WindowServer
    /// without storing any backdoor fallback strings on debug geometry probes.
    static func countContrastingInkPixels(
        in image: CGImage,
        window: NSWindow,
        rectInWindow: NSRect,
        insetLeading: CGFloat = 0,
        insetTrailing: CGFloat = 4,
        insetVertical: CGFloat = 2,
        minLuminanceDelta: Double = 0.15
    ) throws -> Int {
        let pxW = image.width
        let pxH = image.height
        let winW = max(1.0, window.frame.width)
        let winH = max(1.0, window.frame.height)
        let scaleX = CGFloat(pxW) / winW
        let scaleY = CGFloat(pxH) / winH

        let croppedMinX = rectInWindow.minX + insetLeading
        let croppedMaxX = rectInWindow.maxX - insetTrailing
        let croppedMinY = rectInWindow.minY + insetVertical
        let croppedMaxY = rectInWindow.maxY - insetVertical
        guard croppedMaxX > croppedMinX + 2, croppedMaxY > croppedMinY + 2 else {
            return 0
        }

        let x0 = max(0, min(pxW - 1, Int((croppedMinX * scaleX).rounded())))
        let x1 = max(x0 + 1, min(pxW, Int((croppedMaxX * scaleX).rounded())))
        let y0 = max(0, min(pxH - 1, Int(((winH - croppedMaxY) * scaleY).rounded())))
        let y1 = max(y0 + 1, min(pxH, Int(((winH - croppedMinY) * scaleY).rounded())))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
        let rawBuffer = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)

        // Estimate the dominant pill/row background luminance via a 32-bin histogram mode.
        var bins = [Int](repeating: 0, count: 32)
        var binSums = [Double](repeating: 0.0, count: 32)
        for y in y0..<y1 {
            for x in x0..<x1 {
                let offset = (y * pxW + x) * 4
                let r = Double(rawBuffer[offset]) / 255.0
                let g = Double(rawBuffer[offset + 1]) / 255.0
                let b = Double(rawBuffer[offset + 2]) / 255.0
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                let idx = max(0, min(31, Int(lum * 32.0)))
                bins[idx] += 1
                binSums[idx] += lum
            }
        }
        guard let dominantBin = bins.indices.max(by: { bins[$0] < bins[$1] }),
              bins[dominantBin] > 0 else {
            return 0
        }
        let backgroundLum = binSums[dominantBin] / Double(bins[dominantBin])

        var contrastingCount = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let offset = (y * pxW + x) * 4
                let r = Double(rawBuffer[offset]) / 255.0
                let g = Double(rawBuffer[offset + 1]) / 255.0
                let b = Double(rawBuffer[offset + 2]) / 255.0
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                if abs(lum - backgroundLum) >= minLuminanceDelta {
                    contrastingCount += 1
                }
            }
        }
        return contrastingCount
    }
}
#endif
