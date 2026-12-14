import Foundation

/// Unique media filenames that `<img src>` tags in the card HTML point at, in order of appearance.
public func findLocalImageFilenames(in html: String) -> [String] {
    var imageFilenames: [String] = []
    for match in html.matches(of: makeImageTagPattern()) {
        guard let sourceAttribute = findSourceAttribute(inTag: html[match.range]),
            let filename = makeMediaFilename(fromSource: sourceAttribute.rawValue)
        else { continue }
        if !imageFilenames.contains(filename) { imageFilenames.append(filename) }
    }
    return imageFilenames
}

/// The HTML with each local image src that has data replaced by a `data:` URI.
/// Sources without data, or with an unknown image type, stay as they are.
public func inlineImages(in html: String, imageData: [String: Data]) -> String {
    var inlinedHtml = ""
    var copiedUpTo = html.startIndex
    for match in html.matches(of: makeImageTagPattern()) {
        guard let sourceAttribute = findSourceAttribute(inTag: html[match.range]),
            let filename = makeMediaFilename(fromSource: sourceAttribute.rawValue),
            let fileData = imageData[filename],
            let mimeType = makeImageMimeType(forFilename: filename)
        else { continue }
        inlinedHtml += html[copiedUpTo..<sourceAttribute.replaceRange.lowerBound]
        inlinedHtml += "\"data:\(mimeType);base64,\(fileData.base64EncodedString())\""
        copiedUpTo = sourceAttribute.replaceRange.upperBound
    }
    return inlinedHtml + html[copiedUpTo...]
}

/// How many bytes of image files may be inlined into one card.
public let defaultMaxInlinedBytesPerCard = 5_000_000

/// The card with its question and answer images fetched from Anki and inlined.
/// Images that cannot be fetched or would pass the byte cap stay as they are.
public func inlineCardImages(
    _ card: AnkiCard,
    client: AnkiConnectClient,
    maxTotalBytes: Int = defaultMaxInlinedBytesPerCard
) async -> AnkiCard {
    var imageData: [String: Data] = [:]
    var totalBytes = 0
    for filename in findLocalImageFilenames(in: card.question + "\n" + card.answer) {
        if totalBytes >= maxTotalBytes || Task.isCancelled { break }
        guard makeImageMimeType(forFilename: filename) != nil else { continue }
        let fetchedData: Data?
        do {
            fetchedData = try await fetchMediaFile(filename: filename, client: client)
        } catch {
            break
        }
        guard let fileData = fetchedData else { continue }
        guard totalBytes + fileData.count <= maxTotalBytes else { continue }
        totalBytes += fileData.count
        imageData[filename] = fileData
    }
    return AnkiCard(
        cardId: card.cardId,
        question: inlineImages(in: card.question, imageData: imageData),
        answer: inlineImages(in: card.answer, imageData: imageData),
        css: card.css,
        deckName: card.deckName,
        noteId: card.noteId
    )
}

/// The file under the name as written, else under its percent-decoded name; nil when neither can be fetched.
/// Throws only when the request was cancelled.
private func fetchMediaFile(filename: String, client: AnkiConnectClient) async throws -> Data? {
    for candidateName in [filename, makePercentDecodedFilename(filename)].compactMap({ $0 }) {
        do {
            if let fileData = try await client.retrieveMediaFile(filename: candidateName) { return fileData }
        } catch AnkiError.cancelled {
            throw AnkiError.cancelled
        } catch {
            continue
        }
    }
    return nil
}

/// The image MIME type for the filename's extension, or nil when it is not a known image type.
func makeImageMimeType(forFilename filename: String) -> String? {
    switch (filename as NSString).pathExtension.lowercased() {
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "gif": return "image/gif"
    case "webp": return "image/webp"
    case "svg": return "image/svg+xml"
    case "bmp": return "image/bmp"
    default: return nil
    }
}

