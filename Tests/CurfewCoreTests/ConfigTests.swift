import Foundation
import Testing

@testable import CurfewCore

private func decode(_ json: String) throws -> CurfewConfig {
    try JSONDecoder().decode(CurfewConfig.self, from: Data(json.utf8))
}

// MARK: - TimeOfDay

@Test("A well-formed time of day parses")
func parsesTime() {
    #expect(TimeOfDay("20:00") == TimeOfDay(hour: 20, minute: 0))
    #expect(TimeOfDay("00:00") == TimeOfDay(hour: 0, minute: 0))
    #expect(TimeOfDay("23:59") == TimeOfDay(hour: 23, minute: 59))
}

@Test("Malformed times of day do not parse")
func rejectsMalformedTimes() {
    for text in ["24:00", "7", "ab:cd", "", "12:60", "-1:00", "1:2:3"] {
        #expect(TimeOfDay(text) == nil)
    }
}

@Test("A nonsense hour and minute clamp rather than fail")
func clampsTime() {
    #expect(TimeOfDay(hour: 99, minute: 99) == TimeOfDay(hour: 23, minute: 59))
    #expect(TimeOfDay(hour: -5, minute: -5) == TimeOfDay(hour: 0, minute: 0))
}

@Test("A time of day round-trips through JSON as a plain string")
func timeRoundTrips() throws {
    let time = TimeOfDay(hour: 20, minute: 0)
    let data = try JSONEncoder().encode([time])
    #expect(String(decoding: data, as: UTF8.self) == "[\"20:00\"]")
    #expect(try JSONDecoder().decode([TimeOfDay].self, from: data) == [time])
}

// MARK: - CurfewConfig decoding

@Test("A config holding one key keeps every other field at its default")
func partialConfig() throws {
    let config = try decode(#"{"nightStart":"22:30"}"#)
    #expect(config.nightStart == TimeOfDay(hour: 22, minute: 30))
    #expect(
        config == CurfewConfig(nightStart: TimeOfDay(hour: 22, minute: 30))
    )
    #expect(config.nightEnd == CurfewConfig.default.nightEnd)
    #expect(config.weekendDays == CurfewConfig.default.weekendDays)
    #expect(config.nightGrace == CurfewConfig.default.nightGrace)
    #expect(config.weekendGrace == CurfewConfig.default.weekendGrace)
    #expect(config.warningLead == CurfewConfig.default.warningLead)
    #expect(config.challengeLength == CurfewConfig.default.challengeLength)
}

@Test("An empty config decodes to the default")
func emptyConfigIsDefault() throws {
    #expect(try decode("{}") == CurfewConfig.default)
}

@Test("A full config round-trips")
func configRoundTrips() throws {
    let config = CurfewConfig(
        nightStart: TimeOfDay(hour: 21, minute: 15),
        nightEnd: TimeOfDay(hour: 7, minute: 30),
        weekendDays: [6, 7],
        nightGrace: 600,
        weekendGrace: 900,
        warningLead: 60,
        challengeLength: 50
    )
    let data = try JSONEncoder().encode(config)
    #expect(try JSONDecoder().decode(CurfewConfig.self, from: data) == config)
}

@Test("A nightStart that is not a valid time fails to decode")
func invalidTimeThrows() {
    #expect(throws: DecodingError.self) { try decode(#"{"nightStart":"25:00"}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"nightStart":"banana"}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"nightStart":2000}"#) }
}

// MARK: - CurfewConfig clamping

@Test("Grace is clamped to its bounds")
func graceClamps() {
    let tooShort = CurfewConfig(nightGrace: 1, weekendGrace: 1)
    #expect(tooShort.nightGrace == CurfewConfig.graceBounds.lowerBound)
    #expect(tooShort.weekendGrace == CurfewConfig.graceBounds.lowerBound)

    let tooLong = CurfewConfig(nightGrace: 10 * 3600, weekendGrace: 10 * 3600)
    #expect(tooLong.nightGrace == CurfewConfig.graceBounds.upperBound)
    #expect(tooLong.weekendGrace == CurfewConfig.graceBounds.upperBound)
}

@Test("Challenge length is clamped to its bounds")
func challengeClamps() {
    #expect(CurfewConfig(challengeLength: 3).challengeLength == CurfewConfig.challengeBounds.lowerBound)
    #expect(CurfewConfig(challengeLength: 5000).challengeLength == CurfewConfig.challengeBounds.upperBound)
}

