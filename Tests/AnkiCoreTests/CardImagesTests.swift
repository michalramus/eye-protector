import Testing

@testable import AnkiCore

@Test("Finds the src filename of an img tag")
func findsBasicImage() {
    #expect(findLocalImageFilenames(in: #"<div><img src="cat.jpg"></div>"#) == ["cat.jpg"])
}

@Test("Accepts single quotes, unquoted values, any case and extra attributes")
func findsQuoteAndCaseVariants() {
    let html = #"<IMG class="x" SRC='a.png' alt="y"><img src=b.gif><img   alt="z"  src = "c.webp" />"#
    #expect(findLocalImageFilenames(in: html) == ["a.png", "b.gif", "c.webp"])
}

@Test("Skips remote, data, protocol-relative, empty and nested sources")
func skipsNonLocalSources() {
    let html = """
    <img src="http://x.com/a.png"><img src="HTTPS://x.com/a.png"><img src="data:image/png;base64,AAA">
    <img src="//x.com/a.png"><img src=""><img src="sub/a.png"><img src="file:///a.png"><img>
    """
    #expect(findLocalImageFilenames(in: html).isEmpty)
}

@Test("Decodes percent escapes and HTML entities in filenames")
func decodesFilenames() {
    let html = #"<img src="my%20cat.png"><img src="a&amp;b.png"><img src="caf&#233;.png"><img src="x&#x41;.png">"#
    #expect(findLocalImageFilenames(in: html) == ["my cat.png", "a&b.png", "café.png", "xA.png"])
}

@Test("Returns each filename once and ignores data-src and non-img tags")
func uniqueAndStrict() {
    let html = #"<img src="a.png"><img src="a.png"><img data-src="b.png"><script src="c.js"></script>"#
    #expect(findLocalImageFilenames(in: html) == ["a.png"])
}