/// A whole `<img ...>` tag; quoted attribute values may hold `>`.
private func makeImageTagPattern() -> Regex<Substring> {
    /(?i)<img(?=[\s\/>])(?:[^>"']|"[^"]*"|'[^']*')*>/
}

/// Where the src attribute value sits in the tag, with its quotes if it has them.
private func findSourceAttribute(inTag tag: Substring) -> (replaceRange: Range<String.Index>, rawValue: Substring)? {
    var index = tag.index(tag.startIndex, offsetBy: 4)
    func skipWhile(_ isSkipped: (Character) -> Bool) {
        while index < tag.endIndex, isSkipped(tag[index]) { index = tag.index(after: index) }
    }
    while index < tag.endIndex {
        skipWhile { $0.isWhitespace || $0 == "/" }
        guard index < tag.endIndex, tag[index] != ">" else { return nil }
        let nameStart = index
        skipWhile { !$0.isWhitespace && $0 != "=" && $0 != "/" && $0 != ">" }
        if index == nameStart { index = tag.index(after: index) }
        let attributeName = tag[nameStart..<index].lowercased()
        skipWhile(\.isWhitespace)
        guard index < tag.endIndex, tag[index] == "=" else { continue }
        index = tag.index(after: index)
        skipWhile(\.isWhitespace)
        guard index < tag.endIndex else { return nil }
        let valueRange: Range<String.Index>
        let rawValue: Substring
        if tag[index] == "\"" || tag[index] == "'" {
            let quote = tag[index]
            let valueStart = tag.index(after: index)
            guard let closingQuote = tag[valueStart...].firstIndex(of: quote) else { return nil }
            valueRange = index..<tag.index(after: closingQuote)
            rawValue = tag[valueStart..<closingQuote]
        } else {
            let valueStart = index
            skipWhile { !$0.isWhitespace && $0 != ">" }
            var valueEnd = index
            let isSelfClosing = index < tag.endIndex && tag[index] == ">" && valueEnd > valueStart
                && tag[tag.index(before: valueEnd)] == "/"
            if isSelfClosing { valueEnd = tag.index(before: valueEnd) }
            valueRange = valueStart..<valueEnd
            rawValue = tag[valueRange]
        }
        index = valueRange.upperBound
        if attributeName == "src" { return (valueRange, rawValue) }
    }
    return nil
}

/// The decoded media filename, or nil for remote, data, empty or nested sources.
private func makeMediaFilename(fromSource rawSource: Substring) -> String? {
    let decodedSource = decodeHTMLEntities(String(rawSource))
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !decodedSource.isEmpty, !decodedSource.hasPrefix("//") else { return nil }
    guard decodedSource.firstMatch(of: /^[a-zA-Z][a-zA-Z0-9+.\-]*:/) == nil else { return nil }
    return isPlainFilename(decodedSource) ? decodedSource : nil
}

/// The filename with percent escapes decoded, or nil when that changes nothing or is not a plain filename.
func makePercentDecodedFilename(_ filename: String) -> String? {
    guard let decodedFilename = filename.removingPercentEncoding, decodedFilename != filename else { return nil }
    return isPlainFilename(decodedFilename) ? decodedFilename : nil
}

/// True for a non-empty name without path separators or control characters.
private func isPlainFilename(_ filename: String) -> Bool {
    !filename.isEmpty && !filename.contains("/") && !filename.contains("\\")
        && !filename.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
}

/// Replaces the named and numeric character references that appear in attribute values.
func decodeHTMLEntities(_ text: String) -> String {
    text.replacing(/&(?:#([0-9]+)|#[xX]([0-9a-fA-F]+)|([a-zA-Z]+));/) { match -> String in
        if let decimalDigits = match.output.1, let scalar = UInt32(decimalDigits).flatMap(Unicode.Scalar.init) {
            return String(Character(scalar))
        }
        if let hexDigits = match.output.2, let scalar = UInt32(hexDigits, radix: 16).flatMap(Unicode.Scalar.init) {
            return String(Character(scalar))
        }
        switch match.output.3 {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{00A0}"
        default: return String(match.output.0)
        }
    }
}