@Test("Out-of-range values clamp when decoded too")
func decodedValuesClamp() throws {
    let config = try decode(#"{"nightGrace":1,"challengeLength":5000}"#)
    #expect(config.nightGrace == CurfewConfig.graceBounds.lowerBound)
    #expect(config.challengeLength == CurfewConfig.challengeBounds.upperBound)
}

@Test("The warning lead is clamped to the shorter grace")
func warningLeadClamps() {
    let config = CurfewConfig(nightGrace: 300, weekendGrace: 1800, warningLead: 1000)
    #expect(config.warningLead == 300)

    let swapped = CurfewConfig(nightGrace: 1800, weekendGrace: 300, warningLead: 1000)
    #expect(swapped.warningLead == 300)
}

@Test("Weekday numbers outside 1 to 7 are dropped")
func weekendDaysFilter() {
    let config = CurfewConfig(weekendDays: [0, 1, 7, 8, -3])
    #expect(config.weekendDays == [1, 7])
}

// MARK: - Journal directory

@Test("The journal directory is off by default")
func journalDirectoryDefaultsToNil() throws {
    #expect(CurfewConfig.default.journalDirectory == nil)
    #expect(try decode("{}").journalDirectory == nil)
}

@Test("A journal directory decodes and round-trips")
func journalDirectoryRoundTrips() throws {
    let config = try decode(#"{"journalDirectory":"~/Journal"}"#)
    #expect(config.journalDirectory == "~/Journal")
    let data = try JSONEncoder().encode(config)
    #expect(try JSONDecoder().decode(CurfewConfig.self, from: data) == config)
}

@Test("A status without a journal directory decodes, and one with it round-trips")
func statusJournalDirectory() throws {
    let status = CurfewStatus(
        shield: false, period: .night, grace: 60, unlockCount: 0,
        now: Date(timeIntervalSince1970: 0), journalDirectory: "/tmp/j"
    )
    let data = try CurfewCoding.encoder.encode(status)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: data) == status)

    let old = CurfewStatus(shield: false, period: .night, grace: 60, unlockCount: 0, now: Date(timeIntervalSince1970: 0))
    var object = try #require(
        JSONSerialization.jsonObject(with: CurfewCoding.encoder.encode(old)) as? [String: Any])
    object.removeValue(forKey: "journalDirectory")
    let stripped = try JSONSerialization.data(withJSONObject: object)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: stripped).journalDirectory == nil)
}

// MARK: - unlockDelay

@Test("The unlock delay defaults to five minutes, also when the key is missing")
func unlockDelayDefaults() throws {
    #expect(CurfewConfig.default.unlockDelay == 300)
    #expect(try decode("{}").unlockDelay == 300)
}

@Test("The unlock delay is clamped to its bounds, zero stays zero")
func unlockDelayClamps() throws {
    #expect(CurfewConfig(unlockDelay: -5).unlockDelay == 0)
    #expect(CurfewConfig(unlockDelay: 0).unlockDelay == 0)
    #expect(CurfewConfig(unlockDelay: 99_999).unlockDelay == 3600)
    #expect(try decode(#"{"unlockDelay":99999}"#).unlockDelay == 3600)
}

@Test("The unlock delay round-trips")
func unlockDelayRoundTrips() throws {
    let config = CurfewConfig(unlockDelay: 90)
    let data = try JSONEncoder().encode(config)
    #expect(try JSONDecoder().decode(CurfewConfig.self, from: data).unlockDelay == 90)
}

// MARK: - challengeCooldown

@Test("The challenge cooldown defaults to five minutes, also when the key is missing")
func challengeCooldownDefaults() throws {
    #expect(CurfewConfig.default.challengeCooldown == 300)
    #expect(try decode("{}").challengeCooldown == 300)
}

@Test("The challenge cooldown is clamped to its bounds, zero stays zero")
func challengeCooldownClamps() throws {
    #expect(CurfewConfig(challengeCooldown: -5).challengeCooldown == 0)
    #expect(CurfewConfig(challengeCooldown: 0).challengeCooldown == 0)
    #expect(CurfewConfig(challengeCooldown: 99_999).challengeCooldown == 3600)
    #expect(try decode(#"{"challengeCooldown":99999}"#).challengeCooldown == 3600)
}

@Test("The challenge cooldown round-trips")
func challengeCooldownRoundTrips() throws {
    let config = CurfewConfig(challengeCooldown: 90)
    let data = try JSONEncoder().encode(config)
    #expect(try JSONDecoder().decode(CurfewConfig.self, from: data).challengeCooldown == 90)
}
