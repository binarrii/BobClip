import AppKit
import BobClipCore
import SwiftUI

/// Parsed block-level Markdown element for software update release notes.
public enum ReleaseNotesBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case bulletItem(text: String)
    case paragraph(text: String)
}

/// Lightweight, deterministic block-level Markdown parser for GitHub release notes.
public enum ReleaseNotesMarkdownParser: Sendable {
    public static func parse(_ markdown: String) -> [ReleaseNotesBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [ReleaseNotesBlock] = []
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(text: joined))
            }
            paragraphBuffer.removeAll(keepingCapacity: true)
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if let (level, headingText) = parseHeading(trimmed) {
                flushParagraph()
                if !headingText.isEmpty {
                    blocks.append(.heading(level: level, text: headingText))
                }
                continue
            }

            if let bulletText = parseBullet(trimmed) {
                flushParagraph()
                if !bulletText.isEmpty {
                    blocks.append(.bulletItem(text: bulletText))
                }
                continue
            }

            paragraphBuffer.append(trimmed)
        }

        flushParagraph()
        return blocks
    }

    private static func parseHeading(_ line: String) -> (Int, String)? {
        if line.hasPrefix("### ") {
            return (3, String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces))
        }
        if line.hasPrefix("## ") {
            return (2, String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces))
        }
        if line.hasPrefix("# ") {
            return (1, String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    private static func parseBullet(_ line: String) -> String? {
        if line.hasPrefix("- ") {
            return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        if line.hasPrefix("* ") {
            return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        if line.hasPrefix("• ") {
            return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        if line.hasPrefix("•"), line.count > 1 {
            return String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}

/// Native SwiftUI Markdown renderer displaying release notes inside a bordered scrollable pane.
public struct ReleaseNotesMarkdownView: View {
    public let markdown: String
    public var onOpenURL: (@MainActor @Sendable (URL) -> Void)?

    @ObservedObject private var l10n = LocalizationStore.shared

    public init(
        markdown: String,
        onOpenURL: (@MainActor @Sendable (URL) -> Void)? = nil
    ) {
        self.markdown = markdown
        self.onOpenURL = onOpenURL
    }

    private var blocks: [ReleaseNotesBlock] {
        ReleaseNotesMarkdownParser.parse(markdown)
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                if blocks.isEmpty {
                    Text(l10n.t("update.release_notes_empty"))
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                        blockView(block)
                            .padding(.top, topSpacing(for: index, block: block))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(
            Rectangle()
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )
        .environment(\.openURL, OpenURLAction { url in
            if let onOpenURL {
                onOpenURL(url)
                return .handled
            }
            return .systemAction
        })
    }

    private func topSpacing(for index: Int, block: ReleaseNotesBlock) -> CGFloat {
        guard index > 0 else { return 0 }
        let previous = blocks[index - 1]
        switch block {
        case .heading(let level, _):
            switch level {
            case 1: return 14
            case 2: return 12
            default: return 12
            }
        case .bulletItem:
            if case .bulletItem = previous {
                return 4
            }
            return 8
        case .paragraph:
            return 10
        }
    }

    @ViewBuilder
    private func blockView(_ block: ReleaseNotesBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineText(text, font: headingFont(for: level))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .bulletItem(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                inlineText(text, font: .system(size: 13))
                    .foregroundColor(.primary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 14)

        case .paragraph(let text):
            inlineText(text, font: .system(size: 13))
                .foregroundColor(.primary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1:
            return .system(size: 20, weight: .bold)
        case 2:
            return .system(size: 16, weight: .bold)
        default:
            return .system(size: 13.5, weight: .semibold)
        }
    }

    private func inlineText(_ raw: String, font: Font) -> Text {
        if let attributed = Self.makeInlineAttributedString(raw) {
            return Text(attributed).font(font)
        }
        return Text(raw).font(font)
    }

    internal static func makeInlineAttributedString(_ raw: String) -> AttributedString? {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        guard var attributed = try? AttributedString(markdown: raw, options: options) else {
            return nil
        }

        for run in attributed.runs {
            let range = run.range
            if run.link != nil {
                attributed[range].foregroundColor = Color(nsColor: .linkColor)
                attributed[range].underlineStyle = .single
            }
            if let presentation = run.inlinePresentationIntent,
               presentation.contains(.code) {
                attributed[range].font = .system(size: 12, design: .monospaced)
                attributed[range].backgroundColor = Color.secondary.opacity(0.12)
            }
        }
        return attributed
    }
}
