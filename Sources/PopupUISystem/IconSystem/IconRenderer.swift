import AppKit
import BobClipCore
import CoreGraphics
import CoreText
import Foundation
import os

/// Errors thrown while resolving or rendering icon assets.
public enum IconRenderError: Error, Sendable, Equatable {
    case httpIconsDisabled
    case untrustedLocalFile
    case invalidSpecifier(String)
    case invalidDataURI
    case unsupportedImageData
    case networkFailed(String)
}

/// Transport abstraction for downloading remote SVGs/images cleanly in production and unit tests.
public typealias IconFetchTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Safe relative-path lookup closure for in-memory extension package assets (e.g. CoreData-backed bundles).
public typealias PackageAssetLoader = @Sendable (_ relativePath: String) -> Data?

/// Sendable wrapper around `UserDefaults` lookup for reading `EnableHttpIcons`.
private final class HttpIconsPolicyReader: @unchecked Sendable {
    private let userDefaults: UserDefaults
    private let explicitOverride: Bool?

    init(userDefaults: UserDefaults, explicitOverride: Bool?) {
        self.userDefaults = userDefaults
        self.explicitOverride = explicitOverride
    }

    var isHttpIconsEnabled: Bool {
        if let explicitOverride {
            return explicitOverride
        }
        return userDefaults.bool(forKey: "EnableHttpIcons")
    }
}

