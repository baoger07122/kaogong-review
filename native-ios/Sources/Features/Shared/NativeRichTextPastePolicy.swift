import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum NativeRichTextPastePolicy {
    private struct ContentLine {
        let text: String
        let location: Int
        let precedingBlankLines: Int
    }

    private struct LineBoundary: Hashable {
        let before: String
        let after: String
    }

    static let maximumParagraphSpacing: CGFloat = 4
    static let explicitParagraphSpacing = NSAttributedString.Key("NativeRichTextPasteExplicitParagraphSpacing")
    static let semanticHeadingParagraph = NSAttributedString.Key("NativeRichTextPasteSemanticHeading")
    static let confirmedNaturalParagraph = NSAttributedString.Key("NativeRichTextPasteConfirmedNaturalParagraph")

    private static let emptyHTMLBlock = try? NSRegularExpression(
        pattern: #"(?is)(<(p|div)\b[^>]*>)[ \t\r\n]*(?:<br\b[^>]*>|\x{2028})[ \t\r\n]*(</\2\s*>)"#
    )

    static func importHTML(
        _ data: Data,
        options: [NSAttributedString.DocumentReadingOptionKey: Any]
    ) -> NSMutableAttributedString? {
        guard let source = String(data: data, encoding: .utf8),
              let emptyHTMLBlock,
              emptyHTMLBlock.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) != nil else {
            return try? NSMutableAttributedString(data: data, options: options, documentAttributes: nil)
        }

        // A nonempty placeholder keeps the importer from dropping the whole block.
        let marker = "NativeBlankParagraph\(UUID().uuidString)"
        let protectedHTML = emptyHTMLBlock.stringByReplacingMatches(
            in: source, range: NSRange(source.startIndex..., in: source), withTemplate: "$1\(marker)$3"
        )
        var decodingOptions = options
        decodingOptions[.characterEncoding] = String.Encoding.utf8.rawValue
        guard let result = try? NSMutableAttributedString(
            data: Data(protectedHTML.utf8), options: decodingOptions, documentAttributes: nil
        ) else { return try? NSMutableAttributedString(data: data, options: options, documentAttributes: nil) }

        let text = result.string as NSString
        var end = text.length
        while end > 0 {
            let range = text.range(of: marker, options: .backwards, range: NSRange(location: 0, length: end))
            guard range.location != NSNotFound else { break }
            result.deleteCharacters(in: range)
            end = range.location
        }
        return result
    }

    static func removeOnlyProvenBoundaryNewlines(
        from value: NSMutableAttributedString,
        matching plainText: String
    ) {
        guard value.length > 0, !plainText.isEmpty else { return }

        var attachmentRanges: [NSRange] = []
        value.enumerateAttribute(.attachment, in: NSRange(location: 0, length: value.length)) { attribute, range, _ in
            guard attribute != nil else { return }
            attachmentRanges.append(range)
        }

        let richText = value.string
        let normalizedPlainText = richTextNormalizingLineEndings(plainText)
        let normalizedRichText = richTextNormalizingLineEndings(richText)
        guard !normalizedPlainText.hasPrefix("\n"), !normalizedPlainText.hasSuffix("\n") else { return }
        var leadingLength = 0
        var trailingLength = 0
        for hasLeadingBoundary in [false, true] {
            for hasTrailingBoundary in [false, true] {
                let prefix = hasLeadingBoundary ? "\n" : ""
                let suffix = hasTrailingBoundary ? "\n" : ""
                guard !prefix.isEmpty || !suffix.isEmpty,
                      normalizedRichText == prefix + normalizedPlainText + suffix else { continue }
                leadingLength = hasLeadingBoundary ? (richText.hasPrefix("\r\n") ? 2 : 1) : 0
                trailingLength = hasTrailingBoundary ? (richText.hasSuffix("\r\n") ? 2 : 1) : 0
                break
            }
            if leadingLength > 0 || trailingLength > 0 { break }
        }
        guard leadingLength > 0 || trailingLength > 0 else { return }
        let boundaryRanges = [
            leadingLength > 0 ? NSRange(location: 0, length: leadingLength) : nil,
            trailingLength > 0 ? NSRange(location: value.length - trailingLength, length: trailingLength) : nil
        ].compactMap { $0 }
        guard !attachmentRanges.contains(where: { attachment in
            boundaryRanges.contains { NSIntersectionRange(attachment, $0).length > 0 }
        }) else { return }
        if trailingLength > 0 {
            value.deleteCharacters(in: NSRange(location: value.length - trailingLength, length: trailingLength))
        }
        if leadingLength > 0 {
            value.deleteCharacters(in: NSRange(location: 0, length: leadingLength))
        }
    }

    private static func richTextNormalizingLineEndings(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func restoreConfirmedBlankLines(
        in value: NSMutableAttributedString,
        matching plainText: String,
        attributes: [NSAttributedString.Key: Any] = [:]
    ) {
        let richText = value.string
        guard !richText.isEmpty, richText != plainText else { return }
        let plainLines = contentLines(in: plainText)
        var gaps: [LineBoundary: Int] = [:]
        var ambiguous: Set<LineBoundary> = []
        for (before, after) in zip(plainLines, plainLines.dropFirst()) {
            let boundary = LineBoundary(before: before.text, after: after.text)
            if let gap = gaps[boundary], gap != after.precedingBlankLines {
                ambiguous.insert(boundary)
            }
            gaps[boundary] = after.precedingBlankLines
        }
        guard gaps.values.contains(where: { $0 > 0 }) else { return }

        let richLines = contentLines(in: richText)
        // Work backwards so insertions do not shift the remaining UTF-16 offsets.
        for (before, after) in zip(richLines.dropLast().reversed(), richLines.dropFirst().reversed()) {
            let boundary = LineBoundary(before: before.text, after: after.text)
            guard let gap = gaps[boundary], gap > after.precedingBlankLines,
                  !ambiguous.contains(boundary) else { continue }
            value.insert(
                NSAttributedString(string: String(repeating: "\n", count: gap - after.precedingBlankLines), attributes: attributes),
                at: after.location
            )
        }
    }

    private static func contentLines(in value: String) -> [ContentLine] {
        let source = value as NSString
        var result: [ContentLine] = []
        var blankLines = 0
        var cursor = 0
        while cursor < source.length {
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            guard end > cursor else { break }
            let range = NSRange(location: cursor, length: contentsEnd - cursor)
            let text = source.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                blankLines += 1
            } else {
                result.append(ContentLine(text: text, location: cursor, precedingBlankLines: blankLines))
                blankLines = 0
            }
            cursor = end
        }
        return result
    }

    static func compactParagraphSpacing(in source: NSAttributedString) -> NSAttributedString {
        guard source.length > 0 else { return source.copy() as? NSAttributedString ?? source }
        let result = NSMutableAttributedString(attributedString: source)
        let fullRange = NSRange(location: 0, length: result.length)
        var updates: [(NSRange, NSParagraphStyle)] = []
        result.enumerateAttribute(.paragraphStyle, in: fullRange) { value, range, _ in
            guard let style = value as? NSParagraphStyle,
                  style.paragraphSpacing > maximumParagraphSpacing || style.paragraphSpacingBefore > maximumParagraphSpacing else { return }
            let compact = (style.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            compact.paragraphSpacing = min(max(0, compact.paragraphSpacing), maximumParagraphSpacing)
            compact.paragraphSpacingBefore = min(max(0, compact.paragraphSpacingBefore), maximumParagraphSpacing)
            updates.append((range, compact))
        }
        for (range, style) in updates {
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }

        let text = result.string as NSString
        var paragraphs: [(range: NSRange, contentRange: NSRange, style: NSParagraphStyle)] = []
        var cursor = 0
        while cursor < text.length {
            var start = 0
            var end = 0
            var contentsEnd = 0
            text.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            guard end > cursor else { break }
            let range = NSRange(location: start, length: min(end - start, result.length - start))
            let contentRange = NSRange(location: start, length: max(0, min(contentsEnd, result.length) - start))
            let style = range.location < result.length
                ? (result.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle ?? .default)
                : .default
            paragraphs.append((range, contentRange, style))
            cursor = end
        }
        guard paragraphs.count > 1 else { return result.copy() as? NSAttributedString ?? result }

        func hasContent(_ range: NSRange) -> Bool {
            guard range.length > 0 else { return false }
            return !text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        func isSpecial(_ paragraph: (range: NSRange, contentRange: NSRange, style: NSParagraphStyle)) -> Bool {
            guard hasContent(paragraph.contentRange) else { return true }
            if paragraph.style.headIndent > 0.5 || paragraph.style.firstLineHeadIndent > 0.5 { return true }
            if result.attribute(semanticHeadingParagraph, at: paragraph.range.location, effectiveRange: nil) != nil { return true }
            let content = text.substring(with: paragraph.contentRange).trimmingCharacters(in: .whitespaces)
            return content.hasPrefix("• ") || content.hasPrefix("◦ ") || content.hasPrefix("▪︎ ")
                || content.hasPrefix("– ") || content.hasPrefix("☐ ") || content.hasPrefix("☑ ")
                || content.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
        }

        for index in 1..<paragraphs.count {
            let previous = paragraphs[index - 1]
            let current = paragraphs[index]
            guard !isSpecial(previous), !isSpecial(current),
                  result.attribute(confirmedNaturalParagraph, at: previous.range.location, effectiveRange: nil) != nil,
                  result.attribute(confirmedNaturalParagraph, at: current.range.location, effectiveRange: nil) != nil else { continue }
            let sourceGap = max(0, previous.style.paragraphSpacing) + max(0, current.style.paragraphSpacingBefore)
            let hasExplicitSpacing = result.attribute(explicitParagraphSpacing, at: previous.range.location, effectiveRange: nil) != nil
                || result.attribute(explicitParagraphSpacing, at: current.range.location, effectiveRange: nil) != nil
            let gap: CGFloat
            if sourceGap > 0.01 {
                gap = min(sourceGap, maximumParagraphSpacing)
            } else if hasExplicitSpacing {
                gap = 0
            } else {
                gap = maximumParagraphSpacing
            }
            let previousStyle = (previous.style.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            previousStyle.paragraphSpacing = gap
            let currentStyle = (current.style.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            currentStyle.paragraphSpacingBefore = 0
            result.addAttribute(.paragraphStyle, value: previousStyle, range: previous.range)
            result.addAttribute(.paragraphStyle, value: currentStyle, range: current.range)
        }
        return result.copy() as? NSAttributedString ?? result
    }

    @discardableResult
    static func replace(
        _ replacement: NSAttributedString,
        in range: NSRange,
        of target: NSMutableAttributedString,
        undoManager: UndoManager?,
        onReplacement: ((NSRange, NSAttributedString) -> Void)? = nil
    ) -> Bool {
        guard range.location >= 0,
              range.length >= 0,
              NSMaxRange(range) <= target.length else { return false }
        let previous = target.attributedSubstring(from: range)
        undoManager?.registerUndo(withTarget: target) { target in
            replace(
                previous,
                in: NSRange(location: range.location, length: replacement.length),
                of: target,
                undoManager: undoManager,
                onReplacement: onReplacement
            )
        }
        target.replaceCharacters(in: range, with: replacement)
        onReplacement?(range, replacement)
        return true
    }
}
