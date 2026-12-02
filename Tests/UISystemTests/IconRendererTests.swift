import AppKit
import BobClipCore
import XCTest
@testable import UISystem

final class IconRendererTests: XCTestCase {
    private static let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    func testRenderSFSymbolWithModifiersProducesValidPNG() async throws {
        let renderer = IconRenderer()
        let rendered = try await renderer.renderIcon(
            specifierString: "symbol:star circle filled strike flip x rotate(45) scale(0.9) #FF3B30",
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )

        let icon = try XCTUnwrap(rendered)
        XCTAssertEqual(icon.format, .png)
        XCTAssertFalse(icon.isTemplate)
        XCTAssertEqual(icon.imageData.prefix(8), Self.pngHeader)

        let decoded = try XCTUnwrap(NSImage(data: icon.imageData))
        XCTAssertGreaterThan(decoded.size.width, 0)
        XCTAssertGreaterThan(decoded.size.height, 0)
        XCTAssertTrue(hasVisiblePixels(pngData: icon.imageData))
    }

    private func hasVisiblePixels(pngData: Data) -> Bool {
        guard let rep = NSBitmapImageRep(data: pngData), let ptr = rep.bitmapData else {
            return false
        }
        let byteCount = rep.bytesPerRow * rep.pixelsHigh
        for index in stride(from: 3, to: byteCount, by: 4) where ptr[index] > 0 {
            return true
        }
        return false
    }

