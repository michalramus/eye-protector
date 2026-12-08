import Testing

@testable import CurfewCore

@Test("A leading tilde expands to the given home")
func expandsLeadingTilde() {
    #expect(JournalPath.expandTilde("~/Notes", home: "/Users/a") == "/Users/a/Notes")
    #expect(JournalPath.expandTilde("~", home: "/Users/a") == "/Users/a")
}

@Test("Paths without a leading tilde slash stay as they are")
func keepsOtherPaths() {
    #expect(JournalPath.expandTilde("/var/x", home: "/Users/a") == "/var/x")
    #expect(JournalPath.expandTilde("~bob/x", home: "/Users/a") == "~bob/x")
    #expect(JournalPath.expandTilde("a/~/b", home: "/Users/a") == "a/~/b")
}
