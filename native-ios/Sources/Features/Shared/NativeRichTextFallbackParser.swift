import Foundation

enum NativeRichTextLinkInput {
    static let maximumPasteBytes = 8_192
    static let maximumWrongQuestionLinks = 24

    static func url(_ source: String) -> URL? {
        guard source.utf8.prefix(maximumPasteBytes + 1).count <= maximumPasteBytes else { return nil }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
              let url = components.url
        else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = components.host, !host.isEmpty else { return nil }
        case "mailto", "tel":
            guard !components.path.isEmpty else { return nil }
        case "kaogong-review":
            guard NativeRichTextWrongQuestionURL.recordID(from: url) != nil else { return nil }
        default: return nil
        }
        return url
    }

    static func wrongQuestionIDs(_ source: String) -> [String]? {
        guard source.utf8.prefix(maximumPasteBytes + 1).count <= maximumPasteBytes else { return nil }
        let lines = source.split(whereSeparator: \.isWhitespace)
        guard !lines.isEmpty, lines.count <= maximumWrongQuestionLinks else { return nil }
        var seen: Set<String> = []
        var ids: [String] = []
        for line in lines {
            guard let url = URL(string: String(line)),
                  let id = NativeRichTextWrongQuestionURL.recordID(from: url) else { return nil }
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }
}

enum NativeRichTextWrongQuestionURL {
    static func make(for recordID: String) -> URL? {
        guard !recordID.isEmpty,
              recordID.rangeOfCharacter(from: .controlCharacters) == nil,
              let encoded = recordID.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%?#"))
              ) else { return nil }
        var components = URLComponents()
        components.scheme = "kaogong-review"
        components.host = "record"
        components.percentEncodedPath = "/errors/" + encoded
        return components.url
    }

    static func recordID(from url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "kaogong-review", parts.host == "record",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        let prefix = "/errors/"
        guard parts.percentEncodedPath.hasPrefix(prefix) else { return nil }
        let encoded = parts.percentEncodedPath.dropFirst(prefix.count)
        guard !encoded.contains("/"), let id = String(encoded).removingPercentEncoding,
              Self.make(for: id) != nil else { return nil }
        return id
    }
}

enum NativeRichTextFallbackImageLimits {
    static let maximumDataURLBytes = 4 * 1024 * 1024
    static let maximumDecodedBytes = 4 * 1024 * 1024
    static let maximumMarkerBytes = 7 * 1024 * 1024
    static let maximumMarkerPayloadBytes = maximumMarkerBytes - 32
}

struct NativeRichTextFallbackTextStyle: Equatable, Sendable {
    enum Trait: Hashable, Sendable {
        case bold, italic, underline, heading1, heading2
    }

    private var traits: Set<Trait> = []
    var pointSize: CGFloat?
    var color: UInt32?
    var link: URL?

    var isEmpty: Bool { traits.isEmpty && pointSize == nil && color == nil && link == nil }
    func contains(_ trait: Trait) -> Bool { traits.contains(trait) }
    mutating func insert(_ trait: Trait) { traits.insert(trait) }
    mutating func formUnion(_ additions: [Trait]) { traits.formUnion(additions) }
    mutating func merge(_ other: NativeRichTextFallbackTextStyle) {
        traits.formUnion(other.traits)
        pointSize = other.pointSize ?? pointSize
        color = other.color ?? color
        link = other.link ?? link
    }
}

enum NativeRichTextFallbackRun: Equatable, Sendable {
    case text(String)
    case styledText(String, NativeRichTextFallbackTextStyle)
    case image(String)
    case table(String)
    case formula(String)
    case placeholder(String)
    case imageWithMarker(dataURL: String, marker: String)
    case tableWithMarker(encoded: String, marker: String)
    case formulaWithMarker(encoded: String, marker: String)
    case opaque(label: String, marker: String)

    fileprivate var endsInNewline: Bool {
        switch self {
        case .text(let value), .styledText(let value, _): value.last == "\n"
        default: false
        }
    }
}

