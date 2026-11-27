import BobClipCore
import Darwin
import Foundation
import XCTest
@testable import PlatformServices

private struct MockIconRenderer: IconRendering {
    let pngPayload: Data

    func renderIcon(
        _ specifier: IconSpecifier,
        targetSize: ScreenSize,
        scaleFactor: Double
    ) async throws -> RenderedIcon? {
        if case .localFile = specifier {
            XCTFail("Local file specifier must be blocked before invoking IconRendering.")
            return nil
        }
        return RenderedIcon(
            imageData: pngPayload,
            format: .png,
            isTemplate: !specifier.modifiers.preserveColor,
            size: ScreenSize(width: targetSize.width * scaleFactor, height: targetSize.height * scaleFactor)
        )
    }
}

final class LocalHTTPServerTests: XCTestCase {
    private func makeEphemeralDefaults() throws -> (UserDefaults, String) {
        let suite = "com.bobclip.tests.http.\(UUID().uuidString)"
        let ud = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (ud, suite)
    }

    func testDefaultPortRangeCountAndPortFallback() throws {
        XCTAssertEqual(LocalHTTPServer.defaultPortRange, 58906...58915)
        XCTAssertEqual(LocalHTTPServer.defaultPortRange.count, 10)

        let (defaults, suite) = try makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        // Occupy the first port in a test range to verify automatic fallback to the next port.
        let testRange: ClosedRange<UInt16> = 59100...59109
        let blockerFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(blockerFD, 0)
        defer { if blockerFD >= 0 { Darwin.close(blockerFD) } }

        var reuse: Int32 = 1
        setsockopt(blockerFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = testRange.lowerBound.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(blockerFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(blockerFD, 1), 0)

        let server = LocalHTTPServer(portRange: testRange, userDefaults: defaults)
        defer { server.stop() }
        let selectedPort = try server.start()
        XCTAssertEqual(selectedPort, testRange.lowerBound + 1)
        XCTAssertEqual(server.boundHost, "127.0.0.1")

        // Verify HttpServerAllInterfaces switches bind address to 0.0.0.0
        defaults.set(true, forKey: LocalHTTPServer.allInterfacesDefaultKey)
        let allIfServer = LocalHTTPServer(portRange: 59110...59119, userDefaults: defaults)
        defer { allIfServer.stop() }
        _ = try allIfServer.start()
        XCTAssertEqual(allIfServer.boundHost, "0.0.0.0")
    }

    func testHealthEndpointAndStrictCORS() async throws {
        let (defaults, suite) = try makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let server = LocalHTTPServer(
            portRange: 59120...59129,
            userDefaults: defaults,
            releaseChannel: "beta",
            releaseEdition: "oss"
        )
        let port = try server.start()
        defer { server.stop() }

        let healthURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/health"))

        // Allowed localhost:<port> origin
        var reqLocalhost = URLRequest(url: healthURL)
        reqLocalhost.setValue("http://localhost:5173", forHTTPHeaderField: "Origin")
        let (data1, resp1) = try await URLSession.shared.data(for: reqLocalhost)
        let http1 = try XCTUnwrap(resp1 as? HTTPURLResponse)
        XCTAssertEqual(http1.statusCode, 200)
        XCTAssertEqual(http1.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), "http://localhost:5173")
        XCTAssertEqual(http1.value(forHTTPHeaderField: "Access-Control-Allow-Private-Network"), "true")
        XCTAssertTrue((http1.value(forHTTPHeaderField: "Content-Type") ?? "").contains("application/json"))

        let payload = try JSONDecoder().decode(HealthResponsePayload.self, from: data1)
        XCTAssertEqual(payload.application, "BobClip")
        XCTAssertEqual(payload.releaseChannel, "beta")
        XCTAssertEqual(payload.releaseEdition, "oss")
        XCTAssertFalse(payload.versionString.isEmpty)
        XCTAssertGreaterThanOrEqual(payload.versionNumber, 1)
        XCTAssertFalse(payload.osVersion.isEmpty)
        XCTAssertFalse(payload.hardwareModel.isEmpty)
        XCTAssertGreaterThanOrEqual(payload.uptimeSeconds, 0)

        // Allowed compatibility portal origin on OPTIONS preflight
        var reqPortalOrigin = URLRequest(url: healthURL)
        reqPortalOrigin.httpMethod = "OPTIONS"
        reqPortalOrigin.setValue("https://www.popclip.app", forHTTPHeaderField: "Origin")
        let (_, resp2) = try await URLSession.shared.data(for: reqPortalOrigin)
        let http2 = try XCTUnwrap(resp2 as? HTTPURLResponse)
        XCTAssertEqual(http2.statusCode, 204)
        XCTAssertEqual(http2.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), "https://www.popclip.app")
        XCTAssertEqual(http2.value(forHTTPHeaderField: "Access-Control-Allow-Private-Network"), "true")

