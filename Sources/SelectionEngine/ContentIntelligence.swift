import AppKit
import BobClipCore
import Foundation

/// Structured result produced by ``ContentIntelligence/analyze(text:html:rtfData:denyFormatting:)``.
public struct ContentAnalysisResult: Sendable, Equatable, Hashable {
    public var extracted: ExtractedData
    public var stats: TextStats
    public var hasFormatting: Bool
    public var sanitizedHTML: String?
    public var sanitizedRTFData: Data?
    public var wasTruncatedForAnalysis: Bool

    public init(
        extracted: ExtractedData,
        stats: TextStats,
        hasFormatting: Bool,
        sanitizedHTML: String? = nil,
        sanitizedRTFData: Data? = nil,
        wasTruncatedForAnalysis: Bool = false
    ) {
        self.extracted = extracted
        self.stats = stats
        self.hasFormatting = hasFormatting
        self.sanitizedHTML = sanitizedHTML
        self.sanitizedRTFData = sanitizedRTFData
        self.wasTruncatedForAnalysis = wasTruncatedForAnalysis
    }
}

/// Clean-room content analysis, entity extraction, and format conversion utilities
/// with strict ReDoS-safe length guards.
public enum ContentIntelligence: Sendable {
    /// Maximum character/UTF-16 slice length processed by regex/entity detectors (50 KiB).
    public static let maxTextProcessingLength = 50 * 1024

    /// Maximum character length inspected for inline snippet detection.
    public static let maxSnippetLength = 5_000

    /// Non-HTTP(S) URL schemes recognized by BobClip content extraction.
    public static let supportedNonHttpSchemes: Set<String> = [
        "evernote",
        "omnifocus",
        "spotify",
        "ftp",
        "bluesky",
        "hook",
        "craftdocs",
        "x-devonthink-item",
        "kmtrigger",
        "message",
        "lt",
        "mailto",
        "dict",
        "file"
    ]