/// Bounded, Foundation-only parser used when the system HTML importer is skipped
/// or fails. It preserves native attachment markers without changing stored HTML.
enum NativeRichTextFallbackParser {
    private static let maximumScannedBytes = 8 * 1024 * 1024
    private static let maximumOutputCharacters = 10_000
    private static let maximumRegularTagBytes = 512
    private static let maximumMarkerBytes = NativeRichTextFallbackImageLimits.maximumMarkerBytes
    private static let maximumImageDataBytes = NativeRichTextFallbackImageLimits.maximumDataURLBytes
    private static let maximumImageTagBytes = maximumImageDataBytes + 2 * 1024
    private static let maximumTableJSONBytes = 48 * 1024
    private static let maximumFormulaJSONBytes = 4 * 1024
    private static let maximumAttachments = 32
    private static let maximumEditableDocumentBytes = 8 * 1024 * 1024
    private static let maximumEditableTextCharacters = 1_000_000
    private static let maximumEditableAttachments = 64
    private static let skippedElements: Set<String> = ["head", "style", "script"]

    private struct ScannedTag {
        let raw: String
        let endIndex: String.Index
        let byteCount: Int
    }

    private struct ScannedNativeMarker {
        let raw: String
        let kind: String
        let payload: String
        let endIndex: String.Index
        let byteCount: Int
        let isClosed: Bool
    }

    private struct FormattingTagState {
        let name: String
        let previous: NativeRichTextFallbackTextStyle
    }

    private struct CSSRule {
        let classes: Set<String>
        let declarations: [String: String]
    }

    static func parse(_ html: String) -> [NativeRichTextFallbackRun] {
        guard !html.isEmpty else { return [] }
        let cssRules = cssRules(in: html)
        var runs: [NativeRichTextFallbackRun] = []
        var textBuffer = String()
        var bufferedStyle = NativeRichTextFallbackTextStyle()
        var activeStyle = NativeRichTextFallbackTextStyle()
        var formattingTags: [FormattingTagState] = []
        var textCharacterCount = 0
        var scannedBytes = 0
        var outputCharacters = 0
        var attachmentCount = 0
        var ignoredElements: [String] = []
        var didAppendAttachmentLimit = false
        var wasTruncated = false
        var cursor = html.startIndex

        func flushText() {
            guard !textBuffer.isEmpty else { return }
            let decoded = decodeEntities(textBuffer)
            if !decoded.isEmpty {
                if bufferedStyle.isEmpty { runs.append(.text(decoded)) }
                else { runs.append(.styledText(decoded, bufferedStyle)) }
                outputCharacters += decoded.count
            }
            textBuffer.removeAll(keepingCapacity: true)
            textCharacterCount = 0
            bufferedStyle = NativeRichTextFallbackTextStyle()
        }

        func appendText(_ value: String) {
            guard !value.isEmpty, outputCharacters + textCharacterCount < maximumOutputCharacters else {
                wasTruncated = true
                return
            }
            if textBuffer.isEmpty { bufferedStyle = activeStyle }
            let remaining = maximumOutputCharacters - outputCharacters - textCharacterCount
            if value.count > remaining {
                textBuffer.append(contentsOf: value.prefix(remaining))
                textCharacterCount += remaining
                wasTruncated = true
            } else {
                textBuffer.append(contentsOf: value)
                textCharacterCount += value.count
            }
        }

        func appendAttachment(_ run: NativeRichTextFallbackRun) {
            flushText()
            guard attachmentCount < maximumAttachments else {
                if !didAppendAttachmentLimit {
                    runs.append(.placeholder("其余附件已省略"))
                    didAppendAttachmentLimit = true
                }
                return
            }
            attachmentCount += 1
            runs.append(run)
        }

        func appendPlaceholder(_ label: String) {
            appendAttachment(.placeholder(label))
        }

        while cursor < html.endIndex, scannedBytes < maximumScannedBytes, outputCharacters + textCharacterCount < maximumOutputCharacters {
            if !ignoredElements.isEmpty {
                if html[cursor] == "<", let scannedTag = scanTag(in: html, from: cursor) {
                    cursor = scannedTag.endIndex
                    scannedBytes += scannedTag.byteCount
                    guard let tag = parseTag(scannedTag.raw) else { continue }
                    if tag.isClosing, ignoredElements.last == tag.name {
                        ignoredElements.removeLast()
                    } else if !tag.isClosing, !tag.isSelfClosing, skippedElements.contains(tag.name) {
                        ignoredElements.append(tag.name)
                    }
                    continue
                }
                let character = html[cursor]
                scannedBytes += String(character).utf8.count
                cursor = html.index(after: cursor)
                continue
            }

            if html[cursor...].hasPrefix("[[NATIVE_") {
                flushText()
                guard let marker = scanNativeMarker(in: html, from: cursor) else {
                    appendPlaceholder("附件无法显示")
                    wasTruncated = true
                    break
                }
                scannedBytes += marker.byteCount
                cursor = marker.endIndex
                if let run = previewRun(for: marker) {
                    appendAttachment(run)
                } else {
                    appendPlaceholder(markerLabel(for: marker.kind))
                }
                if !marker.isClosed {
                    wasTruncated = true
                    break
                }
                continue
            }

            if html[cursor] == "<" {
                if let scannedTag = scanTag(in: html, from: cursor) {
                    scannedBytes += scannedTag.byteCount
                    cursor = scannedTag.endIndex
                    guard let tag = parseTag(scannedTag.raw) else { continue }
                    if !tag.isClosing, !tag.isSelfClosing, skippedElements.contains(tag.name) {
                        flushText()
                        ignoredElements.append(tag.name)
                    } else if tag.name == "img", !tag.isClosing {
                        let source = imageSource(in: tag.raw)
                        if let source, let parsed = validatedImageDataURL(source) {
                            appendAttachment(.image(parsed))
                        } else {
                            appendPlaceholder("图片")
                        }
                    } else if tag.name == "br", !tag.isClosing {
                        appendText("\n")
                    } else if isLineBreakTag(tag) {
                        if (textBuffer.last ?? "\0") != "\n" { appendText("\n") }
                    }
                    if isFormattingTag(tag, stack: formattingTags, cssRules: cssRules) {
                        flushText()
                        updateFormattingStyle(tag, activeStyle: &activeStyle, stack: &formattingTags, cssRules: cssRules)
                    }
                    continue
                }

                if isImageTagStart(in: html, at: cursor) {
                    if let skipped = skipTag(in: html, from: cursor, maximumBytes: maximumScannedBytes - scannedBytes) {
                        cursor = skipped.endIndex
                        scannedBytes += skipped.byteCount
                        appendPlaceholder("图片")
                        continue
                    } else {
                        appendPlaceholder("图片")
                        wasTruncated = true
                        break
                    }
                }

                if isLikelyTagStart(in: html, at: cursor) {
                    appendPlaceholder("内容")
                    wasTruncated = true
                    break
                }

                scannedBytes += 1
                appendText("<")
                cursor = html.index(after: cursor)
                continue
            }

            let character = html[cursor]
            let byteCount = String(character).utf8.count
            scannedBytes += byteCount
            cursor = html.index(after: cursor)
            appendText(String(character))
        }

        if cursor < html.endIndex || scannedBytes >= maximumScannedBytes || wasTruncated {
            wasTruncated = true
        }
        flushText()
        if wasTruncated {
            runs.append(.text("\n…（预览已截断，原内容仍保留）"))
        }
        return runs
    }

