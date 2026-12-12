import Testing

@testable import AnkiCore

@Test("Tags are stripped and the text kept")
func plainTextStripsTags() {
    #expect(makePlainText(of: "<b>Hello</b> <i>world</i><br>!") == "Hello world!")
}

@Test("Style and script blocks are removed with their content, any case")
func plainTextDropsStyleAndScript() {
    let html = "<STYLE>.a{color:red}</STYLE>Hi<script type=\"x\">\nalert(1)\n</Script>there"
    #expect(makePlainText(of: html) == "Hithere")
}

@Test("Text after a lone less-than sign is kept and escaped")
func plainTextKeepsLoneLessThan() {
    #expect(makePlainText(of: "1 < 2 and <b>3</b>") == "1 &lt; 2 and 3")
}

@Test("Comments and doctype-like tags are stripped")
func plainTextStripsBangTags() {
    #expect(makePlainText(of: "<!-- c -->A<!DOCTYPE html>B") == "AB")
}
