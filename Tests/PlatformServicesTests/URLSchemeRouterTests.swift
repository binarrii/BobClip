import BobClipCore
import Foundation
import os
import XCTest
@testable import PlatformServices

final class URLSchemeRouterTests: XCTestCase {
    @MainActor
    func testCanHandleSchemes() throws {
        let router = URLSchemeRouter(launchHandler: {})
        XCTAssertTrue(router.canHandle(try XCTUnwrap(URL(string: "bobclip://launch"))))
        XCTAssertTrue(router.canHandle(try XCTUnwrap(URL(string: "popclip://launch"))))
        XCTAssertTrue(router.canHandle(try XCTUnwrap(URL(string: "POPCLIP://register?data=abc"))))
        XCTAssertFalse(router.canHandle(try XCTUnwrap(URL(string: "https://example.com"))))
    }

    @MainActor
    func testLaunchAndRegisterRoutes() async throws {
        let launchCount = OSAllocatedUnfairLock(initialState: 0)
        let router = URLSchemeRouter(launchHandler: {
            launchCount.withLock { $0 += 1 }
        })

        let r1 = try await router.handle(try XCTUnwrap(URL(string: "bobclip://launch")))
        XCTAssertTrue(r1.handled)
        XCTAssertEqual(r1.action, "launch")

        let r2 = try await router.handle(try XCTUnwrap(URL(string: "popclip://launch")))
        XCTAssertTrue(r2.handled)
        XCTAssertEqual(launchCount.withLock { $0 }, 2)

        let reg = try await router.handle(try XCTUnwrap(URL(string: "popclip://register?data=LICENSE-123")))
        XCTAssertTrue(reg.handled)
        XCTAssertEqual(reg.action, "register")
    }

    @MainActor
    func testCallbackRouteVariants() async throws {
        let received = OSAllocatedUnfairLock<[AuthCallbackPayload]>(initialState: [])
        let coordinator = DefaultAuthCallbackCoordinator()
        for ext in ["com.example.modern", "com.example.legacy", "com.example.b64"] {
            coordinator.registerHandler(for: ext) { payload in
                received.withLock { $0.append(payload) }
                return AuthCallbackResponse(succeeded: true, message: "ok:\(payload.extensionIdentifier)")
            }
        }

        let router = URLSchemeRouter(
            authCallbackCoordinator: coordinator,
            launchHandler: {}
        )

        // Modern path form
        let modernURL = try XCTUnwrap(URL(string: "bobclip://callback/com.example.modern/oauth?code=xyz"))
        let resModern = try await router.handle(modernURL)
        XCTAssertTrue(resModern.handled)
        XCTAssertEqual(resModern.action, "callback")
        XCTAssertEqual(resModern.message, "ok:com.example.modern")

        // Legacy compatibility query parameter form
        let legacyURL = try XCTUnwrap(URL(string: "popclip://callback?popclip_ext_id=com.example.legacy&token=tok1"))
        let resLegacy = try await router.handle(legacyURL)
        XCTAssertTrue(resLegacy.handled)
        XCTAssertEqual(resLegacy.message, "ok:com.example.legacy")

        // Base64 ext=<id>&data=<b64> form (URL-safe unpadded)
        let rawPayload = Data("{\"access_token\":\"t123\"}".utf8)
        let urlSafeB64 = rawPayload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let b64URL = try XCTUnwrap(URL(string: "bobclip://callback?ext=com.example.b64&data=\(urlSafeB64)"))
        let resB64 = try await router.handle(b64URL)
        XCTAssertTrue(resB64.handled)

        let payloads = received.withLock { $0 }
        XCTAssertEqual(payloads.count, 3)
        XCTAssertEqual(payloads[0].method, "oauth")
        XCTAssertEqual(payloads[0].queryItems["code"], "xyz")
        XCTAssertEqual(payloads[1].queryItems["token"], "tok1")
        XCTAssertEqual(payloads[2].rawData, rawPayload)
    }

    @MainActor
    func testInstallZipRoute() async throws {
        let capturedZip = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let router = URLSchemeRouter(
            installZipHandler: { data, _ in
                capturedZip.withLock { $0 = data }
                return "MyExtension"
            },
            launchHandler: {}
        )

        let zipBytes = Data([0x50, 0x4B, 0x03, 0x04, 0x01, 0x02, 0x03])
        let b64 = zipBytes.base64EncodedString()
        let url = try XCTUnwrap(URL(string: "bobclip://install-zip?data=\(b64)"))
        let result = try await router.handle(url)
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.action, "install-zip")
        XCTAssertEqual(capturedZip.withLock { $0 }, zipBytes)

        // Unknown route returns handled = false
        let unknown = try await router.handle(try XCTUnwrap(URL(string: "bobclip://unknown-action")))
        XCTAssertFalse(unknown.handled)
        XCTAssertEqual(unknown.action, "unknown-action")
    }
}
