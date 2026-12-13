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

@Test("A submitted response round-trips with its status")
func submittedRoundTrips() throws {
    let status = CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000))
    for outcome in [SubmitOutcome.delayStarted(remaining: 300), .unlocked(until: Date(timeIntervalSince1970: 1_800_000_900)), .rejected(reason: "no")] {
        let data = try CurfewCoding.encoder.encode(CurfewResponse.submitted(outcome, status: status))
        #expect(try CurfewCoding.decoder.decode(CurfewResponse.self, from: data) == .submitted(outcome, status: status))
    }
}

@Test("A status from an older daemon without unlockDelay decodes as absent")
func statusWithoutUnlockDelayDecodes() throws {
    let data = try CurfewCoding.encoder.encode(CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000)))
    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    fields.removeValue(forKey: "unlockDelay")
    let olderData = try JSONSerialization.data(withJSONObject: fields)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: olderData).unlockDelay == nil)
}

@Test("A cooling status round-trips with its remaining seconds")
func coolingStatusRoundTrips() throws {
    let status = CurfewStatus(
        shield: true,
        cause: .night,
        period: .night,
        cooldownRemaining: 120,
        grace: 1200,
        unlockCount: 2,
        now: Date(timeIntervalSince1970: 1_800_000_000)
    )
    let data = try CurfewCoding.encoder.encode(CurfewResponse.status(status))
    #expect(try CurfewCoding.decoder.decode(CurfewResponse.self, from: data) == .status(status))
}

@Test("A status from an older daemon without cooldownRemaining decodes as absent")
func statusWithoutCooldownDecodes() throws {
    let data = try CurfewCoding.encoder.encode(CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000)))
    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    fields.removeValue(forKey: "cooldownRemaining")
    let olderData = try JSONSerialization.data(withJSONObject: fields)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: olderData).cooldownRemaining == nil)
}

@Test("A lockdown status request and its answer round-trip")
func lockdownStatusRoundTrips() throws {
    let requestData = try CurfewCoding.encoder.encode(CurfewRequest.lockdownStatus)
    #expect(try CurfewCoding.decoder.decode(CurfewRequest.self, from: requestData) == .lockdownStatus)
    for lockdownEnd in [Date(timeIntervalSince1970: 1_800_000_000), nil] {
        let responseData = try CurfewCoding.encoder.encode(CurfewResponse.lockdown(until: lockdownEnd))
        #expect(try CurfewCoding.decoder.decode(CurfewResponse.self, from: responseData) == .lockdown(until: lockdownEnd))
    }
}

@Test("A status carries the lockdown end, absent from an older daemon")
func statusLockdownRoundTrips() throws {
    let status = CurfewStatus(
        shield: false,
        period: .free,
        lockdownUntil: Date(timeIntervalSince1970: 1_800_000_000),
        grace: 0,
        unlockCount: 0,
        now: Date(timeIntervalSince1970: 1_799_990_000)
    )
    let data = try CurfewCoding.encoder.encode(status)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: data) == status)
    let olderData = try CurfewCoding.encoder.encode(CurfewStatus.unreachable(now: status.now))
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: olderData).lockdownUntil == nil)
}

@Test("A status carries the current protocol version through the wire")
func statusCarriesProtocolVersion() throws {
    let status = CurfewStatus(shield: false, period: .night, grace: 0, unlockCount: 0, now: Date(timeIntervalSince1970: 1_800_000_000))
    let data = try CurfewCoding.encoder.encode(status)
    let decoded = try CurfewCoding.decoder.decode(CurfewStatus.self, from: data)
    #expect(decoded.protocolVersion == CurfewStatus.currentProtocolVersion)
    #expect(!decoded.isDaemonNewerThanAgent)
}

@Test("A status from a daemon without a version counts as compatible")
func statusWithoutVersionIsCompatible() throws {
    var status = CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000))
    status.protocolVersion = nil
    let data = try CurfewCoding.encoder.encode(status)
    let decoded = try CurfewCoding.decoder.decode(CurfewStatus.self, from: data)
    #expect(decoded.protocolVersion == nil)
    #expect(!decoded.isDaemonNewerThanAgent)
}

@Test("A newer daemon version is a mismatch and an older one is not")
func newerDaemonVersionIsMismatch() {
    var status = CurfewStatus.unreachable(now: Date(timeIntervalSince1970: 1_800_000_000))
    status.protocolVersion = CurfewStatus.currentProtocolVersion + 1
    #expect(status.isDaemonNewerThanAgent)
    status.protocolVersion = CurfewStatus.currentProtocolVersion - 1
    #expect(!status.isDaemonNewerThanAgent)
}
