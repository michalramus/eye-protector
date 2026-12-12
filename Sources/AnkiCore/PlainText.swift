/// Card HTML reduced to its text: style and script blocks and well-formed tags removed, a lone `<` escaped.
public func makePlainText(of html: String) -> String {
    html
        .replacing(/(?is)<style\b[^>]*>.*?<\/style\s*>/, with: "")
        .replacing(/(?is)<script\b[^>]*>.*?<\/script\s*>/, with: "")
        .replacing(/<[a-zA-Z\/!][^>]*>/, with: "")
        .replacingOccurrences(of: "<", with: "&lt;")
}
