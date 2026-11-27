import BobClipCore
import Darwin
import Foundation
import os

/// Errors thrown by `LocalHTTPServer`.
public enum LocalHTTPServerError: Error, Sendable, Equatable {
    case noAvailablePort(ClosedRange<UInt16>)
    case socketCreationFailed(Int32)
    case listenFailed(Int32)
}

/// JSON payload returned by `GET /health`.
public struct HealthResponsePayload: Codable, Sendable, Equatable {
    public var application: String
    public var releaseChannel: String
    public var releaseEdition: String
    public var versionString: String
    public var versionNumber: Int
    public var osVersion: String
    public var hardwareModel: String
    public var uptimeSeconds: Double

    public init(
        application: String,
        releaseChannel: String,
        releaseEdition: String,
        versionString: String,
        versionNumber: Int,
        osVersion: String,
        hardwareModel: String,
        uptimeSeconds: Double
    ) {
        self.application = application
        self.releaseChannel = releaseChannel
        self.releaseEdition = releaseEdition
        self.versionString = versionString
        self.versionNumber = versionNumber
        self.osVersion = osVersion
        self.hardwareModel = hardwareModel
        self.uptimeSeconds = uptimeSeconds
    }
}

/// Loopback IPv4 HTTP server serving `/health`, `/callback/<ext_id>/<method>`, `/icon`, and `/parse_config`.
public final class LocalHTTPServer: @unchecked Sendable {
    public static let defaultPortRange: ClosedRange<UInt16> = 58906...58915
    public static let allInterfacesDefaultKey = "HttpServerAllInterfaces"
    public static let enableTestServerDefaultKey = "EnableTestServer"

    public typealias ParseConfigHandler = @Sendable (String) async throws -> Data

    private struct ServerState {
        var listenFD: Int32 = -1
        var acceptSource: DispatchSourceRead?
        var port: UInt16?
        var bindAddress: String = "127.0.0.1"
        var startedAt: Date?
    }

    private let portRange: ClosedRange<UInt16>
    private let userDefaults: UserDefaults
    private let releaseChannel: String
    private let releaseEdition: String
    private let iconRenderer: (any IconRendering)?
    private let authCallbackCoordinator: (any AuthCallbackCoordinating)?
    private let parseConfigHandler: ParseConfigHandler?

