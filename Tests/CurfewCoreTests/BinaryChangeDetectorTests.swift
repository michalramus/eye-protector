import Testing

@testable import CurfewCore

private let oldBinary = BinaryIdentity(inode: 10, modifiedAt: 100, size: 5000)
private let newBinary = BinaryIdentity(inode: 11, modifiedAt: 200, size: 5200)

@Test("A changed binary restarts on the second identical sighting")
func changedBinaryRestartsWhenStable() {
    var detector = BinaryChangeDetector(startupIdentity: oldBinary)
    #expect(detector.observe(newBinary) == false)
    #expect(detector.observe(newBinary) == true)
}

@Test("An unchanged binary never restarts")
func unchangedBinaryNeverRestarts() {
    var detector = BinaryChangeDetector(startupIdentity: oldBinary)
    for _ in 0..<5 { #expect(detector.observe(oldBinary) == false) }
}

@Test("A missing file resets the stable count")
func missingFileResetsCount() {
    var detector = BinaryChangeDetector(startupIdentity: oldBinary)
    #expect(detector.observe(newBinary) == false)
    #expect(detector.observe(nil) == false)
    #expect(detector.observe(newBinary) == false)
    #expect(detector.observe(newBinary) == true)
}

@Test("A file still changing between checks does not restart")
func changingFileDoesNotRestart() {
    let growingBinary = BinaryIdentity(inode: 11, modifiedAt: 200, size: 100)
    var detector = BinaryChangeDetector(startupIdentity: oldBinary)
    #expect(detector.observe(growingBinary) == false)
    #expect(detector.observe(newBinary) == false)
    #expect(detector.observe(newBinary) == true)
}

@Test("A change that reverts to the startup binary restarts nothing")
func revertedBinaryDoesNotRestart() {
    var detector = BinaryChangeDetector(startupIdentity: oldBinary)
    #expect(detector.observe(newBinary) == false)
    #expect(detector.observe(oldBinary) == false)
    #expect(detector.observe(newBinary) == false)
}