    /// Returns nil unless the whole document and every retained attachment fit the
    /// editing limits. Unlike the preview parser, this path never truncates text.
    static func parseForEditing(_ html: String) -> [NativeRichTextFallbackRun]? {
        guard html.utf8.count <= maximumEditableDocumentBytes else { return nil }
        guard !hasUnsupportedStyleMetadata(in: html) else { return nil }
        let cssRules = cssRules(in: html)
        var runs: [NativeRichTextFallbackRun] = []
        var textBuffer = String()
        var bufferedStyle = NativeRichTextFallbackTextStyle()
        var activeStyle = NativeRichTextFallbackTextStyle()
        var formattingTags: [FormattingTagState] = []
        var bufferedCharacters = 0
        var outputCharacters = 0
        var attachmentCount = 0
        var ignoredElements: [String] = []
        var paragraphHasContent = false
        var cursor = html.startIndex

        func flushText() {
            guard !textBuffer.isEmpty else { return }
            let decoded = decodeEntities(textBuffer)
            if !decoded.isEmpty {
                if bufferedStyle.isEmpty { runs.append(.text(decoded)) }
                else { runs.append(.styledText(decoded, bufferedStyle)) }
                outputCharacters += decoded.count
            }
            textBuffer.removeAll(keepingCapacity: true)
            bufferedCharacters = 0
            bufferedStyle = NativeRichTextFallbackTextStyle()
        }

        func appendText(_ value: String) -> Bool {
            guard outputCharacters + bufferedCharacters + value.count <= maximumEditableTextCharacters else {
                return false
            }
            if textBuffer.isEmpty { bufferedStyle = activeStyle }
            textBuffer.append(value)
            bufferedCharacters += value.count
            return true
        }

        func appendAttachment(_ run: NativeRichTextFallbackRun) -> Bool {
            guard attachmentCount < maximumEditableAttachments else { return false }
            flushText()
            attachmentCount += 1
            runs.append(run)
            return true
        }

        while cursor < html.endIndex {
            if !ignoredElements.isEmpty {
                if html[cursor] == "<", let tag = scanTag(in: html, from: cursor) {
                    cursor = tag.endIndex
                    guard let parsed = parseTag(tag.raw) else { continue }
                    if parsed.isClosing, ignoredElements.last == parsed.name {
                        ignoredElements.removeLast()
                    } else if !parsed.isClosing, !parsed.isSelfClosing, skippedElements.contains(parsed.name) {
                        ignoredElements.append(parsed.name)
                    }
                    continue
                }
                cursor = html.index(after: cursor)
                continue
            }

            if html[cursor...].hasPrefix("[[NATIVE_") {
                flushText()
                guard let marker = scanNativeMarker(in: html, from: cursor), marker.isClosed else { return nil }
                cursor = marker.endIndex
                let run: NativeRichTextFallbackRun
                switch marker.kind {
                case "NATIVE_IMAGE":
                    if let decoded = decodedMarkerRun(payload: marker.payload, label: "图片"),
                       case .image(let dataURL) = decoded {
                        run = .imageWithMarker(dataURL: dataURL, marker: marker.raw)
                    } else {
                        run = .opaque(label: "图片", marker: marker.raw)
                    }
                case "NATIVE_TABLE":
                    if let data = Data(base64Encoded: marker.payload), data.count <= maximumTableJSONBytes {
                        run = .tableWithMarker(encoded: marker.payload, marker: marker.raw)
                    } else {
                        run = .opaque(label: "表格", marker: marker.raw)
                    }
                case "NATIVE_FORMULA":
                    if let data = Data(base64Encoded: marker.payload), data.count <= maximumFormulaJSONBytes {
                        run = .formulaWithMarker(encoded: marker.payload, marker: marker.raw)
                    } else {
                        run = .opaque(label: "公式", marker: marker.raw)
                    }
                default:
                    run = .opaque(label: markerLabel(for: marker.kind), marker: marker.raw)
                }
                guard appendAttachment(run) else { return nil }
                paragraphHasContent = true
                continue
            }

            if html[cursor] == "<" {
                if let tag = scanTag(in: html, from: cursor) {
                    cursor = tag.endIndex
                    guard let parsed = parseTag(tag.raw) else { continue }
                    if !parsed.isClosing, !parsed.isSelfClosing, skippedElements.contains(parsed.name) {
                        flushText()
                        ignoredElements.append(parsed.name)
                    } else if parsed.name == "img", !parsed.isClosing {
                        let run: NativeRichTextFallbackRun
                        if let source = imageSource(in: parsed.raw), let dataURL = validatedImageDataURL(source) {
                            let payload = Data(dataURL.utf8).base64EncodedString()
                            run = .imageWithMarker(
                                dataURL: dataURL,
                                marker: "[[NATIVE_IMAGE:\(payload)]]"
                            )
                        } else {
                            let payload = Data(parsed.raw.utf8).base64EncodedString()
                            run = .opaque(label: "图片", marker: "[[NATIVE_RAW_HTML:\(payload)]]")
                        }
                        guard appendAttachment(run) else { return nil }
                        paragraphHasContent = true
                    } else if parsed.name == "br", !parsed.isClosing {
                        // The writer uses <p><br></p> as an empty paragraph.
                        if paragraphHasContent || !html[cursor...].hasPrefix("</p>") {
                            guard appendText("\u{2028}") else { return nil }
                            paragraphHasContent = true
                        }
                    } else if ["p", "h1", "h2"].contains(parsed.name) {
                        if parsed.isClosing {
                            if !appendText("\n") { return nil }
                        } else {
                            paragraphHasContent = false
                        }
                    } else if isLineBreakTag(parsed) {
                        let endedParagraph = textBuffer.last == "\n"
                            || (textBuffer.isEmpty && runs.last?.endsInNewline == true)
                        if !endedParagraph, !appendText("\n") { return nil }
                    }
                    if isFormattingTag(parsed, stack: formattingTags, cssRules: cssRules) {
                        flushText()
                        updateFormattingStyle(parsed, activeStyle: &activeStyle, stack: &formattingTags, cssRules: cssRules)
                    }
                    continue
                }

                if isImageTagStart(in: html, at: cursor) || isLikelyTagStart(in: html, at: cursor) {
                    return nil
                }
                if !appendText("<") { return nil }
                cursor = html.index(after: cursor)
                continue
            }

            let character = html[cursor]
            cursor = html.index(after: cursor)
            if !appendText(String(character)) { return nil }
            paragraphHasContent = true
        }

        guard ignoredElements.isEmpty else { return nil }
        flushText()
        guard outputCharacters <= maximumEditableTextCharacters else { return nil }
        return runs
    }