    private let state = OSAllocatedUnfairLock(initialState: ServerState())
    private let acceptQueue = DispatchQueue(label: "com.bobclip.platform.http.accept", qos: .utility)
    private let ioQueue = DispatchQueue(
        label: "com.bobclip.platform.http.io",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init(
        portRange: ClosedRange<UInt16> = LocalHTTPServer.defaultPortRange,
        userDefaults: UserDefaults = .standard,
        releaseChannel: String = "release",
        releaseEdition: String = "standard",
        iconRenderer: (any IconRendering)? = nil,
        authCallbackCoordinator: (any AuthCallbackCoordinating)? = nil,
        parseConfigHandler: ParseConfigHandler? = nil
    ) {
        self.portRange = portRange
        self.userDefaults = userDefaults
        self.releaseChannel = releaseChannel
        self.releaseEdition = releaseEdition
        self.iconRenderer = iconRenderer
        self.authCallbackCoordinator = authCallbackCoordinator
        self.parseConfigHandler = parseConfigHandler
    }

    deinit {
        stop()
    }

    public var isRunning: Bool {
        state.withLock { $0.listenFD >= 0 && $0.port != nil }
    }

    public var boundPort: UInt16? {
        state.withLock { $0.port }
    }

    public var boundHost: String {
        state.withLock { $0.bindAddress }
    }

    public var baseURL: URL? {
        guard let port = boundPort else { return nil }
        let host = boundHost == "0.0.0.0" ? "127.0.0.1" : boundHost
        return URL(string: "http://\(host):\(port)")
    }

    /// Starts the HTTP server on the first available port in `portRange`.
    @discardableResult
    public func start() throws -> UInt16 {
        if let existingPort = boundPort {
            return existingPort
        }

        let allInterfaces = userDefaults.bool(forKey: Self.allInterfacesDefaultKey)
        let bindAddress = allInterfaces ? "0.0.0.0" : "127.0.0.1"
        let addrValue = allInterfaces ? INADDR_ANY : INADDR_LOOPBACK

        for port in portRange {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else {
                throw LocalHTTPServerError.socketCreationFailed(errno)
            }

            var reuse: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
            var noSigPipe: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: addrValue.bigEndian)

            let bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            if bindResult != 0 {
                Darwin.close(fd)
                continue
            }

            if Darwin.listen(fd, SOMAXCONN) != 0 {
                let err = errno
                Darwin.close(fd)
                throw LocalHTTPServerError.listenFailed(err)
            }

            let flags = fcntl(fd, F_GETFL, 0)
            if flags >= 0 {
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
            source.setEventHandler { [weak self] in
                self?.acceptPendingConnections(listenFD: fd)
            }
            source.setCancelHandler {
                Darwin.close(fd)
            }

            state.withLock { s in
                s.listenFD = fd
                s.acceptSource = source
                s.port = port
                s.bindAddress = bindAddress
                s.startedAt = Date()
            }

            source.resume()
            return port
        }

        throw LocalHTTPServerError.noAvailablePort(portRange)
    }

    /// Stops the HTTP server and closes the listening socket.
    public func stop() {
        let sourceToCancel: DispatchSourceRead? = state.withLock { s in
            let src = s.acceptSource
            s.acceptSource = nil
            s.listenFD = -1
            s.port = nil
            s.startedAt = nil
            return src
        }
        sourceToCancel?.cancel()
    }

    // MARK: - CORS Validation

    /// Strict CORS rule: allow ONLY `http://localhost:<port>` or the extension portal origin.
    public static func isAllowedCORSOrigin(_ origin: String) -> Bool {
        let trimmed = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "https://www.popclip.app" {
            return true
        }
        let prefix = "http://localhost:"
        guard trimmed.hasPrefix(prefix) else {
            return false
        }
        let portPart = String(trimmed.dropFirst(prefix.count))
        guard !portPart.isEmpty,
              portPart.allSatisfy(\.isASCII),
              portPart.allSatisfy(\.isNumber),
              let portNum = UInt16(portPart),
              portNum > 0 else {
            return false
        }
        return true
    }

    // MARK: - Socket Accept & Request Handling

    private func acceptPendingConnections(listenFD: Int32) {
        while true {
            var clientAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &addrLen)
                }
            }
            if clientFD < 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN {
                    break
                }
                break
            }

            let clientFlags = fcntl(clientFD, F_GETFL, 0)
            if clientFlags >= 0 {
                _ = fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
            }
            var noSigPipe: Int32 = 1
            setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            ioQueue.async { [weak self] in
                guard let self else {
                    Darwin.close(clientFD)
                    return
                }
                guard let request = Self.readHTTPRequest(from: clientFD) else {
                    Self.writeResponseAndClose(
                        HTTPResponse(statusCode: 400, statusText: "Bad Request", body: Data("Bad Request".utf8)),
                        to: clientFD
                    )
                    return
                }
                Task {
                    let response = await self.route(request)
                    Self.writeResponseAndClose(response, to: clientFD)
                }
            }
        }
    }

    // MARK: - HTTP Parsing & Routing

    private struct HTTPRequest: Sendable {
        let method: String
        let rawTarget: String
        let headers: [String: String]
        let body: Data

        func header(_ name: String) -> String? {
            headers[name.lowercased()]
        }
    }

    private struct HTTPResponse: Sendable {
        var statusCode: Int
        var statusText: String
        var headers: [(String, String)] = []
        var body: Data = Data()
    }

    private func route(_ request: HTTPRequest) async -> HTTPResponse {
        let components = URLComponents(string: request.rawTarget)
        let path = components?.path ?? "/"
        let queryItems = components?.queryItems ?? []

        if path == "/health" {
            return handleHealth(request: request)
        }

        if path.hasPrefix("/callback/") {
            guard request.method == "GET" else {
                return methodNotAllowed()
            }
            return await handleCallback(path: path, queryItems: queryItems, rawTarget: request.rawTarget)
        }

        if path == "/icon" {
            guard request.method == "GET" else {
                return methodNotAllowed()
            }
            return await handleIcon(queryItems: queryItems)
        }

        if path == "/parse_config" {
            guard request.method == "GET" else {
                return methodNotAllowed()
            }
            return await handleParseConfig(queryItems: queryItems)
        }

        return HTTPResponse(
            statusCode: 404,
            statusText: "Not Found",
            headers: [("Content-Type", "text/plain; charset=utf-8")],
            body: Data("Not Found".utf8)
        )
    }

    private func handleHealth(request: HTTPRequest) -> HTTPResponse {
        guard request.method == "GET" || request.method == "OPTIONS" else {
            return methodNotAllowed()
        }

        var headers: [(String, String)] = []
        if let origin = request.header("Origin"), Self.isAllowedCORSOrigin(origin) {
            headers.append(("Access-Control-Allow-Origin", origin))
            headers.append(("Access-Control-Allow-Private-Network", "true"))
            if request.method == "OPTIONS" {
                headers.append(("Access-Control-Allow-Methods", "GET, OPTIONS"))
                headers.append(("Access-Control-Allow-Headers", "*"))
            }
        }

        if request.method == "OPTIONS" {
            return HTTPResponse(statusCode: 204, statusText: "No Content", headers: headers, body: Data())
        }

        let startedAt = state.withLock { $0.startedAt } ?? Date()
        let uptime = max(0, Date().timeIntervalSince(startedAt))
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let osVersionString = "\(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)"

        let payload = HealthResponsePayload(
            application: AppInfo.appName,
            releaseChannel: releaseChannel,
            releaseEdition: releaseEdition,
            versionString: AppInfo.version,
            versionNumber: Int(AppInfo.buildNumber) ?? 1,
            osVersion: osVersionString,
            hardwareModel: Self.readHardwareModel(),
            uptimeSeconds: uptime
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = (try? encoder.encode(payload)) ?? Data("{}".utf8)
        headers.append(("Content-Type", "application/json; charset=utf-8"))
        return HTTPResponse(statusCode: 200, statusText: "OK", headers: headers, body: body)
    }

    private func handleCallback(
        path: String,
        queryItems: [URLQueryItem],
        rawTarget: String
    ) async -> HTTPResponse {
        // Expect `/callback/<ext_id>/<method>`
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 3, parts[0] == "callback" else {
            let html = AuthResponseTemplate.render(
                title: "Invalid Callback",
                message: "The callback URL path is incomplete.",
                instruction: "Expected /callback/<extension_id>/<method>.",
                info: path
            )
            return HTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                headers: [("Content-Type", "text/html; charset=utf-8")],
                body: Data(html.utf8)
            )
        }

        let extID = parts[1].removingPercentEncoding ?? parts[1]
        let method = parts[2].removingPercentEncoding ?? parts[2]
        var queryDict: [String: String] = [:]
        for item in queryItems {
            queryDict[item.name] = item.value ?? ""
        }

        let port = boundPort ?? 0
        let sourceURL = URL(string: "http://127.0.0.1:\(port)\(rawTarget)")
        let payload = AuthCallbackPayload(
            extensionIdentifier: extID,
            method: method,
            queryItems: queryDict,
            rawData: nil,
            sourceURL: sourceURL
        )

        let responseModel: AuthCallbackResponse
        if let coordinator = authCallbackCoordinator {
            do {
                responseModel = try await coordinator.handleAuthCallback(payload)
            } catch {
                responseModel = AuthCallbackResponse(
                    succeeded: false,
                    title: "Authorization Failed",
                    message: error.localizedDescription,
                    instruction: "Please return to BobClip and try again.",
                    info: extID
                )
            }
        } else if let err = queryDict["error"], !err.isEmpty {
            responseModel = AuthCallbackResponse(
                succeeded: false,
                title: "Authorization Failed",
                message: queryDict["error_description"] ?? "Authorization failed (\(err)).",
                instruction: "Please return to BobClip and try again.",
                info: extID
            )
        } else {
            responseModel = AuthCallbackResponse(
                succeeded: true,
                title: "Authorization Complete",
                message: "Authorization received for \(extID).",
                instruction: "You can close this browser tab and return to BobClip.",
                info: method
            )
        }

        let html = AuthResponseTemplate.render(
            title: responseModel.title,
            message: responseModel.message,
            instruction: responseModel.instruction,
            info: responseModel.info
        )
        return HTTPResponse(
            statusCode: responseModel.succeeded ? 200 : 400,
            statusText: responseModel.succeeded ? "OK" : "Bad Request",
            headers: [("Content-Type", "text/html; charset=utf-8")],
            body: Data(html.utf8)
        )
    }

    private func handleIcon(queryItems: [URLQueryItem]) async -> HTTPResponse {
        let query = Dictionary(queryItems.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, latest in latest })
        guard let rawSpecifier = query["specifier"], !rawSpecifier.isEmpty else {
            return HTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Missing specifier query parameter.".utf8)
            )
        }

        let colorParam = query["color"]
        let fastParam = (query["fast"] ?? "").lowercased()
        let isFast = fastParam == "1" || fastParam == "true" || fastParam == "yes"
        let requestedHeight = Double(query["height"] ?? "") ?? 24.0
        let height = min(512.0, max(1.0, requestedHeight))

        let specifier: IconSpecifier
        do {
            specifier = try HTTPServerIconSpecifierParser.parse(specifier: rawSpecifier, color: colorParam)
        } catch HTTPServerIconParseError.disallowedLocalFile {
            return HTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Local file icon specifiers are not permitted.".utf8)
            )
        } catch {
            return HTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Invalid icon specifier.".utf8)
            )
        }

        if case .localFile = specifier {
            return HTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Local file icon specifiers are not permitted.".utf8)
            )
        }

        guard let iconRenderer else {
            return HTTPResponse(
                statusCode: 404,
                statusText: "Not Found",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Icon renderer unavailable.".utf8)
            )
        }

        do {
            let targetSize = ScreenSize(width: height, height: height)
            let scaleFactor = isFast ? 1.0 : 2.0
            guard let rendered = try await iconRenderer.renderIcon(
                specifier,
                targetSize: targetSize,
                scaleFactor: scaleFactor
            ) else {
                return HTTPResponse(
                    statusCode: 404,
                    statusText: "Not Found",
                    headers: [("Content-Type", "text/plain; charset=utf-8")],
                    body: Data("Icon not found.".utf8)
                )
            }

            let sizeLabel = "\(Int(rendered.size.width))x\(Int(rendered.size.height))"
            let colorMode = rendered.isTemplate ? "template" : "color"
            let contentType: String = switch rendered.format {
            case .png: "image/png"
            case .pdf: "application/pdf"
            case .svg: "image/svg+xml"
            }

            // Deliberately emit NO CORS headers on /icon.
            let headers: [(String, String)] = [
                ("Content-Type", contentType),
                ("Cache-Control", "public,max-age=1"),
                ("X-Icon-Image-Status", "ok"),
                ("X-Icon-Image-Size", sizeLabel),
                ("X-Icon-Color-Mode", colorMode),
                ("X-Icon-Generator", AppInfo.appName)
            ]
            return HTTPResponse(statusCode: 200, statusText: "OK", headers: headers, body: rendered.imageData)
        } catch {
            return HTTPResponse(
                statusCode: 500,
                statusText: "Internal Server Error",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Failed to render icon.".utf8)
            )
        }
    }

    private func handleParseConfig(queryItems: [URLQueryItem]) async -> HTTPResponse {
        let enabled = userDefaults.bool(forKey: Self.enableTestServerDefaultKey)
        guard enabled else {
            return HTTPResponse(
                statusCode: 404,
                statusText: "Not Found",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("Not Found".utf8)
            )
        }

        let query = Dictionary(queryItems.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, latest in latest })
        let input = query["config"] ?? query["snippet"] ?? query["data"] ?? ""

        guard let parseConfigHandler else {
            return HTTPResponse(
                statusCode: 404,
                statusText: "Not Found",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data("No parse_config handler registered.".utf8)
            )
        }

        do {
            let outputData = try await parseConfigHandler(input)
            return HTTPResponse(
                statusCode: 200,
                statusText: "OK",
                headers: [("Content-Type", "application/json; charset=utf-8")],
                body: outputData
            )
        } catch {
            return HTTPResponse(
                statusCode: 400,
                statusText: "Bad Request",
                headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data(error.localizedDescription.utf8)
            )
        }
    }

    private func methodNotAllowed() -> HTTPResponse {
        HTTPResponse(
            statusCode: 405,
            statusText: "Method Not Allowed",
            headers: [("Content-Type", "text/plain; charset=utf-8")],
            body: Data("Method Not Allowed".utf8)
        )
    }

    // MARK: - Low-Level HTTP Wire I/O

    private static func readHTTPRequest(from fd: Int32) -> HTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let headerTerminator = Data("\r\n\r\n".utf8)
        let maxHeaderBytes = 64 * 1024

        var headerEndRange: Range<Data.Index>?
        while headerEndRange == nil && buffer.count < maxHeaderBytes {
            let bytesRead = Darwin.read(fd, &chunk, chunk.count)
            if bytesRead > 0 {
                buffer.append(chunk, count: bytesRead)
                headerEndRange = buffer.range(of: headerTerminator)
            } else if bytesRead == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }

        guard let range = headerEndRange,
              let headerString = String(data: buffer[..<range.lowerBound], encoding: .utf8) else {
            return nil
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        let bodyStart = range.upperBound
        let contentLength = min(1024 * 1024, max(0, Int(headers["content-length"] ?? "0") ?? 0))
        var bodyData = Data(buffer[bodyStart...])
        while bodyData.count < contentLength {
            let remaining = contentLength - bodyData.count
            let toRead = min(remaining, chunk.count)
            let bytesRead = Darwin.read(fd, &chunk, toRead)
            if bytesRead > 0 {
                bodyData.append(chunk, count: bytesRead)
            } else if bytesRead < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        if bodyData.count > contentLength {
            bodyData = bodyData.prefix(contentLength)
        }

        return HTTPRequest(method: method, rawTarget: rawTarget, headers: headers, body: bodyData)
    }

    private static func writeResponseAndClose(_ response: HTTPResponse, to fd: Int32) {
        defer { Darwin.close(fd) }

        var raw = "HTTP/1.1 \(response.statusCode) \(response.statusText)\r\n"
        var hasContentLength = false
        var hasConnection = false
        for (name, value) in response.headers {
            let lower = name.lowercased()
            if lower == "content-length" { hasContentLength = true }
            if lower == "connection" { hasConnection = true }
            let sanitizedVal = value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            raw += "\(name): \(sanitizedVal)\r\n"
        }
        if !hasContentLength {
            raw += "Content-Length: \(response.body.count)\r\n"
        }
        if !hasConnection {
            raw += "Connection: close\r\n"
        }
        raw += "\r\n"

        var fullPayload = Data(raw.utf8)
        fullPayload.append(response.body)

        fullPayload.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < fullPayload.count {
                let written = Darwin.write(fd, basePtr.advanced(by: totalWritten), fullPayload.count - totalWritten)
                if written > 0 {
                    totalWritten += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    private static func readHardwareModel() -> String {
        var size: size_t = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else {
            return "Mac"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else {
            return "Mac"
        }
        let end = buffer.firstIndex(of: 0) ?? buffer.count
        let bytes = buffer[..<end].map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
