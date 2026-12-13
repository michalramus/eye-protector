import Testing

@testable import MediaGuardCore

@Test("Nothing to save before the shield state is known")
func nothingToSaveAtStart() {
    #expect(!HoldSync().needsSave)
}

@Test("A wanted hold needs saving until a save succeeds")
func wantedHoldNeedsSave() {
    var holdSync = HoldSync()
    holdSync.want(true)
    #expect(holdSync.needsSave)
    holdSync.markSaved(true)
    #expect(!holdSync.needsSave)
    holdSync.want(false)
    #expect(holdSync.needsSave)
}