    private static func scanTag(in value: String, from start: String.Index) -> ScannedTag? {
        guard value[start] == "<" else { return nil }
        var cursor = start
        var byteCount = 0
        var activeQuote: Character?
        let maximumBytes = isImageTagStart(in: value, at: start) ? maximumImageTagBytes : maximumRegularTagBytes
        while cursor < value.endIndex, byteCount < maximumBytes {
            let character = value[cursor]
            byteCount += String(character).utf8.count
            cursor = value.index(after: cursor)
            if let quote = activeQuote {
                if character == quote { activeQuote = nil }
            } else if character == "\"" || character == "'" {
                activeQuote = character
            } else if character == ">" {
                return ScannedTag(raw: String(value[start..<cursor]), endIndex: cursor, byteCount: byteCount)
            }
        }
        return nil
    }

    private static func skipTag(in value: String, from start: String.Index, maximumBytes: Int) -> ScannedTag? {
        guard maximumBytes > 0, value[start] == "<" else { return nil }
        var cursor = start
        var byteCount = 0
        var activeQuote: Character?
        while cursor < value.endIndex, byteCount < maximumBytes {
            let character = value[cursor]
            byteCount += String(character).utf8.count
            cursor = value.index(after: cursor)
            if let quote = activeQuote {
                if character == quote { activeQuote = nil }
            } else if character == "\"" || character == "'" {
                activeQuote = character
            } else if character == ">" {
                return ScannedTag(raw: "", endIndex: cursor, byteCount: byteCount)
            }
        }
        return nil
    }

