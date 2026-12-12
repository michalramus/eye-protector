import Foundation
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

@Test("Decodes HTML entities in filenames but keeps percent escapes")
func decodesFilenames() {
    let html = #"<img src="a%41.png"><img src="a&amp;b.png"><img src="caf&#233;.png"><img src="x&#x41;.png">"#
    #expect(findLocalImageFilenames(in: html) == ["a%41.png", "a&b.png", "café.png", "xA.png"])
}

@Test("Filenames with control characters are rejected")
func rejectsControlCharacters() {
    let html = #"<img src="a&#0;.png"><img src="b&#127;.png"><img src="c&#10;.png">"#
    #expect(findLocalImageFilenames(in: html).isEmpty)
}

@Test("Replaces a fetched image src with a data URI")
func inlinesFetchedImage() {
    let html = #"<p><img class="x" src="cat.png"></p>"#
    let inlinedHtml = inlineImages(in: html, imageData: ["cat.png": Data("hello".utf8)])
    #expect(inlinedHtml == #"<p><img class="x" src="data:image/png;base64,aGVsbG8="></p>"#)
}

@Test("Picks the MIME type by extension, case-insensitively")
func picksMimeTypes() {
    let expectedTypes = [
        "a.png": "image/png", "a.JPG": "image/jpeg", "a.jpeg": "image/jpeg", "a.gif": "image/gif",
        "a.webp": "image/webp", "a.svg": "image/svg+xml", "a.bmp": "image/bmp",
    ]
    for (filename, mimeType) in expectedTypes {
        #expect(makeImageMimeType(forFilename: filename) == mimeType)
    }
    #expect(makeImageMimeType(forFilename: "a.tiff") == nil)
    #expect(makeImageMimeType(forFilename: "noextension") == nil)
}

@Test("Leaves images without data, with unknown types, or remote untouched")
func leavesUnresolvedImages() {
    let html = #"<img src="missing.png"><img src="a.tiff"><img src="http://x.com/b.png">"#
    let imageData = ["a.tiff": Data("x".utf8), "http://x.com/b.png": Data("x".utf8)]
    #expect(inlineImages(in: html, imageData: imageData) == html)
}

@Test("Inlines every occurrence, matching single quotes and unquoted values")
func inlinesAllOccurrences() {
    let html = #"<img src='my cat.gif'><img src=my%20cat.gif><img src="my cat.gif">"#
    let imageData = ["my cat.gif": Data("hi".utf8), "my%20cat.gif": Data("hi".utf8)]
    let inlinedHtml = inlineImages(in: html, imageData: imageData)
    let dataUri = #""data:image/gif;base64,aGk=""#
    #expect(inlinedHtml == "<img src=\(dataUri)><img src=\(dataUri)><img src=\(dataUri)>")
}

@Test("Returns each filename once and ignores data-src and non-img tags")
func uniqueAndStrict() {
    let html = #"<img src="a.png"><img src="a.png"><img data-src="b.png"><script src="c.js"></script>"#
    #expect(findLocalImageFilenames(in: html) == ["a.png"])
}

@Test("An img tag may hold > inside an attribute value")
func findsSourceAfterGreaterThan() {
    #expect(findLocalImageFilenames(in: #"<img alt="a>b" src="y.png">"#) == ["y.png"])
}

@Test("A src= inside another attribute value is ignored")
func ignoresSourceInsideValue() {
    let html = #"<img alt="see src=x.png" src="y.png"><img title='src="z.png"'>"#
    #expect(findLocalImageFilenames(in: html) == ["y.png"])
}

@Test("An unquoted src does not swallow a self-closing slash")
func unquotedSourceBeforeSlash() {
    #expect(findLocalImageFilenames(in: "<img src=cat.png/>") == ["cat.png"])
    let inlinedHtml = inlineImages(in: "<img src=cat.png/>", imageData: ["cat.png": Data("hi".utf8)])
    #expect(inlinedHtml == #"<img src="data:image/png;base64,aGk="/>"#)
}

@Test("Only the real src attribute is rewritten")
func rewritesOnlyRealSource() {
    let html = #"<img alt="see src=x.png" src="x.png">"#
    let inlinedHtml = inlineImages(in: html, imageData: ["x.png": Data("hi".utf8)])
    #expect(inlinedHtml == #"<img alt="see src=x.png" src="data:image/png;base64,aGk=">"#)
}