/// Renders `IconSpecifier` and `ParsedIconSpecifier` assets into PNG `RenderedIcon` payloads
/// and AppKit `NSImage` instances for UI controls and the `/icon` local HTTP server.
public final class IconRenderer: IconRendering, Sendable {
    private let packageBaseURL: URL?
    private let packageAssetLoader: PackageAssetLoader?
    private let policyReader: HttpIconsPolicyReader
    private let cacheDirectory: URL?
    private let transport: IconFetchTransport
    private let memoryCache = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])
    private let maxMemoryCacheEntries: Int

    public init(
        packageBaseURL: URL? = nil,
        packageAssetLoader: PackageAssetLoader? = nil,
        userDefaults: UserDefaults = .standard,
        allowHttpIcons: Bool? = nil,
        cacheDirectory: URL? = nil,
        transport: IconFetchTransport? = nil,
        maxMemoryCacheEntries: Int = 256
    ) {
        self.packageBaseURL = packageBaseURL
        self.packageAssetLoader = packageAssetLoader
        self.policyReader = HttpIconsPolicyReader(userDefaults: userDefaults, explicitOverride: allowHttpIcons)
        self.cacheDirectory = cacheDirectory
        self.transport = transport ?? Self.defaultTransport
        self.maxMemoryCacheEntries = max(8, maxMemoryCacheEntries)
    }

    public func clearMemoryCache() {
        memoryCache.withLock { $0.removeAll() }
    }

    // MARK: - IconRendering Protocol

    public func renderIcon(
        _ specifier: IconSpecifier,
        targetSize: ScreenSize,
        scaleFactor: Double
    ) async throws -> RenderedIcon? {
        try await renderIcon(
            ParsedIconSpecifier(specifier: specifier),
            targetSize: targetSize,
            scaleFactor: scaleFactor
        )
    }

    // MARK: - Extended Public API

    /// Renders a `ParsedIconSpecifier` into PNG `RenderedIcon` data.
    public func renderIcon(
        _ parsed: ParsedIconSpecifier,
        targetSize: ScreenSize = ScreenSize(width: 24, height: 24),
        scaleFactor: Double = 2.0,
        tintColorHex: String? = nil,
        packageBaseURLOverride: URL? = nil,
        packageAssetLoaderOverride: PackageAssetLoader? = nil
    ) async throws -> RenderedIcon? {
        var effective = parsed
        if let tintColorHex, let normalized = IconSpecifierParser.normalizeHexColor(tintColorHex) {
            effective.extra.colorHex = normalized
        }

        let source = try await resolveSource(
            effective.specifier,
            extra: effective.extra,
            packageBaseURL: packageBaseURLOverride ?? packageBaseURL,
            packageAssetLoader: packageAssetLoaderOverride ?? packageAssetLoader
        )

        let pngData = try renderToPNGData(
            source: source,
            modifiers: effective.modifiers,
            extra: effective.extra,
            targetSize: targetSize,
            scaleFactor: scaleFactor
        )

        let isTemplate = !effective.modifiers.preserveColor && effective.extra.colorHex == nil
        return RenderedIcon(
            imageData: pngData,
            format: .png,
            isTemplate: isTemplate,
            size: targetSize
        )
    }

    /// Parses and renders a raw specifier string.
    public func renderIcon(
        specifierString: String,
        targetSize: ScreenSize = ScreenSize(width: 24, height: 24),
        scaleFactor: Double = 2.0,
        tintColorHex: String? = nil,
        packageBaseURLOverride: URL? = nil,
        packageAssetLoaderOverride: PackageAssetLoader? = nil
    ) async throws -> RenderedIcon? {
        guard let parsed = IconSpecifierParser.parse(specifierString) else {
            throw IconRenderError.invalidSpecifier(specifierString)
        }
        return try await renderIcon(
            parsed,
            targetSize: targetSize,
            scaleFactor: scaleFactor,
            tintColorHex: tintColorHex,
            packageBaseURLOverride: packageBaseURLOverride,
            packageAssetLoaderOverride: packageAssetLoaderOverride
        )
    }

    /// Renders a specifier directly into an `NSImage` for AppKit/SwiftUI surfaces.
    @MainActor
    public func renderNSImage(
        _ parsed: ParsedIconSpecifier,
        pointSize: CGFloat = 24,
        scaleFactor: CGFloat = 2.0,
        tintColorHex: String? = nil,
        packageBaseURLOverride: URL? = nil,
        packageAssetLoaderOverride: PackageAssetLoader? = nil
    ) async throws -> NSImage? {
        guard let rendered = try await renderIcon(
            parsed,
            targetSize: ScreenSize(width: Double(pointSize), height: Double(pointSize)),
            scaleFactor: Double(scaleFactor),
            tintColorHex: tintColorHex,
            packageBaseURLOverride: packageBaseURLOverride,
            packageAssetLoaderOverride: packageAssetLoaderOverride
        ) else {
            return nil
        }
        guard let image = NSImage(data: rendered.imageData) else {
            return nil
        }
        image.size = NSSize(width: pointSize, height: pointSize)
        image.isTemplate = rendered.isTemplate
        return image
    }

    /// Synchronously renders a `ParsedIconSpecifier` when its backing source is available locally
    /// or already cached in memory/disk. Returns `nil` when an asynchronous network fetch is required.
    public func renderImmediateIcon(
        _ parsed: ParsedIconSpecifier,
        targetSize: ScreenSize = ScreenSize(width: 24, height: 24),
        scaleFactor: Double = 2.0,
        tintColorHex: String? = nil,
        packageBaseURLOverride: URL? = nil,
        packageAssetLoaderOverride: PackageAssetLoader? = nil
    ) throws -> RenderedIcon? {
        var effective = parsed
        if let tintColorHex, let normalized = IconSpecifierParser.normalizeHexColor(tintColorHex) {
            effective.extra.colorHex = normalized
        }

        guard let source = try resolveImmediateSource(
            effective.specifier,
            extra: effective.extra,
            packageBaseURL: packageBaseURLOverride ?? packageBaseURL,
            packageAssetLoader: packageAssetLoaderOverride ?? packageAssetLoader
        ) else {
            return nil
        }

        let pngData = try renderToPNGData(
            source: source,
            modifiers: effective.modifiers,
            extra: effective.extra,
            targetSize: targetSize,
            scaleFactor: scaleFactor
        )

        let isTemplate = !effective.modifiers.preserveColor && effective.extra.colorHex == nil
        return RenderedIcon(
            imageData: pngData,
            format: .png,
            isTemplate: isTemplate,
            size: targetSize
        )
    }

    /// Synchronously renders a local or cached specifier into an `NSImage` for zero-flicker UI rendering.
    @MainActor
    public func renderImmediateNSImage(
        _ parsed: ParsedIconSpecifier,
        pointSize: CGFloat = 24,
        scaleFactor: CGFloat = 2.0,
        tintColorHex: String? = nil,
        packageBaseURLOverride: URL? = nil,
        packageAssetLoaderOverride: PackageAssetLoader? = nil
    ) -> NSImage? {
        guard let rendered = try? renderImmediateIcon(
            parsed,
            targetSize: ScreenSize(width: Double(pointSize), height: Double(pointSize)),
            scaleFactor: Double(scaleFactor),
            tintColorHex: tintColorHex,
            packageBaseURLOverride: packageBaseURLOverride,
            packageAssetLoaderOverride: packageAssetLoaderOverride
        ),
        let image = NSImage(data: rendered.imageData) else {
            return nil
        }
        image.size = NSSize(width: pointSize, height: pointSize)
        image.isTemplate = rendered.isTemplate
        return image
    }

    // MARK: - Source Resolution

    private enum ResolvedSource {
        case imageData(Data)
        case symbolName(String)
        case monogram(String, isMonospaced: Bool)
    }

    private func resolveImmediateSource(
        _ specifier: IconSpecifier,
        extra: IconExtraModifiers,
        packageBaseURL: URL?,
        packageAssetLoader: PackageAssetLoader?
    ) throws -> ResolvedSource? {
        switch specifier {
        case .bundle(let path, _):
            if let safePath = Self.validatedRelativePath(path) {
                if let assetData = packageAssetLoader?(safePath) {
                    return .imageData(assetData)
                }
                if let baseURL = packageBaseURL,
                   let fileURL = try? resolveSafeLocalFileURL(relativePath: safePath, baseURL: baseURL),
                   let data = try? Data(contentsOf: fileURL),
                   !data.isEmpty {
                    return .imageData(data)
                }
            }
            return .symbolName(Self.bundleSymbolName(for: path))

        case .symbol(let name, _):
            return .symbolName(name)

        case .text(let value, _):
            let clamped = String(value.prefix(3))
            return .monogram(clamped, isMonospaced: extra.isMonospaced)

        case .iconify(let name, _):
            let parts = name.split(whereSeparator: { $0 == ":" || $0 == "/" }).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
                throw IconRenderError.invalidSpecifier("iconify:\(name)")
            }
            let cacheKey = "\(parts[0]):\(parts[1])"
            if let cached = memoryCache.withLock({ $0[cacheKey] }) {
                return .imageData(cached)
            }
            if let diskURL = diskCacheURL(for: parts[0], iconName: parts[1]),
               let diskData = try? Data(contentsOf: diskURL),
               !diskData.isEmpty {
                storeInMemoryCache(diskData, forKey: cacheKey)
                return .imageData(diskData)
            }
            return nil

        case .localFile(let path, _):
            guard let safePath = Self.validatedRelativePath(path) else {
                throw IconRenderError.untrustedLocalFile
            }
            if let assetData = packageAssetLoader?(safePath) {
                return .imageData(assetData)
            }
            guard let baseURL = packageBaseURL else {
                throw IconRenderError.untrustedLocalFile
            }
            let fileURL = try resolveSafeLocalFileURL(relativePath: safePath, baseURL: baseURL)
            let data = try Data(contentsOf: fileURL)
            return .imageData(data)

        case .dataURI(let uri, _):
            let data = try decodeDataURI(uri)
            return .imageData(data)

        case .http:
            return nil
        }
    }

    private func resolveSource(
        _ specifier: IconSpecifier,
        extra: IconExtraModifiers,
        packageBaseURL: URL?,
        packageAssetLoader: PackageAssetLoader?
    ) async throws -> ResolvedSource {
        switch specifier {
        case .bundle(let path, _):
            if let safePath = Self.validatedRelativePath(path) {
                if let assetData = packageAssetLoader?(safePath) {
                    return .imageData(assetData)
                }
                if let baseURL = packageBaseURL,
                   let fileURL = try? resolveSafeLocalFileURL(relativePath: safePath, baseURL: baseURL),
                   let data = try? Data(contentsOf: fileURL),
                   !data.isEmpty {
                    return .imageData(data)
                }
            }
            return .symbolName(Self.bundleSymbolName(for: path))

        case .symbol(let name, _):
            return .symbolName(name)

        case .text(let value, _):
            let clamped = String(value.prefix(3))
            return .monogram(clamped, isMonospaced: extra.isMonospaced)

        case .iconify(let name, _):
            let svgData = try await fetchIconifySVG(name: name)
            return .imageData(svgData)

        case .localFile(let path, _):
            guard let safePath = Self.validatedRelativePath(path) else {
                throw IconRenderError.untrustedLocalFile
            }
            if let assetData = packageAssetLoader?(safePath) {
                return .imageData(assetData)
            }
            guard let baseURL = packageBaseURL else {
                throw IconRenderError.untrustedLocalFile
            }
            let fileURL = try resolveSafeLocalFileURL(relativePath: safePath, baseURL: baseURL)
            let data = try Data(contentsOf: fileURL)
            return .imageData(data)

        case .dataURI(let uri, _):
            let data = try decodeDataURI(uri)
            return .imageData(data)

        case .http(let url, _):
            guard policyReader.isHttpIconsEnabled else {
                throw IconRenderError.httpIconsDisabled
            }
            let data = try await fetchRemoteAsset(url: url)
            return .imageData(data)
        }
    }

    private static func validatedRelativePath(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~") else {
            return nil
        }
        let parts = trimmed.split(separator: "/").map(String.init)
        guard !parts.contains("..") else { return nil }
        return trimmed
    }

    private func resolveSafeLocalFileURL(relativePath: String, baseURL: URL) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
            throw IconRenderError.untrustedLocalFile
        }
        let resolvedBase = baseURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = resolvedBase.appendingPathComponent(trimmed).standardizedFileURL.resolvingSymlinksInPath()
        let basePath = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : resolvedBase.path + "/"
        guard candidate.path.hasPrefix(basePath) else {
            throw IconRenderError.untrustedLocalFile
        }
        return candidate
    }

    private func fetchIconifySVG(name: String) async throws -> Data {
        let parts = name.split(whereSeparator: { $0 == ":" || $0 == "/" }).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw IconRenderError.invalidSpecifier("iconify:\(name)")
        }
        let cacheKey = "\(parts[0]):\(parts[1])"

        if let cached = memoryCache.withLock({ $0[cacheKey] }) {
            return cached
        }

        if let diskURL = diskCacheURL(for: parts[0], iconName: parts[1]),
           let diskData = try? Data(contentsOf: diskURL),
           !diskData.isEmpty {
            storeInMemoryCache(diskData, forKey: cacheKey)
            return diskData
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.iconify.design"
        components.path = "/\(parts[0])/\(parts[1]).svg"
        guard let url = components.url else {
            throw IconRenderError.invalidSpecifier("iconify:\(name)")
        }

        let data = try await fetchRemoteAsset(url: url)
        storeInMemoryCache(data, forKey: cacheKey)
        if let diskURL = diskCacheURL(for: parts[0], iconName: parts[1]) {
            try? FileManager.default.createDirectory(
                at: diskURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: diskURL, options: .atomic)
        }
        return data
    }

    private func diskCacheURL(for prefix: String, iconName: String) -> URL? {
        guard let cacheDirectory else { return nil }
        let safePrefix = prefix.replacingOccurrences(of: "/", with: "_")
        let safeName = iconName.replacingOccurrences(of: "/", with: "_")
        return cacheDirectory
            .appendingPathComponent(safePrefix, isDirectory: true)
            .appendingPathComponent("\(safeName).svg", isDirectory: false)
    }

    private func storeInMemoryCache(_ data: Data, forKey key: String) {
        memoryCache.withLock { cache in
            if cache.count >= maxMemoryCacheEntries, let firstKey = cache.keys.first {
                cache.removeValue(forKey: firstKey)
            }
            cache[key] = data
        }
    }

    private func fetchRemoteAsset(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await transport(request)
        guard (200..<300).contains(response.statusCode), !data.isEmpty else {
            throw IconRenderError.networkFailed("HTTP \(response.statusCode) for \(url.absoluteString)")
        }
        return data
    }

    private func decodeDataURI(_ uri: String) throws -> Data {
        let normalized = uri.lowercased().hasPrefix("data:") ? uri : "data:\(uri)"
        guard let commaIndex = normalized.firstIndex(of: ",") else {
            throw IconRenderError.invalidDataURI
        }
        let header = String(normalized[normalized.index(normalized.startIndex, offsetBy: 5)..<commaIndex]).lowercased()
        let payload = String(normalized[normalized.index(after: commaIndex)...])

        if header.contains(";base64") {
            let cleaned = payload.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
            guard let decoded = Data(base64Encoded: cleaned) else {
                throw IconRenderError.invalidDataURI
            }
            return decoded
        }

        let decodedString = payload.removingPercentEncoding ?? payload
        guard let data = decodedString.data(using: .utf8) else {
            throw IconRenderError.invalidDataURI
        }
        return data
    }

    // MARK: - CoreGraphics / AppKit Rendering

    private func renderToPNGData(
        source: ResolvedSource,
        modifiers: IconModifier,
        extra: IconExtraModifiers,
        targetSize: ScreenSize,
        scaleFactor: Double
    ) throws -> Data {
        let clampedScale = max(1.0, scaleFactor)
        let widthPt = max(8.0, targetSize.width)
        let heightPt = max(8.0, targetSize.height)
        let pixelWidth = max(1, Int((widthPt * clampedScale).rounded()))
        let pixelHeight = max(1, Int((heightPt * clampedScale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw IconRenderError.unsupportedImageData
        }
        rep.size = NSSize(width: widthPt, height: heightPt)

        guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            throw IconRenderError.unsupportedImageData
        }

        let tintColor = extra.colorHex.flatMap(Self.nsColor(fromHex:))
        let primaryColor = tintColor ?? NSColor.black
        let canvasRect = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        defer { NSGraphicsContext.restoreGraphicsState() }

        let cg = nsContext.cgContext
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)
        cg.interpolationQuality = .high

        // Clear transparent background
        cg.clear(canvasRect)

        // Draw background shape if requested
        let contentBounds = drawShapeAndComputeInnerBounds(
            shape: modifiers.shape,
            isFilled: modifiers.isFilled,
            primaryColor: primaryColor,
            canvasRect: canvasRect,
            in: cg
        )

        // Contrast foreground when inside a filled shape (unless preserveColor is set)
        let glyphColor: NSColor
        if modifiers.shape != nil && modifiers.isFilled && !modifiers.preserveColor {
            glyphColor = NSColor.white
        } else {
            glyphColor = primaryColor
        }

        // Apply transforms for inner glyph
        cg.saveGState()
        let center = CGPoint(x: contentBounds.midX, y: contentBounds.midY)
        let offsetX = Self.resolveOffset(extra.moveX, dimension: widthPt)
        let offsetY = Self.resolveOffset(extra.moveY, dimension: heightPt)

        cg.translateBy(x: center.x + offsetX, y: center.y + offsetY)
        if let rotation = modifiers.rotationDegrees, rotation != 0 {
            cg.rotate(by: CGFloat(-rotation * .pi / 180.0))
        }
        let scale = CGFloat(modifiers.scale ?? 1.0)
        let scaleX = modifiers.flipHorizontal ? -scale : scale
        let scaleY = modifiers.flipVertical ? -scale : scale
        cg.scaleBy(x: scaleX, y: scaleY)
        cg.translateBy(x: -center.x, y: -center.y)

        let drawRect = contentBounds.insetBy(dx: contentBounds.width * 0.08, dy: contentBounds.height * 0.08)

        switch source {
        case .symbolName(let symbolName):
            try drawSymbol(
                name: symbolName,
                isFilled: modifiers.isFilled && modifiers.shape == nil,
                color: glyphColor,
                preserveColor: modifiers.preserveColor,
                in: drawRect
            )

        case .monogram(let text, let isMonospaced):
            drawMonogram(
                text,
                isMonospaced: isMonospaced,
                color: glyphColor,
                in: drawRect
            )

        case .imageData(let data):
            try drawImageData(
                data,
                color: glyphColor,
                preserveColor: modifiers.preserveColor,
                preserveAspect: extra.preserveAspect,
                in: drawRect,
                cg: cg
            )
        }

        cg.restoreGState()

        // Draw strike-through slash over the icon
        if extra.isStrikethrough {
            drawStrikethrough(color: primaryColor, in: canvasRect, cg: cg)
        }

        // Draw optional mini badge
        if let badge = modifiers.badgeText, !badge.isEmpty {
            drawBadge(badge, tint: primaryColor, in: canvasRect)
        }

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw IconRenderError.unsupportedImageData
        }
        return pngData
    }

    private func drawShapeAndComputeInnerBounds(
        shape: IconShape?,
        isFilled: Bool,
        primaryColor: NSColor,
        canvasRect: CGRect,
        in cg: CGContext
    ) -> CGRect {
        guard let shape else {
            return canvasRect
        }

        let inset = max(1.0, min(canvasRect.width, canvasRect.height) * 0.06)
        let shapeRect = canvasRect.insetBy(dx: inset, dy: inset)
        let strokeWidth = max(1.2, min(canvasRect.width, canvasRect.height) * 0.065)

        cg.saveGState()
        cg.setStrokeColor(primaryColor.cgColor)
        cg.setFillColor(primaryColor.cgColor)
        cg.setLineWidth(strokeWidth)

        switch shape {
        case .circle:
            if isFilled {
                cg.fillEllipse(in: shapeRect)
            } else {
                cg.strokeEllipse(in: shapeRect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2))
            }
            cg.restoreGState()
            let innerInset = shapeRect.width * 0.16
            return shapeRect.insetBy(dx: innerInset, dy: innerInset)

        case .square:
            let radius = min(shapeRect.width, shapeRect.height) * 0.22
            let path = CGPath(
                roundedRect: isFilled ? shapeRect : shapeRect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2),
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
            cg.addPath(path)
            if isFilled {
                cg.fillPath()
            } else {
                cg.strokePath()
            }
            cg.restoreGState()
            let innerInset = shapeRect.width * 0.14
            return shapeRect.insetBy(dx: innerInset, dy: innerInset)

        case .search:
            let lensDiameter = min(shapeRect.width, shapeRect.height) * 0.76
            let lensRect = CGRect(
                x: shapeRect.minX,
                y: shapeRect.maxY - lensDiameter,
                width: lensDiameter,
                height: lensDiameter
            )
            if isFilled {
                cg.fillEllipse(in: lensRect)
            } else {
                cg.strokeEllipse(in: lensRect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2))
            }
            cg.setLineCap(.round)
            cg.setLineWidth(strokeWidth * 1.25)
            let handleStart = CGPoint(
                x: lensRect.maxX - lensDiameter * 0.14,
                y: lensRect.minY + lensDiameter * 0.14
            )
            let handleEnd = CGPoint(x: shapeRect.maxX, y: shapeRect.minY)
            cg.move(to: handleStart)
            cg.addLine(to: handleEnd)
            cg.strokePath()
            cg.restoreGState()
            let innerInset = lensDiameter * 0.18
            return lensRect.insetBy(dx: innerInset, dy: innerInset)
        }
    }

    /// Returns `true` for symbol names rendered via custom locale-independent vector glyphs
    /// (e.g. Latin `"abc"` spelling symbols that macOS SF Symbols would otherwise localize to `"甲乙丙"`).
    public static func isCustomRenderedSymbol(_ name: String) -> Bool {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "textformat.abc.dottedunderline", "abc.dottedunderline", "textformat.abc", "abc":
            return true
        default:
            return false
        }
    }

    private func drawSymbol(
        name: String,
        isFilled: Bool,
        color: NSColor,
        preserveColor: Bool,
        in rect: CGRect
    ) throws {
        let normalizedSymbol = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedSymbol == "textformat.abc.dottedunderline" || normalizedSymbol == "abc.dottedunderline" {
            drawLatinABCIcon(withDottedUnderline: true, color: color, in: rect)
            return
        }
        if normalizedSymbol == "textformat.abc" || normalizedSymbol == "abc" {
            drawLatinABCIcon(withDottedUnderline: false, color: color, in: rect)
            return
        }

        let candidateName = isFilled && !name.hasSuffix(".fill") ? "\(name).fill" : name
        guard let baseSymbol = NSImage(systemSymbolName: candidateName, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            // Draw crisp fallback monogram when running with a custom/unrecognized symbol name
            let fallback = String(name.prefix(2)).uppercased()
            drawMonogram(fallback.isEmpty ? "?" : fallback, isMonospaced: false, color: color, in: rect)
            return
        }

        let pointSize = min(rect.width, rect.height) * 0.85
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        let configured = baseSymbol.withSymbolConfiguration(config) ?? baseSymbol
        let fittedRect = Self.aspectFitRect(imageSize: configured.size, in: rect)

        if preserveColor {
            configured.draw(in: fittedRect)
        } else {
            let tinted = Self.tintedImage(configured, color: color)
            tinted.draw(in: fittedRect)
        }
    }

    /// Renders crisp, locale-independent Latin `"abc"` (with optional 5-dot spelling underline)
    /// so macOS Chinese/CJK locales never substitute `"甲乙丙"` for SF Symbols `textformat.abc*`.
    private func drawLatinABCIcon(
        withDottedUnderline: Bool,
        color: NSColor,
        in rect: CGRect
    ) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let minDim = min(rect.width, rect.height)
        var fontSize = max(7.0, minDim * (withDottedUnderline ? 0.58 : 0.64))

        func makeLine(size: CGFloat) -> (line: CTLine, bounds: CGRect) {
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .kern: -size * 0.025
            ]
            let attrStr = NSAttributedString(string: "abc", attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            return (line, bounds)
        }

        var (line, glyphBounds) = makeLine(size: fontSize)
        let maxTextWidth = rect.width * 0.90
        if glyphBounds.width > maxTextWidth, glyphBounds.width > 0 {
            fontSize *= maxTextWidth / glyphBounds.width
            (line, glyphBounds) = makeLine(size: fontSize)
        }

        cg.saveGState()
        defer { cg.restoreGState() }
        cg.textMatrix = .identity

        if withDottedUnderline {
            let dotDiameter = max(1.4, minDim * 0.095)
            let gap = max(1.5, minDim * 0.11)
            let totalHeight = glyphBounds.height + gap + dotDiameter
            let bottomY = rect.midY - totalHeight / 2.0

            let textOrigin = CGPoint(
                x: rect.midX - glyphBounds.midX,
                y: bottomY + dotDiameter + gap - glyphBounds.minY
            )
            cg.textPosition = textOrigin
            CTLineDraw(line, cg)

            let dotCount = 5
            let underlineSpan = max(glyphBounds.width * 0.96, rect.width * 0.72)
            let startCenterX = rect.midX - underlineSpan / 2.0 + dotDiameter / 2.0
            let step = dotCount > 1 ? (underlineSpan - dotDiameter) / CGFloat(dotCount - 1) : 0
            cg.setFillColor(color.cgColor)
            for idx in 0..<dotCount {
                let cx = startCenterX + CGFloat(idx) * step
                let dotRect = CGRect(
                    x: cx - dotDiameter / 2.0,
                    y: bottomY,
                    width: dotDiameter,
                    height: dotDiameter
                )
                cg.fillEllipse(in: dotRect)
            }
        } else {
            let textOrigin = CGPoint(
                x: rect.midX - glyphBounds.midX,
                y: rect.midY - glyphBounds.midY
            )
            cg.textPosition = textOrigin
            CTLineDraw(line, cg)
        }
    }

    private func drawMonogram(
        _ text: String,
        isMonospaced: Bool,
        color: NSColor,
        in rect: CGRect
    ) {
        let count = max(1, text.count)
        let scaleFactor: CGFloat
        switch count {
        case 1: scaleFactor = 0.78
        case 2: scaleFactor = 0.58
        default: scaleFactor = 0.44
        }
        let fontSize = max(6.0, min(rect.width, rect.height) * scaleFactor)
        let font: NSFont
        if isMonospaced {
            font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        } else {
            font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let attrString = NSAttributedString(string: text, attributes: attributes)
        let textSize = attrString.size()
        let drawOrigin = CGPoint(
            x: rect.midX - textSize.width / 2.0,
            y: rect.midY - textSize.height / 2.0
        )
        attrString.draw(at: drawOrigin)
    }

    private func drawImageData(
        _ data: Data,
        color: NSColor,
        preserveColor: Bool,
        preserveAspect: Bool,
        in rect: CGRect,
        cg: CGContext
    ) throws {
        var imageData = data
        if let svgString = String(data: data, encoding: .utf8),
           svgString.lowercased().contains("<svg") {
            let hex = Self.hexString(from: color)
            let replaced = svgString.replacingOccurrences(
                of: "currentColor",
                with: preserveColor ? "#000000" : hex,
                options: .caseInsensitive
            )
            if let updated = replaced.data(using: .utf8) {
                imageData = updated
            }
        }

        guard let image = NSImage(data: imageData), image.size.width > 0, image.size.height > 0 else {
            throw IconRenderError.unsupportedImageData
        }

        let drawRect = Self.aspectFitRect(imageSize: image.size, in: rect)

        if preserveColor {
            image.draw(in: drawRect)
        } else {
            let tinted = Self.tintedImage(image, color: color)
            tinted.draw(in: drawRect)
        }
    }

    private func drawStrikethrough(color: NSColor, in rect: CGRect, cg: CGContext) {
        cg.saveGState()
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(max(1.4, min(rect.width, rect.height) * 0.08))
        cg.setLineCap(.round)
        let inset = min(rect.width, rect.height) * 0.14
        cg.move(to: CGPoint(x: rect.minX + inset, y: rect.minY + inset))
        cg.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY - inset))
        cg.strokePath()
        cg.restoreGState()
    }

    private func drawBadge(_ text: String, tint: NSColor, in rect: CGRect) {
        let badgeHeight = max(8.0, rect.height * 0.36)
        let font = NSFont.systemFont(ofSize: badgeHeight * 0.65, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let label = NSAttributedString(string: String(text.prefix(3)), attributes: attrs)
        let size = label.size()
        let badgeWidth = max(badgeHeight, size.width + 4)
        let badgeRect = CGRect(
            x: rect.maxX - badgeWidth,
            y: rect.minY,
            width: badgeWidth,
            height: badgeHeight
        )
        let path = NSBezierPath(roundedRect: badgeRect, xRadius: badgeHeight / 2, yRadius: badgeHeight / 2)
        tint.setFill()
        path.fill()
        label.draw(at: CGPoint(
            x: badgeRect.midX - size.width / 2,
            y: badgeRect.midY - size.height / 2
        ))
    }

    // MARK: - Helpers

    private static func bundleSymbolName(for bundlePath: String) -> String {
        let key = bundlePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: ".png", with: "")
            .replacingOccurrences(of: ".svg", with: "")
        switch key {
        case "copy": return "doc.on.doc"
        case "cut": return "scissors"
        case "paste": return "doc.on.clipboard"
        case "pasteplain", "paste-plain": return "clipboard"
        case "search", "magnifyingglass": return "magnifyingglass"
        case "openlink", "open-link", "link": return "link"
        case "reveal", "revealfile", "reveal-file", "finder": return "doc.viewfinder"
        case "dictionary", "lookup": return "character.book.closed"
        case "spelling", "spellcheck": return "textformat.abc.dottedunderline"
        case "email", "compose", "composeemail": return "envelope"
        case "folder": return "folder"
        case "settings", "preferences", "gear": return "gearshape"
        case "more", "overflow": return "ellipsis"
        case "back": return "chevron.left"
        case "share": return "square.and.arrow.up"
        default: return key.isEmpty ? "sparkles" : key
        }
    }

    private static func resolveOffset(_ value: Double, dimension: Double) -> CGFloat {
        if abs(value) <= 1.0 {
            return CGFloat(value * dimension)
        }
        return CGFloat(value)
    }

    private static func aspectFitRect(imageSize: NSSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let widthRatio = bounds.width / imageSize.width
        let heightRatio = bounds.height / imageSize.height
        let ratio = min(widthRatio, heightRatio)
        let targetWidth = imageSize.width * ratio
        let targetHeight = imageSize.height * ratio
        return CGRect(
            x: bounds.midX - targetWidth / 2.0,
            y: bounds.midY - targetHeight / 2.0,
            width: targetWidth,
            height: targetHeight
        )
    }

    private static func tintedImage(_ image: NSImage, color: NSColor) -> NSImage {
        let copy = (image.copy() as? NSImage) ?? image
        copy.isTemplate = false
        let result = NSImage(size: copy.size)
        result.lockFocus()
        let rect = NSRect(origin: .zero, size: copy.size)
        copy.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        result.unlockFocus()
        return result
    }

    public static func nsColor(fromHex hex: String) -> NSColor? {
        guard let normalized = IconSpecifierParser.normalizeHexColor(hex) else { return nil }
        let digits = String(normalized.dropFirst())
        guard let value = UInt64(digits, radix: 16) else { return nil }

        if digits.count == 6 {
            let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
            let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
            let b = CGFloat(value & 0x0000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        }
        if digits.count == 8 {
            let r = CGFloat((value & 0xFF000000) >> 24) / 255.0
            let g = CGFloat((value & 0x00FF0000) >> 16) / 255.0
            let b = CGFloat((value & 0x0000FF00) >> 8) / 255.0
            let a = CGFloat(value & 0x000000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
        return nil
    }

    private static func hexString(from color: NSColor) -> String {
        let converted = color.usingColorSpace(.sRGB) ?? color
        let r = Int((converted.redComponent * 255.0).rounded())
        let g = Int((converted.greenComponent * 255.0).rounded())
        let b = Int((converted.blueComponent * 255.0).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }

    private static let defaultTransport: IconFetchTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw IconRenderError.networkFailed("Non-HTTP response")
        }
        return (data, httpResponse)
    }
}