    private static func isImageTagStart(in value: String, at start: String.Index) -> Bool {
        guard value[start...].prefix(4).lowercased() == "<img",
              let afterName = value.index(start, offsetBy: 4, limitedBy: value.endIndex)
        else { return false }
        if afterName == value.endIndex { return true }
        let boundary = value[afterName]
        return boundary.isWhitespace || boundary == ">" || boundary == "/"
    }

    private static func isLikelyTagStart(in value: String, at start: String.Index) -> Bool {
        let next = value.index(after: start)
        guard next < value.endIndex else { return false }
        let character = value[next]
        return character.isLetter || character == "!" || character == "?" || character == "/"
    }

    private static func parseTag(_ raw: String) -> (name: String, isClosing: Bool, isSelfClosing: Bool, raw: String)? {
        guard raw.first == "<", raw.last == ">" else { return nil }
        var body = raw.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.first != "!", body.first != "?" else { return nil }
        let isClosing = body.first == "/"
        if isClosing { body.removeFirst() }
        let isSelfClosing = body.last == "/"
        let name = body.prefix { !$0.isWhitespace && $0 != "/" }.lowercased()
        guard !name.isEmpty else { return nil }
        return (name, isClosing, isSelfClosing, raw)
    }

    private static func isFormattingTag(
        _ tag: (name: String, isClosing: Bool, isSelfClosing: Bool, raw: String),
        stack: [FormattingTagState],
        cssRules: [CSSRule]
    ) -> Bool {
        if tag.isClosing { return stack.contains(where: { $0.name == tag.name }) }
        return ["strong", "b", "em", "i", "u", "span", "h1", "h2", "a"].contains(tag.name)
            || !style(from: parseDeclarations(styleAttribute(in: tag.raw))).isEmpty
            || !cssStyle(for: tag, rules: cssRules).isEmpty
    }

