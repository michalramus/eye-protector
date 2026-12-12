import Testing

@testable import EyeProtectorCore

@Test("Anki is off by default with an empty deck and two cards")
func ankiDefaults() {
    let config = Config.default
    #expect(!config.ankiEnabled)
    #expect(config.ankiDeck == "")
    #expect(config.ankiCardCount == 2)
}

@Test("Anki card count is clamped to 1 through 10")
func ankiCardCountClamps() {
    #expect(Config(ankiCardCount: 0).ankiCardCount == 1)
    #expect(Config(ankiCardCount: -4).ankiCardCount == 1)
    #expect(Config(ankiCardCount: 99).ankiCardCount == 10)
    #expect(Config(ankiCardCount: 5).ankiCardCount == 5)
}

@Test("Anki settings are kept as given")
func ankiSettingsKept() {
    let config = Config(ankiEnabled: true, ankiDeck: "Spanish")
    #expect(config.ankiEnabled)
    #expect(config.ankiDeck == "Spanish")
}

@Test("Replacing carries the cycle and Anki settings")
func replacingKeepsAnkiSettings() {
    let base = Config(ankiEnabled: true, ankiDeck: "Spanish", ankiCardCount: 5)
    let replaced = base.replacing(
        sessionLength: 600, breakLength: 20, warningEnabled: false, launchAtLogin: true,
        ankiEnabled: true, ankiDeck: "Spanish", ankiCardCount: 5)
    #expect(replaced.sessionLength == 600)
    #expect(replaced.breakLength == 20)
    #expect(!replaced.warningEnabled)
    #expect(replaced.launchAtLogin)
    #expect(replaced.ankiEnabled)
    #expect(replaced.ankiDeck == "Spanish")
    #expect(replaced.ankiCardCount == 5)
}

@Test("A Warning lead clamped by a short Session returns when the Session grows again")
func warningLeadClampIsNotSticky() {
    let base = Config(sessionLength: 1800, warningLead: 300)
    let shortened = base.replacing(
        sessionLength: 120, breakLength: 30, warningEnabled: true, launchAtLogin: false,
        ankiEnabled: false, ankiDeck: "", ankiCardCount: 2)
    #expect(shortened.warningLead == 120)
    let regrown = shortened.replacing(
        sessionLength: 1800, breakLength: 30, warningEnabled: true, launchAtLogin: false,
        ankiEnabled: false, ankiDeck: "", ankiCardCount: 2)
    #expect(regrown.warningLead == 300)
}

@Test("A NaN length falls to the lower bound")
func nanLengthClamps() {
    #expect(Config(sessionLength: .nan, breakLength: .nan).sessionLength == 60)
    #expect(Config(sessionLength: .nan, breakLength: .nan).breakLength == 5)
}

@Test("A stored Warning lead is finite and within the Session bounds")
func requestedWarningLeadIsBounded() {
    #expect(Config(warningLead: .infinity).requestedWarningLead == Config.defaultWarningLead)
    #expect(Config(warningLead: -.infinity).requestedWarningLead == Config.defaultWarningLead)
    #expect(Config(warningLead: .nan).requestedWarningLead == Config.defaultWarningLead)
    #expect(Config(warningLead: 1e9).requestedWarningLead == Config.sessionBounds.upperBound)
    #expect(Config(warningLead: -5).requestedWarningLead == 0)
}

@Test("Replacing can change the Anki settings")
func replacingChangesAnkiSettings() {
    let replaced = Config().replacing(
        sessionLength: 600,
        breakLength: 30,
        warningEnabled: true,
        launchAtLogin: false,
        ankiEnabled: true,
        ankiDeck: "French",
        ankiCardCount: 7
    )
    #expect(replaced.ankiEnabled)
    #expect(replaced.ankiDeck == "French")
    #expect(replaced.ankiCardCount == 7)
}
