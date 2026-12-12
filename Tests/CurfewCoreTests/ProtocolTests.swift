import Foundation
import Testing

@testable import CurfewCore

@Test("A delaying status round-trips with its remaining seconds")
func delayingStatusRoundTrips() throws {
    let status = CurfewStatus(
        shield: true,
        cause: .night,
        period: .night,
        delayRemaining: 180,
        grace: 1200,
        unlockCount: 2,
        now: Date(timeIntervalSince1970: 1_800_000_000)
    )
    let data = try CurfewCoding.encoder.encode(CurfewResponse.status(status))
    let decoded = try CurfewCoding.decoder.decode(CurfewResponse.self, from: data)
    #expect(decoded == .status(status))
}

@Test("A status without a delay decodes with no remaining seconds")
func statusWithoutDelay() throws {
    let status = CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000))
    let data = try CurfewCoding.encoder.encode(status)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: data).delayRemaining == nil)
}

@Test("A delayStarted response round-trips")
func delayStartedRoundTrips() throws {
    let data = try CurfewCoding.encoder.encode(CurfewResponse.delayStarted(remaining: 300))
    #expect(try CurfewCoding.decoder.decode(CurfewResponse.self, from: data) == .delayStarted(remaining: 300))
}

@Test("A status from an older daemon without unlockDelay decodes with zero")
func statusWithoutUnlockDelayDecodes() throws {
    let data = try CurfewCoding.encoder.encode(CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000)))
    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    fields.removeValue(forKey: "unlockDelay")
    let olderData = try JSONSerialization.data(withJSONObject: fields)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: olderData).unlockDelay == 0)
}