    func testRenderMonogramMonospacedAndBundleFallback() async throws {
        let renderer = IconRenderer()
        let monogram = try await renderer.renderIcon(
            specifierString: "text:ABC monospaced square",
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        let monogramIcon = try XCTUnwrap(monogram)
        XCTAssertTrue(monogramIcon.isTemplate)
        XCTAssertEqual(monogramIcon.imageData.prefix(8), Self.pngHeader)
        XCTAssertNotNil(NSImage(data: monogramIcon.imageData))

        let bundle = try await renderer.renderIcon(
            .bundle(path: "copy", modifiers: IconModifier(shape: .search)),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        let bundleIcon = try XCTUnwrap(bundle)
        XCTAssertEqual(bundleIcon.imageData.prefix(8), Self.pngHeader)
        XCTAssertNotNil(NSImage(data: bundleIcon.imageData))
    }

    func testRenderDataURIAndIconifyWithMemoryAndDiskCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IconRendererCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><path fill=\"currentColor\" d=\"M12 2L2 22h20z\"/></svg>"
        let svgData = Data(svg.utf8)

        actor FetchCounter {
            var count = 0
            func increment() -> Int {
                count += 1
                return count
            }
        }
        let counter = FetchCounter()

        let renderer = IconRenderer(
            cacheDirectory: tempDir,
            transport: { request in
                _ = await counter.increment()
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (svgData, response)
            }
        )

        let first = try await renderer.renderIcon(
            .iconify(name: "mdi:triangle"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.imageData.prefix(8), Self.pngHeader)

        // Second render hits memory cache without triggering another fetch
        let second = try await renderer.renderIcon(
            .iconify(name: "mdi:triangle"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        XCTAssertNotNil(second)
        let fetchCount = await counter.count
        XCTAssertEqual(fetchCount, 1)

        // New renderer instance should hit disk cache without network
        let secondRenderer = IconRenderer(
            cacheDirectory: tempDir,
            transport: { _ in
                XCTFail("Expected disk cache hit without network request")
                throw IconRenderError.networkFailed("Unexpected network call")
            }
        )
        let diskCached = try await secondRenderer.renderIcon(
            .iconify(name: "mdi:triangle"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        XCTAssertNotNil(diskCached)

        // Data URI SVG
        let b64 = svgData.base64EncodedString()
        let dataUriRendered = try await renderer.renderIcon(
            .dataURI("data:image/svg+xml;base64,\(b64)"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        XCTAssertEqual(dataUriRendered?.imageData.prefix(8), Self.pngHeader)
    }

    func testRejectsUntrustedLocalFileWithoutPackageBaseURLAndPathTraversal() async throws {
        let rendererNoBase = IconRenderer(packageBaseURL: nil)
        do {
            _ = try await rendererNoBase.renderIcon(
                .localFile(path: "icon.svg"),
                targetSize: ScreenSize(width: 24, height: 24),
                scaleFactor: 2.0
            )
            XCTFail("Expected untrustedLocalFile error")
        } catch let error as IconRenderError {
            XCTAssertEqual(error, .untrustedLocalFile)
        }

        let tempPackage = FileManager.default.temporaryDirectory
            .appendingPathComponent("TestPkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempPackage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPackage) }

        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"10\"/></svg>"
        let iconFile = tempPackage.appendingPathComponent("valid.svg")
        try Data(svg.utf8).write(to: iconFile)

        let rendererWithBase = IconRenderer(packageBaseURL: tempPackage)
        let validResult = try await rendererWithBase.renderIcon(
            .localFile(path: "valid.svg"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        XCTAssertNotNil(validResult)

        // Traversal outside package must be rejected
        do {
            _ = try await rendererWithBase.renderIcon(
                .localFile(path: "../outside.svg"),
                targetSize: ScreenSize(width: 24, height: 24),
                scaleFactor: 2.0
            )
            XCTFail("Expected untrustedLocalFile on path traversal")
        } catch let error as IconRenderError {
            XCTAssertEqual(error, .untrustedLocalFile)
        }

        // In-memory PackageAssetLoader supports localFile & bundle files while rejecting traversal
        let assetLoader: PackageAssetLoader = { path in
            path == "custom.svg" ? Data(svg.utf8) : nil
        }
        let inMemoryRendered = try await rendererNoBase.renderIcon(
            ParsedIconSpecifier(specifier: .localFile(path: "custom.svg")),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0,
            packageAssetLoaderOverride: assetLoader
        )
        XCTAssertNotNil(inMemoryRendered)
        XCTAssertEqual(inMemoryRendered?.imageData.prefix(8), Self.pngHeader)

        let bundleRendered = try await rendererNoBase.renderIcon(
            ParsedIconSpecifier(specifier: .bundle(path: "custom.svg")),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0,
            packageAssetLoaderOverride: assetLoader
        )
        XCTAssertNotNil(bundleRendered)

        do {
            _ = try await rendererNoBase.renderIcon(
                ParsedIconSpecifier(specifier: .localFile(path: "../custom.svg")),
                targetSize: ScreenSize(width: 24, height: 24),
                scaleFactor: 2.0,
                packageAssetLoaderOverride: assetLoader
            )
            XCTFail("Expected untrustedLocalFile on in-memory path traversal")
        } catch let error as IconRenderError {
            XCTAssertEqual(error, .untrustedLocalFile)
        }
    }

    func testBlocksHttpIconsByDefaultAndAllowsWhenEnabled() async throws {
        let suiteName = "BobClipIconRendererTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let svgData = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><rect width=\"24\" height=\"24\"/></svg>".utf8)
        let url = URL(string: "https://example.com/icon.svg")!

        let defaultRenderer = IconRenderer(
            userDefaults: defaults,
            transport: { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (svgData, response)
            }
        )

        do {
            _ = try await defaultRenderer.renderIcon(.http(url), targetSize: ScreenSize(width: 24, height: 24), scaleFactor: 2.0)
            XCTFail("Expected httpIconsDisabled by default")
        } catch let error as IconRenderError {
            XCTAssertEqual(error, .httpIconsDisabled)
        }

        defaults.set(true, forKey: "EnableHttpIcons")
        let enabledResult = try await defaultRenderer.renderIcon(.http(url), targetSize: ScreenSize(width: 24, height: 24), scaleFactor: 2.0)
        XCTAssertNotNil(enabledResult)
        XCTAssertEqual(enabledResult?.imageData.prefix(8), Self.pngHeader)
    }

    func testSpellingLatinABCIconRendersTemplatePNGWithDottedUnderlineDistinctFromPlainABC() async throws {
        let renderer = IconRenderer()
        let dotted = try await renderer.renderIcon(
            .symbol(name: "textformat.abc.dottedunderline"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )
        let plain = try await renderer.renderIcon(
            .symbol(name: "textformat.abc"),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0
        )

        let dottedIcon = try XCTUnwrap(dotted)
        let plainIcon = try XCTUnwrap(plain)
        XCTAssertTrue(dottedIcon.isTemplate)
        XCTAssertTrue(plainIcon.isTemplate)
        XCTAssertEqual(dottedIcon.imageData.prefix(8), Self.pngHeader)
        XCTAssertEqual(plainIcon.imageData.prefix(8), Self.pngHeader)
        XCTAssertTrue(hasVisiblePixels(pngData: dottedIcon.imageData))
        XCTAssertTrue(hasVisiblePixels(pngData: plainIcon.imageData))
        XCTAssertNotEqual(
            dottedIcon.imageData,
            plainIcon.imageData,
            "Dotted-underline abc icon must visually differ from plain abc icon"
        )
        XCTAssertTrue(IconRenderer.isCustomRenderedSymbol("textformat.abc.dottedunderline"))
        XCTAssertTrue(IconRenderer.isCustomRenderedSymbol("textformat.abc"))
        XCTAssertFalse(IconRenderer.isCustomRenderedSymbol("magnifyingglass"))

        let spellingItem = LayoutItemModel(
            kind: .action,
            canonical: "app.bobclip.builtin.spelling",
            sortKey: 8
        )
        let renderedSettingsIcon = await MainActor.run {
            let vm = SettingsViewModel()
            return vm.renderImmediateItemIcon(for: spellingItem, pointSize: 16)
        }
        let unwrappedSettingsIcon = try XCTUnwrap(renderedSettingsIcon)
        XCTAssertTrue(unwrappedSettingsIcon.isTemplate)
    }
}