    private static func updateFormattingStyle(
        _ tag: (name: String, isClosing: Bool, isSelfClosing: Bool, raw: String),
        activeStyle: inout NativeRichTextFallbackTextStyle,
        stack: inout [FormattingTagState],
        cssRules: [CSSRule]
    ) {
        guard !tag.isSelfClosing else { return }
        if tag.isClosing {
            guard let index = stack.lastIndex(where: { $0.name == tag.name }) else { return }
            activeStyle = stack[index].previous
            stack.removeSubrange(index...)
            return
        }

        let previous = activeStyle
        switch tag.name {
        case "strong", "b": activeStyle.insert(.bold)
        case "em", "i": activeStyle.insert(.italic)
        case "u": activeStyle.insert(.underline)
        case "h1":
            activeStyle.formUnion([.heading1, .bold])
            activeStyle.pointSize = nil
        case "h2":
            activeStyle.formUnion([.heading2, .bold])
            activeStyle.pointSize = nil
        case "a": activeStyle.link = safeLink(in: tag.raw)
        case "span": break
        default: break
        }
        activeStyle.merge(cssStyle(for: tag, rules: cssRules))
        activeStyle.merge(style(from: parseDeclarations(styleAttribute(in: tag.raw))))
        stack.append(FormattingTagState(name: tag.name, previous: previous))
    }

    private static func style(from declarations: [String: String]) -> NativeRichTextFallbackTextStyle {
        var style = NativeRichTextFallbackTextStyle()
        if let weight = declarations["font-weight"], weight == "bold" || (Int(weight) ?? 0) >= 600 {
            style.insert(.bold)
        }
        if declarations["font-style"] == "italic" { style.insert(.italic) }
        if declarations["text-decoration"]?.contains("underline") == true
            || declarations["text-decoration-line"]?.contains("underline") == true {
            style.insert(.underline)
        }
        if let fontSize = declarations["font-size"].flatMap(fontSizeValue) {
            style.pointSize = fontSize
            if fontSize >= 20 { style.insert(.heading1) }
            else if fontSize >= 17 { style.insert(.heading2) }
        }
        style.color = declarations["color"].flatMap(hexColor)
        return style
    }

    private static func cssStyle(
        for tag: (name: String, isClosing: Bool, isSelfClosing: Bool, raw: String),
        rules: [CSSRule]
    ) -> NativeRichTextFallbackTextStyle {
        let classes = classNames(in: tag.raw)
        guard !classes.isEmpty else { return NativeRichTextFallbackTextStyle() }
        var style = NativeRichTextFallbackTextStyle()
        for rule in rules where rule.classes.isSubset(of: classes) {
            style.merge(Self.style(from: rule.declarations))
        }
        return style
    }

    private static func hasUnsupportedStyleMetadata(in html: String) -> Bool {
        let rules = cssRules(in: html)
        let supported: Set<String> = ["font-weight", "font-style", "text-decoration", "text-decoration-line", "font-size", "font-family", "color"]
        let layoutProperties: Set<String> = ["margin-top", "margin-bottom", "margin-left", "margin-right", "text-indent"]
        func supports(_ declarations: [String: String], layout: Bool) -> Bool {
            declarations.allSatisfy { key, value in
                if key == "color" { return hexColor(value) != nil }
                if key == "font-size" { return fontSizeValue(value) != nil }
                return supported.contains(key) || (layout && layoutProperties.contains(key))
            }
        }
        var cursor = html.startIndex
        while cursor < html.endIndex {
            guard html[cursor] == "<", let scanned = scanTag(in: html, from: cursor) else {
                cursor = html.index(after: cursor)
                continue
            }
            cursor = scanned.endIndex
            guard let tag = parseTag(scanned.raw), !tag.isClosing else { continue }
            if tag.name == "a", attributeValue(named: "href", in: tag.raw) != nil, safeLink(in: tag.raw) == nil { return true }
            let isVersionedParagraph = ["p", "h1", "h2"].contains(tag.name)
                && attributeValue(named: "data-note-layout-version", in: tag.raw) == "1"
                && ["data-note-spacing-before", "data-note-spacing-after", "data-note-line-spacing"].allSatisfy {
                    attributeValue(named: $0, in: tag.raw).flatMap { Double($0) }?.isFinite == true
                }
            if !supports(parseDeclarations(styleAttribute(in: tag.raw)), layout: isVersionedParagraph) { return true }
            let classes = classNames(in: tag.raw)
            guard !classes.isEmpty else { continue }
            let matchingRules = rules.filter { $0.classes.isSubset(of: classes) }
            guard !matchingRules.isEmpty else { return true }
            if matchingRules.contains(where: { !supports($0.declarations, layout: false) }) { return true }
        }
        return false
    }

