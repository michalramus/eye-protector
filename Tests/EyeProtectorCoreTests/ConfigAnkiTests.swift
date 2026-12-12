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