    private static let nonHttpSchemeRegex: NSRegularExpression = {
        // Bounded linear character classes; safe against catastrophic backtracking.
        let pattern = #"(?:^|(?<![A-Za-z0-9+.\-/@]))([A-Za-z][A-Za-z0-9+.\-]{0,31}):(?://[^\s<>"'\)\]]+|[^\s<>"'\)\]]+)"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let emailRegex: NSRegularExpression = {
        let pattern = #"(?:^|(?<![A-Za-z0-9._%+\-:/]))([A-Za-z0-9][A-Za-z0-9._%+\-]{0,63}@[A-Za-z0-9][A-Za-z0-9.\-]{0,253}\.[A-Za-z]{2,24})(?![A-Za-z0-9._%+\-])"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let quotedPathRegex: NSRegularExpression = {
        let pattern = #"["']((?:~/|/)[^"'\r\n]{1,1024})["']"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let unquotedPathRegex: NSRegularExpression = {
        let pattern = #"(?:^|(?<=[\s(\[{=,:;]))((?:~/|/)[^\s<>"'`)\]},;]{1,1024})"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let formattingHTMLTagRegex: NSRegularExpression = {
        let pattern = #"<(?:b|strong|i|em|u|s|strike|del|ins|mark|sub|sup|code|pre|blockquote|h[1-6]|ul|ol|li|a|table|thead|tbody|tr|th|td|font)\b|style\s*="#
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - Length Guards

    /// Truncates `text` to `maxLength` characters (default ``maxTextProcessingLength``) for safe parsing.
    public static func boundedText(_ text: String, maxLength: Int = maxTextProcessingLength) -> String {
        guard maxLength > 0 else { return "" }
        if text.count <= maxLength {
            return text
        }
        return String(text.prefix(maxLength))
    }

    /// Returns `true` when `text` is within ``maxSnippetLength`` (5000 chars) and contains an extension snippet header.
    public static func isSnippetCandidate(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= maxSnippetLength else { return false }
        return text.range(of: "#bobclip", options: [.caseInsensitive]) != nil
            || text.range(of: "#popclip", options: [.caseInsensitive]) != nil
    }

    // MARK: - Full Analysis

    /// Runs entity extraction, text measurement, and formatting detection over a captured selection.
    public static func analyze(
        text: String,
        html: String? = nil,
        rtfData: Data? = nil,
        denyFormatting: Bool = false
    ) -> ContentAnalysisResult {
        let wasTruncated = text.count > maxTextProcessingLength
        let extracted = extractData(from: text)
        let textStats = stats(for: text)

        let sanitizedHTML = denyFormatting ? nil : html
        let sanitizedRTF = denyFormatting ? nil : rtfData
        let formatting = detectFormatting(
            html: sanitizedHTML,
            rtfData: sanitizedRTF,
            denyFormatting: denyFormatting
        )

        return ContentAnalysisResult(
            extracted: extracted,
            stats: textStats,
            hasFormatting: formatting,
            sanitizedHTML: sanitizedHTML,
            sanitizedRTFData: sanitizedRTF,
            wasTruncatedForAnalysis: wasTruncated
        )
    }

    /// Computes ``TextStats`` safely without excessive allocations on multi-megabyte inputs.
    public static func stats(for text: String) -> TextStats {
        if text.count <= maxTextProcessingLength {
            return TextStats(text: text)
        }

        let bounded = boundedText(text)
        let boundedStats = TextStats(text: bounded)
        let lineCount = text.reduce(into: 1) { count, character in
            if character.isNewline { count += 1 }
        }
        let containsNewlines = lineCount > 1
        let isWhitespaceOnly = boundedStats.isWhitespaceOnly && !SelectionContext.containsVisibleText(text)

        return TextStats(
            characterCount: text.count,
            trimmedCharacterCount: isWhitespaceOnly ? 0 : text.count,
            wordCount: boundedStats.wordCount,
            lineCount: text.isEmpty ? 0 : lineCount,
            isWhitespaceOnly: isWhitespaceOnly,
            containsNewlines: containsNewlines
        )
    }

    // MARK: - Entity Extraction

    /// Extracts HTTP/HTTPS URLs, custom-scheme URLs, email addresses, filesystem paths,
    /// and whether the entire trimmed selection is a single URL.
    public static func extractData(from rawText: String) -> ExtractedData {
        let text = boundedText(rawText)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ExtractedData()
        }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        var httpUrls: [URL] = []
        var seenHttpUrls = Set<String>()
        var nonHttpUrls: [URL] = []
        var seenNonHttpUrls = Set<String>()
        var emails: [String] = []
        var seenEmails = Set<String>()
        var paths: [String] = []
        var seenPaths = Set<String>()

        var occupiedRanges: [NSRange] = []
        var wholeTextURLCandidate: (url: URL, rawMatch: String)?

        // 1. Detect supported custom non-HTTP URLs first so NSDataDetector doesn't misinterpret
        //    scheme bodies or paths inside them.
        for match in nonHttpSchemeRegex.matches(in: text, options: [], range: fullRange) {
            guard match.numberOfRanges >= 2 else { continue }
            let scheme = nsText.substring(with: match.range(at: 1)).lowercased()
            guard supportedNonHttpSchemes.contains(scheme) else { continue }

            let rawToken = nsText.substring(with: match.range)
            let cleanedToken = trimTrailingURLPunctuation(rawToken)
            guard let url = parseURL(cleanedToken) else { continue }

            let key = url.absoluteString
            if seenNonHttpUrls.insert(key).inserted {
                nonHttpUrls.append(url)
            }
            occupiedRanges.append(match.range)

            if cleanedToken == trimmed && wholeTextURLCandidate == nil {
                wholeTextURLCandidate = (url, cleanedToken)
            }
        }

        // 2. Use Foundation NSDataDetector on the bounded slice for HTTP/HTTPS URLs & mailto links.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, options: [], range: fullRange) {
                guard let detectedURL = match.url else { continue }
                let rawMatched = nsText.substring(with: match.range)
                let cleanedMatched = trimTrailingURLPunctuation(rawMatched)
                let scheme = detectedURL.scheme?.lowercased() ?? ""

                // NSDataDetector turns bare emails ("a@b.com") into "mailto:a@b.com".
                // Bare emails belong in `emails`, NOT `nonHttpUrls`.
                if scheme == "mailto" {
                    let hasExplicitScheme = cleanedMatched.lowercased().hasPrefix("mailto:")
                    if !hasExplicitScheme {
                        let emailCandidate = stripMailtoPrefix(detectedURL.absoluteString)
                        if !emailCandidate.isEmpty, seenEmails.insert(emailCandidate.lowercased()).inserted {
                            emails.append(emailCandidate)
                        }
                        occupiedRanges.append(match.range)
                        continue
                    } else {
                        if seenNonHttpUrls.insert(detectedURL.absoluteString).inserted {
                            nonHttpUrls.append(detectedURL)
                        }
                        occupiedRanges.append(match.range)
                        continue
                    }
                }

                if overlaps(match.range, withAny: occupiedRanges) {
                    continue
                }

                if scheme == "http" || scheme == "https" {
                    let finalURL: URL
                    if cleanedMatched != rawMatched,
                       let reparsed = parseURL(ensureHTTPSchemeIfMissing(cleanedMatched, fallbackScheme: scheme)) {
                        finalURL = reparsed
                    } else {
                        finalURL = detectedURL
                    }

                    if seenHttpUrls.insert(finalURL.absoluteString).inserted {
                        httpUrls.append(finalURL)
                    }
                    occupiedRanges.append(match.range)

                    if cleanedMatched == trimmed {
                        wholeTextURLCandidate = (finalURL, cleanedMatched)
                    }
                } else if supportedNonHttpSchemes.contains(scheme) {
                    if seenNonHttpUrls.insert(detectedURL.absoluteString).inserted {
                        nonHttpUrls.append(detectedURL)
                    }
                    occupiedRanges.append(match.range)

                    if cleanedMatched == trimmed {
                        wholeTextURLCandidate = (detectedURL, cleanedMatched)
                    }
                }
            }
        }

        // 3. Extract email addresses (including inside mailto: if explicitly formed).
        for match in emailRegex.matches(in: text, options: [], range: fullRange) {
            guard match.numberOfRanges >= 2 else { continue }
            let matchRange = match.range(at: 1)
            let candidate = nsText.substring(with: matchRange)
            // Skip if part of an HTTP(S) URL userinfo or path (unless mailto:).
            if let httpRange = occupiedRanges.first(where: { NSIntersectionRange($0, matchRange).length > 0 }) {
                let encompassing = nsText.substring(with: httpRange).lowercased()
                if encompassing.hasPrefix("http://") || encompassing.hasPrefix("https://") || encompassing.hasPrefix("ftp://") {
                    continue
                }
            }
            if seenEmails.insert(candidate.lowercased()).inserted {
                emails.append(candidate)
            }
            occupiedRanges.append(matchRange)
        }

        // 4. Mask out URLs and emails before scanning filesystem paths so URL path segments
        //    (e.g. "/docs/page" in "https://example.com/docs/page") are never treated as local paths.
        let maskedText = maskRanges(occupiedRanges, in: nsText)
        let maskedNS = maskedText as NSString
        let maskedFullRange = NSRange(location: 0, length: maskedNS.length)

        var pathOccupiedRanges: [NSRange] = []
        for match in quotedPathRegex.matches(in: maskedText, options: [], range: maskedFullRange) {
            guard match.numberOfRanges >= 2 else { continue }
            let pathRange = match.range(at: 1)
            let candidate = maskedNS.substring(with: pathRange)
            guard isPlausibleFilesystemPath(candidate) else { continue }
            if seenPaths.insert(candidate).inserted {
                paths.append(candidate)
            }
            pathOccupiedRanges.append(match.range)
        }

        for match in unquotedPathRegex.matches(in: maskedText, options: [], range: maskedFullRange) {
            guard match.numberOfRanges >= 2 else { continue }
            let pathRange = match.range(at: 1)
            if overlaps(pathRange, withAny: pathOccupiedRanges) {
                continue
            }
            let rawCandidate = maskedNS.substring(with: pathRange)
            let candidate = trimTrailingPathPunctuation(rawCandidate)
            guard isPlausibleFilesystemPath(candidate) else { continue }
            if seenPaths.insert(candidate).inserted {
                paths.append(candidate)
            }
        }

        let totalURLCount = httpUrls.count + nonHttpUrls.count
        let isSingleTrimmedURL: Bool
        if totalURLCount == 1, !trimmed.contains(where: \.isWhitespace) {
            if let candidate = wholeTextURLCandidate {
                isSingleTrimmedURL = candidate.rawMatch == trimmed
            } else {
                isSingleTrimmedURL = false
            }
        } else {
            isSingleTrimmedURL = false
        }

        return ExtractedData(
            urls: httpUrls,
            nonHttpUrls: nonHttpUrls,
            emails: emails,
            paths: paths,
            isUrl: isSingleTrimmedURL
        )
    }

    // MARK: - HTML / RTF / WebArchive Conversion & Formatting

    /// Extracts the main HTML document string from Apple WebArchive property-list data.
    public static func extractHTML(fromWebArchiveData data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            return nil
        }

        guard let mainResource = plist["WebMainResource"] as? [String: Any],
              let resourceData = mainResource["WebResourceData"] as? Data else {
            return nil
        }

        if let mimeType = (mainResource["WebResourceMIMEType"] as? String)?.lowercased(),
           !mimeType.contains("html") && !mimeType.contains("xhtml") && !mimeType.contains("xml") {
            return nil
        }

        let encodingName = mainResource["WebResourceTextEncodingName"] as? String
        return decodeString(data: resourceData, ianaCharsetName: encodingName)
    }

    /// Converts RTF data into an HTML string.
    public static func convertRTFToHTML(_ rtfData: Data) -> String? {
        guard !rtfData.isEmpty else { return nil }
        guard let attributed = try? NSAttributedString(
            data: rtfData,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else {
            return nil
        }
        return exportHTML(from: attributed)
    }

    /// Converts RTFD data into an HTML string.
    public static func convertRTFDToHTML(_ rtfdData: Data) -> String? {
        guard !rtfdData.isEmpty else { return nil }
        guard let attributed = try? NSAttributedString(
            data: rtfdData,
            options: [.documentType: NSAttributedString.DocumentType.rtfd],
            documentAttributes: nil
        ) else {
            return nil
        }
        return exportHTML(from: attributed)
    }

    /// Extracts plain text from RTF data.
    public static func convertRTFToPlainText(_ rtfData: Data) -> String? {
        guard !rtfData.isEmpty else { return nil }
        guard let attributed = try? NSAttributedString(
            data: rtfData,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else {
            return nil
        }
        let text = attributed.string
        return text.isEmpty ? nil : text
    }

    /// Strips HTML markup and decodes common entities into plain text without invoking WebKit.
    public static func stripHTMLToPlainText(_ html: String) -> String {
        let bounded = boundedText(html)
        guard !bounded.isEmpty else { return "" }

        var working = bounded
        // Remove <script> and <style> blocks
        working = working.replacingOccurrences(
            of: #"(?is)<(?:script|style)\b[^>]*>.*?</(?:script|style)>"#,
            with: "",
            options: .regularExpression
        )
        // Convert block/line tags to newlines before stripping remaining tags
        working = working.replacingOccurrences(
            of: #"(?is)<(?:br\s*/?|/p|/div|/li|/tr|/h[1-6])>"#,
            with: "\n",
            options: .regularExpression
        )
        working = working.replacingOccurrences(
            of: #"<[^>]+>"#,
            with: "",
            options: .regularExpression
        )

        let decoded = decodeBasicHTMLEntities(working)
        return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Determines whether captured rich representations carry actual text formatting.
    public static func detectFormatting(
        html: String?,
        rtfData: Data?,
        denyFormatting: Bool = false
    ) -> Bool {
        guard !denyFormatting else { return false }

        if let rtfData, !rtfData.isEmpty {
            if rtfHasRichAttributes(rtfData) {
                return true
            }
        }

        if let html, !html.isEmpty {
            let slice = boundedText(html)
            let range = NSRange(location: 0, length: (slice as NSString).length)
            if formattingHTMLTagRegex.firstMatch(in: slice, options: [], range: range) != nil {
                return true
            }
        }

        return false
    }

    // MARK: - Private Helpers

    private static func exportHTML(from attributed: NSAttributedString) -> String? {
        guard attributed.length > 0 else { return nil }
        let range = NSRange(location: 0, length: attributed.length)
        guard let data = try? attributed.data(
            from: range,
            documentAttributes: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue
            ]
        ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func rtfHasRichAttributes(_ rtfData: Data) -> Bool {
        guard let attributed = try? NSAttributedString(
            data: rtfData,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ), attributed.length > 0 else {
            return false
        }

        var foundRich = false
        let fullRange = NSRange(location: 0, length: min(attributed.length, maxTextProcessingLength))
        attributed.enumerateAttributes(in: fullRange, options: []) { attrs, _, stop in
            if attrs[.link] != nil || attrs[.attachment] != nil {
                foundRich = true
                stop.pointee = true
                return
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 {
                foundRich = true
                stop.pointee = true
                return
            }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
                foundRich = true
                stop.pointee = true
                return
            }
            if let font = attrs[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.bold) || traits.contains(.italic) {
                    foundRich = true
                    stop.pointee = true
                    return
                }
            }
            if let color = attrs[.foregroundColor] as? NSColor,
               let rgb = color.usingColorSpace(.sRGB) {
                let isDefaultBlackOrWhite =
                    (rgb.redComponent < 0.05 && rgb.greenComponent < 0.05 && rgb.blueComponent < 0.05) ||
                    (rgb.redComponent > 0.95 && rgb.greenComponent > 0.95 && rgb.blueComponent > 0.95)
                if !isDefaultBlackOrWhite {
                    foundRich = true
                    stop.pointee = true
                    return
                }
            }
        }

        if !foundRich {
            var runCount = 0
            attributed.enumerateAttributes(in: fullRange, options: []) { _, _, stop in
                runCount += 1
                if runCount > 1 {
                    foundRich = true
                    stop.pointee = true
                }
            }
        }
        return foundRich
    }

    private static func decodeString(data: Data, ianaCharsetName: String?) -> String? {
        if let ianaCharsetName {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(ianaCharsetName as CFString)
            if cfEncoding != kCFStringEncodingInvalidId {
                let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
                if let decoded = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
                    return decoded
                }
            }
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .isoLatin1)
    }

    private static func decodeBasicHTMLEntities(_ text: String) -> String {
        var result = text
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&amp;", "&")
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }

    private static func parseURL(_ raw: String) -> URL? {
        if let url = URL(string: raw) {
            return url
        }
        let allowed = CharacterSet.urlQueryAllowed
            .union(.urlPathAllowed)
            .union(.urlHostAllowed)
            .union(.urlFragmentAllowed)
            .union(CharacterSet(charactersIn: ":"))
        if let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed) {
            return URL(string: encoded)
        }
        return nil
    }

    private static func ensureHTTPSchemeIfMissing(_ raw: String, fallbackScheme: String) -> String {
        if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") {
            return raw
        }
        return "\(fallbackScheme)://\(raw)"
    }

    private static func stripMailtoPrefix(_ raw: String) -> String {
        if raw.lowercased().hasPrefix("mailto:") {
            return String(raw.dropFirst("mailto:".count))
        }
        return raw
    }

    private static func trimTrailingURLPunctuation(_ raw: String) -> String {
        var s = raw
        let trailing: Set<Character> = [".", ",", ";", ":", "!", "?", "\"", "'", ">", "]"]
        while let last = s.last {
            if trailing.contains(last) {
                s.removeLast()
            } else if last == ")" {
                let opens = s.filter { $0 == "(" }.count
                let closes = s.filter { $0 == ")" }.count
                if closes > opens {
                    s.removeLast()
                } else {
                    break
                }
            } else {
                break
            }
        }
        return s
    }

    private static func trimTrailingPathPunctuation(_ raw: String) -> String {
        var s = raw
        let trailing: Set<Character> = [",", ";", ":", "\"", "'", ">", "]"]
        while let last = s.last {
            if trailing.contains(last) {
                s.removeLast()
            } else if last == ")" {
                let opens = s.filter { $0 == "(" }.count
                let closes = s.filter { $0 == ")" }.count
                if closes > opens {
                    s.removeLast()
                } else {
                    break
                }
            } else {
                break
            }
        }
        return s
    }

    private static func isPlausibleFilesystemPath(_ candidate: String) -> Bool {
        guard !candidate.isEmpty else { return false }
        if candidate.hasPrefix("//") { return false }
        if candidate == "/" || candidate == "~/" { return false }
        if candidate.hasPrefix("~/") {
            return candidate.count > 2
        }
        if candidate.hasPrefix("/") {
            let afterSlash = candidate.dropFirst()
            return afterSlash.contains(where: { $0 != "/" })
        }
        return false
    }

    private static func overlaps(_ range: NSRange, withAny ranges: [NSRange]) -> Bool {
        for existing in ranges {
            if NSIntersectionRange(existing, range).length > 0 {
                return true
            }
        }
        return false
    }

    private static func maskRanges(_ ranges: [NSRange], in nsText: NSString) -> String {
        guard !ranges.isEmpty else { return nsText as String }
        let mutable = NSMutableString(string: nsText)
        for range in ranges {
            guard range.location >= 0, NSMaxRange(range) <= mutable.length else { continue }
            let replacement = String(repeating: " ", count: range.length)
            mutable.replaceCharacters(in: range, with: replacement)
        }
        return mutable as String
    }
}
