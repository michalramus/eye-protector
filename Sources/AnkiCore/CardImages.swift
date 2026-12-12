import Foundation

/// Unique media filenames that `<img src>` tags in the card HTML point at, in order of appearance.
public func findLocalImageFilenames(in html: String) -> [String] {
    var imageFilenames: [String] = []
    for match in html.matches(of: makeImageSourcePattern()) {
        guard let filename = makeMediaFilename(fromSource: pickSource(from: match.output)) else { continue }
        if !imageFilenames.contains(filename) { imageFilenames.append(filename) }
    }
    return imageFilenames
}

/// The HTML with each local image src that has data replaced by a `data:` URI.
/// Sources without data, or with an unknown image type, stay as they are.
public func inlineImages(in html: String, imageData: [String: Data]) -> String {
    html.replacing(makeImageSourcePattern()) { match -> String in
        let tagStart = match.output.1
        guard let filename = makeMediaFilename(fromSource: pickSource(from: match.output)),
            let fileData = imageData[filename],
            let mimeType = makeImageMimeType(forFilename: filename)
        else { return String(match.output.0) }
        return "\(tagStart)\"data:\(mimeType);base64,\(fileData.base64EncodedString())\""
    }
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

/// Groups: the tag up to the src value, then the double-quoted, single-quoted and bare value.
private func makeImageSourcePattern() -> Regex<(Substring, Substring, Substring?, Substring?, Substring?)> {
    /(?is)(<img(?=\s)[^>]*?\ssrc\s*=\s*)(?:"([^"]*)"|'([^']*)'|([^\s>"']+))/
}

private func pickSource(from output: (Substring, Substring, Substring?, Substring?, Substring?)) -> Substring {
    output.2 ?? output.3 ?? output.4 ?? ""
}

/// The decoded media filename, or nil for remote, data, empty or nested sources.
private func makeMediaFilename(fromSource rawSource: Substring) -> String? {
    let decodedSource = decodeHTMLEntities(String(rawSource))
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !decodedSource.isEmpty, !decodedSource.hasPrefix("//") else { return nil }
    guard decodedSource.firstMatch(of: /^[a-zA-Z][a-zA-Z0-9+.\-]*:/) == nil else { return nil }
    let filename = decodedSource.removingPercentEncoding ?? decodedSource
    guard !filename.isEmpty, !filename.contains("/"), !filename.contains("\\") else { return nil }
    return filename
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
