import Foundation

/// Unique media filenames that `<img src>` tags in the card HTML point at, in order of appearance.
public func findLocalImageFilenames(in html: String) -> [String] {
    var imageFilenames: [String] = []
    let imageSourcePattern = /(?is)<img(?=\s)[^>]*?\ssrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))/
    for match in html.matches(of: imageSourcePattern) {
        let rawSource = match.output.1 ?? match.output.2 ?? match.output.3 ?? ""
        guard let filename = makeMediaFilename(fromSource: rawSource) else { continue }
        if !imageFilenames.contains(filename) { imageFilenames.append(filename) }
    }
    return imageFilenames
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