        // Disallowed origins must NOT receive CORS headers
        for badOrigin in ["https://evil.com", "http://localhost.evil.com:3000", "http://localhost:evil"] {
            var reqBad = URLRequest(url: healthURL)
            reqBad.setValue(badOrigin, forHTTPHeaderField: "Origin")
            let (_, respBad) = try await URLSession.shared.data(for: reqBad)
            let httpBad = try XCTUnwrap(respBad as? HTTPURLResponse)
            XCTAssertEqual(httpBad.statusCode, 200)
            XCTAssertNil(httpBad.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
            XCTAssertNil(httpBad.value(forHTTPHeaderField: "Access-Control-Allow-Private-Network"))
        }
    }

    func testIconEndpointPNGAndLocalFileBlocked() async throws {
        let (defaults, suite) = try makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let server = LocalHTTPServer(
            portRange: 59130...59139,
            userDefaults: defaults,
            iconRenderer: MockIconRenderer(pngPayload: fakePNG)
        )
        let port = try server.start()
        defer { server.stop() }

        // Valid /icon request with Origin header must still omit CORS headers
        let iconURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/icon?specifier=symbol:star.fill&color=preserve&fast=false&height=32"))
        var request = URLRequest(url: iconURL)
        request.setValue("http://localhost:3000", forHTTPHeaderField: "Origin")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(data, fakePNG)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "image/png")
        XCTAssertEqual(http.value(forHTTPHeaderField: "Cache-Control"), "public,max-age=1")
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-Icon-Image-Status"), "ok")
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-Icon-Image-Size"), "64x64")
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-Icon-Color-Mode"), "color")
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-Icon-Generator"), "BobClip")
        XCTAssertNil(http.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
        XCTAssertNil(http.value(forHTTPHeaderField: "Access-Control-Allow-Private-Network"))

        // Local file specifiers and traversal attempts must be blocked (prefix, suffix, or bare asset path)
        let blockedSpecifiers = [
            "file:/etc/passwd",
            "localfile:/etc/passwd",
            "/etc/passwd",
            "~/secret.png",
            "../etc/passwd",
            "circle%20file:/etc/passwd",
            "circle%20/etc/passwd",
            "icon.svg%20circle"
        ]
        for badSpec in blockedSpecifiers {
            let badURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/icon?specifier=\(badSpec)"))
            let (_, badResp) = try await URLSession.shared.data(from: badURL)
            let badHTTP = try XCTUnwrap(badResp as? HTTPURLResponse)
            XCTAssertTrue(
                badHTTP.statusCode == 400 || badHTTP.statusCode == 404,
                "Expected 400/404 for blocked specifier \(badSpec), got \(badHTTP.statusCode)"
            )
        }
    }