    private static func cssRules(in html: String) -> [CSSRule] {
        guard let styleBlock = try? NSRegularExpression(pattern: #"(?is)<style\b[^>]*>(.*?)</style\s*>"#),
              let ruleExpression = try? NSRegularExpression(pattern: #"(?is)([^{}]+)\{([^{}]*)\}"#) else { return [] }
        let htmlSource = html as NSString
        let styleMatches = styleBlock.matches(in: html, range: NSRange(location: 0, length: htmlSource.length))
        let classExpression = try? NSRegularExpression(pattern: #"\.([A-Za-z_][A-Za-z0-9_-]*)"#)
        var result: [CSSRule] = []
        for styleMatch in styleMatches where styleMatch.numberOfRanges > 1 {
            let css = htmlSource.substring(with: styleMatch.range(at: 1))
            let cssSource = css as NSString
            for ruleMatch in ruleExpression.matches(in: css, range: NSRange(location: 0, length: cssSource.length)) where ruleMatch.numberOfRanges > 2 {
                let selectors = cssSource.substring(with: ruleMatch.range(at: 1)).components(separatedBy: ",")
                let declarationText = cssSource.substring(with: ruleMatch.range(at: 2))
                let declarations = parseDeclarations(declarationText)
                for selector in selectors {
                    guard let classExpression else { continue }
                    let selectorSource = selector as NSString
                    let classes = Set<String>(classExpression.matches(
                        in: selector,
                        range: NSRange(location: 0, length: selectorSource.length)
                    ).compactMap { match -> String? in
                        guard match.numberOfRanges > 1 else { return nil }
                        return selectorSource.substring(with: match.range(at: 1))
                    })
                    if !classes.isEmpty { result.append(CSSRule(classes: classes, declarations: declarations)) }
                }
            }
        }
        return result
    }

    private static func parseDeclarations(_ source: String) -> [String: String] {
        source.split(separator: ";").reduce(into: [:]) { values, declaration in
            let pair = declaration.split(separator: ":", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return }
            values[pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = pair[1]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }
    }

    private static func styleAttribute(in tag: String) -> String {
        attributeValue(named: "style", in: tag) ?? ""
    }

    private static func classNames(in tag: String) -> Set<String> {
        Set((attributeValue(named: "class", in: tag) ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static func attributeValue(named name: String, in tag: String) -> String? {
        let pattern = #"(?i)\b\#(name)\s*=\s*(?:\"([^\"]*)\"|'([^']*)'|([^\s>]+))"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for index in 1..<match.numberOfRanges {
            guard let range = Range(match.range(at: index), in: tag) else { continue }
            return String(tag[range])
        }
        return nil
    }

    private static func hexColor(_ value: String) -> UInt32? {
        guard value.first == "#", value.utf8.count == 7 else { return nil }
        return UInt32(value.dropFirst(), radix: 16)
    }

    private static func safeLink(in tag: String) -> URL? {
        guard let value = attributeValue(named: "href", in: tag),
              let url = URL(string: decodeEntities(value)),
              let scheme = url.scheme?.lowercased(),
              (["https", "http", "mailto", "tel"].contains(scheme)
               || (scheme == "kaogong-review" && NativeRichTextWrongQuestionURL.recordID(from: url) != nil)) else { return nil }
        return url
    }

    private static func fontSizeValue(_ value: String) -> CGFloat? {
        let digits = value.prefix { $0.isNumber || $0 == "." }
        guard let parsed = Double(digits), parsed.isFinite else { return nil }
        let unit = value.dropFirst(digits.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard unit.isEmpty || unit == "pt" || unit == "px" else { return nil }
        let size = unit == "px" ? parsed * 0.75 : parsed
        guard (1...144).contains(size) else { return nil }
        return CGFloat(size)
    }

    private static func isLineBreakTag(_ tag: (name: String, isClosing: Bool, isSelfClosing: Bool, raw: String)) -> Bool {
        if ["br", "hr"].contains(tag.name) { return true }
        return tag.isClosing && ["p", "div", "li", "tr", "blockquote", "pre"].contains(tag.name)
    }

    private static func scanNativeMarker(in value: String, from start: String.Index) -> ScannedNativeMarker? {
        guard value[start...].hasPrefix("[[NATIVE_") else { return nil }
        var cursor = start
        var byteCount = 0
        var marker = String()
        while cursor < value.endIndex, byteCount < maximumMarkerBytes {
            let character = value[cursor]
            marker.append(character)
            byteCount += String(character).utf8.count
            cursor = value.index(after: cursor)
            guard marker.hasSuffix("]]" ) else { continue }
            let body = marker.dropFirst(2).dropLast(2)
            guard let separator = body.firstIndex(of: ":") else {
                return ScannedNativeMarker(
                    raw: marker,
                    kind: "NATIVE_UNKNOWN",
                    payload: "",
                    endIndex: cursor,
                    byteCount: byteCount,
                    isClosed: true
                )
            }
            return ScannedNativeMarker(
                raw: marker,
                kind: String(body[..<separator]),
                payload: String(body[body.index(after: separator)...]),
                endIndex: cursor,
                byteCount: byteCount,
                isClosed: true
            )
        }
        let body = marker.dropFirst(min(2, marker.count))
        let kind = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "NATIVE_UNKNOWN"
        let payload = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        return ScannedNativeMarker(
            raw: marker,
            kind: kind,
            payload: payload,
            endIndex: cursor,
            byteCount: byteCount,
            isClosed: false
        )
    }

    private static func previewRun(for marker: ScannedNativeMarker) -> NativeRichTextFallbackRun? {
        guard marker.isClosed else { return nil }
        switch marker.kind {
        case "NATIVE_IMAGE": return decodedMarkerRun(payload: marker.payload, label: "图片")
        case "NATIVE_TABLE": return decodedMarkerRun(payload: marker.payload, label: "表格")
        case "NATIVE_FORMULA": return decodedMarkerRun(payload: marker.payload, label: "公式")
        default: return nil
        }
    }

    private static func markerLabel(for kind: String) -> String {
        switch kind {
        case "NATIVE_IMAGE", "NATIVE_RAW_HTML": "图片"
        case "NATIVE_TABLE": "表格"
        case "NATIVE_FORMULA": "公式"
        default: "附件"
        }
    }

    private static func decodedMarkerRun(payload: String, label: String) -> NativeRichTextFallbackRun? {
        guard let data = Data(base64Encoded: payload) else { return nil }
        switch label {
        case "图片":
            guard data.count <= maximumImageDataBytes,
                  let dataURL = String(data: data, encoding: .utf8),
                  let validated = validatedImageDataURL(dataURL)
            else { return nil }
            return .image(validated)
        case "表格":
            guard data.count <= maximumTableJSONBytes else { return nil }
            return .table(payload)
        case "公式":
            guard data.count <= maximumFormulaJSONBytes else { return nil }
            return .formula(payload)
        default:
            return nil
        }
    }

    private static func imageSource(in tag: String) -> String? {
        let pattern = #"(?i)\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
        else { return nil }
        for index in 1..<match.numberOfRanges {
            guard let range = Range(match.range(at: index), in: tag) else { continue }
            return decodeEntities(String(tag[range]))
        }
        return nil
    }

    private static func validatedImageDataURL(_ value: String) -> String? {
        guard value.utf8.count <= NativeRichTextFallbackImageLimits.maximumDataURLBytes,
              let comma = value.firstIndex(of: ",")
        else { return nil }
        let header = value[..<comma].lowercased()
        guard header.hasPrefix("data:image/"), header.contains(";base64") else { return nil }
        let encoded = value[value.index(after: comma)...]
        guard let bytes = Data(base64Encoded: String(encoded)),
              bytes.count <= NativeRichTextFallbackImageLimits.maximumDecodedBytes else { return nil }
        return value
    }

    private static func decodeEntities(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&#9;", with: "\t")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
