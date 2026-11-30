import Foundation

enum ShenlunPaperPasteKind: String, Hashable, Identifiable {
    case materials
    case questions

    var id: Self { self }
}

struct ShenlunPaperPasteEntry: Equatable {
    var heading: String?
    var text: String
    var instructions: String = ""
}

enum ShenlunPaperPasteParser {
    private static let materialHeading = try! NSRegularExpression(
        pattern: #"^((?:给定材料|给定资料|材料|资料)\s*[0-9０-９一二三四五六七八九十]+)(?:\s*[：:]\s*|\s+|$)(.*)$"#
    )
    private static let questionHeading = try! NSRegularExpression(
        pattern: #"^(第\s*[0-9０-９一二三四五六七八九十]+\s*题)\s*[：:、．.]?\s*(.*)$"#
    )
    private static let numberedQuestionHeading = try! NSRegularExpression(
        pattern: #"^([一二三四五六七八九十]+)[、．.]\s*(.*)$"#
    )
    private static let requirementsHeading = try! NSRegularExpression(
        pattern: #"^(?:作答)?要求(?:\s*[：:]\s*(.*))?$"#
    )

    static func parse(_ text: String, kind: ShenlunPaperPasteKind) -> [ShenlunPaperPasteEntry] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let sourceLines = normalized.components(separatedBy: .newlines)
        let hasExplicitQuestionBoundaries = kind == .questions && sourceLines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed == "---" || captures(in: trimmed, using: questionHeading) != nil
        }
        let headingPattern = kind == .materials ? materialHeading
            : (hasExplicitQuestionBoundaries ? questionHeading : numberedQuestionHeading)
        var entries: [ShenlunPaperPasteEntry] = []
        var heading: String?
        var lines: [String] = []

        func finishEntry() {
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty || heading != nil {
                entries.append(makeEntry(heading: heading, body: body, kind: kind))
            }
            heading = nil
            lines.removeAll(keepingCapacity: true)
        }

        for line in sourceLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" {
                finishEntry()
            } else if let match = captures(in: trimmed, using: headingPattern) {
                if heading != nil { finishEntry() }
                heading = match[0]
                if !match[1].isEmpty { lines.append(match[1]) }
            } else if kind == .materials {
                lines.append(line)
            } else {
                lines.append(ShenlunMaterialTextFormatter.unindentedPaste(line, in: "", replacing: NSRange(location: 0, length: 0)))
            }
        }
        finishEntry()
        return entries
    }

    private static func makeEntry(heading: String?, body: String, kind: ShenlunPaperPasteKind) -> ShenlunPaperPasteEntry {
        guard kind == .questions else { return .init(heading: heading, text: body) }
        let content = splitQuestionContent(body)
        return .init(heading: heading, text: content.stem, instructions: content.instructions)
    }

    static func splitQuestionContent(_ body: String) -> (stem: String, instructions: String) {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: .newlines)
        for index in lines.indices {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard let match = captures(in: line, using: requirementsHeading) else { continue }
            let stem = lines[..<index].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let instructions = ([match[0]] + Array(lines[(index + 1)...])).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (stem, instructions)
        }
        return (body.trimmingCharacters(in: .whitespacesAndNewlines), "")
    }

    static func questionEditorText(stem: String, instructions: String) -> String {
        let requirements = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requirements.isEmpty else { return stem }
        let firstLine = requirements.prefix { !$0.isNewline }
        let needsHeading = captures(in: String(firstLine), using: requirementsHeading) == nil
        return stem + "\n" + (needsHeading ? "要求：" + requirements : requirements)
    }

    private static func captures(in text: String, using regex: NSRegularExpression) -> [String]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            let capture = match.range(at: index)
            guard capture.location != NSNotFound, let captured = Range(capture, in: text) else { return "" }
            return String(text[captured])
        }
    }
}