    func testIconSpecifierParserSuffixAndExtendedModifiers() throws {
        // Suffix modifiers formatted by UISystem.IconSpecifierParser
        let parsed = try HTTPServerIconSpecifierParser.parseDetailed(
            specifier: #"symbol:star circle filled strike monospaced preserve color flip x flip y scale(1.5) rotate(45) #FF5500 badge(NEW)"#
        )
        guard case .symbol(let name, let mods) = parsed.specifier else {
            return XCTFail("Expected .symbol specifier")
        }
        XCTAssertEqual(name, "star")
        XCTAssertEqual(mods.shape, .circle)
        XCTAssertTrue(mods.isFilled)
        XCTAssertTrue(mods.preserveColor)
        XCTAssertFalse(mods.isMonochrome) // monospaced != monochrome!
        XCTAssertTrue(mods.flipHorizontal)
        XCTAssertTrue(mods.flipVertical)
        XCTAssertEqual(mods.scale, 1.5)
        XCTAssertEqual(mods.rotationDegrees, 45)
        XCTAssertEqual(mods.badgeText, "NEW")
        XCTAssertTrue(parsed.isStrikethrough)
        XCTAssertTrue(parsed.isMonospaced)
        XCTAssertEqual(parsed.colorHex, "#FF5500")

        // Explicit `monochrome` sets isMonochrome = true
        let monoSpec = try HTTPServerIconSpecifierParser.parse(specifier: "iconify:mdi:home monochrome")
        XCTAssertTrue(monoSpec.modifiers.isMonochrome)

        // Suffix `file:` must still be blocked
        XCTAssertThrowsError(try HTTPServerIconSpecifierParser.parse(specifier: "circle file:/tmp/icon.svg")) { err in
            XCTAssertEqual(err as? HTTPServerIconParseError, .disallowedLocalFile)
        }
    }

    func testCallbackAndParseConfigRoutes() async throws {
        let (defaults, suite) = try makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let coordinator = DefaultAuthCallbackCoordinator()
        coordinator.registerHandler(for: "com.example.oauth") { payload in
            AuthCallbackResponse(
                succeeded: true,
                title: "Connected",
                message: "Code \(payload.queryItems["code"] ?? "") received for <script>.",
                instruction: "Close tab now.",
                info: payload.method ?? ""
            )
        }

        let server = LocalHTTPServer(
            portRange: 59140...59149,
            userDefaults: defaults,
            authCallbackCoordinator: coordinator,
            parseConfigHandler: { config in
                Data("{\"parsed\":\(config.count)}".utf8)
            }
        )
        let port = try server.start()
        defer { server.stop() }

        // /callback/<ext_id>/<method>
        let callbackURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/callback/com.example.oauth/auth?code=abc123"))
        let (cbData, cbResp) = try await URLSession.shared.data(from: callbackURL)
        let cbHTTP = try XCTUnwrap(cbResp as? HTTPURLResponse)
        XCTAssertEqual(cbHTTP.statusCode, 200)
        XCTAssertTrue((cbHTTP.value(forHTTPHeaderField: "Content-Type") ?? "").contains("text/html"))
        let html = try XCTUnwrap(String(data: cbData, encoding: .utf8))
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(html.contains("Connected"))
        XCTAssertTrue(html.contains("Code abc123 received for &lt;script&gt;."))
        XCTAssertTrue(html.contains("Close tab now."))
        XCTAssertTrue(html.contains("auth"))

        // /parse_config disabled by default -> 404
        let parseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/parse_config?config=hello"))
        let (_, disabledResp) = try await URLSession.shared.data(from: parseURL)
        XCTAssertEqual((disabledResp as? HTTPURLResponse)?.statusCode, 404)

        // Enable EnableTestServer -> 200 JSON
        defaults.set(true, forKey: LocalHTTPServer.enableTestServerDefaultKey)
        let (enabledData, enabledResp) = try await URLSession.shared.data(from: parseURL)
        XCTAssertEqual((enabledResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(data: enabledData, encoding: .utf8), "{\"parsed\":5}")

        // Unknown route -> 404; POST /health -> 405
        let missingURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/does-not-exist"))
        let (_, missingResp) = try await URLSession.shared.data(from: missingURL)
        XCTAssertEqual((missingResp as? HTTPURLResponse)?.statusCode, 404)

        var postHealth = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/health")))
        postHealth.httpMethod = "POST"
        let (_, methodResp) = try await URLSession.shared.data(for: postHealth)
        XCTAssertEqual((methodResp as? HTTPURLResponse)?.statusCode, 405)
    }
}
