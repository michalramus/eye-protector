import AudioToolbox
import CoreAudio
import Foundation
import MediaGuardCore

/// Pauses Now Playing and mutes the output while a shield is up, and restores the output after.
///
/// All work runs on a private queue so the main thread never waits on the shared lock.
@MainActor
public final class MediaGuard {
    private let worker: MediaGuardWorker
    private var isShieldUp: Bool?
    private let recheckTimer: any DispatchSourceTimer

    /// `holder` names this app in the record shared with the other shield app.
    public init(holder: String, recheckInterval: TimeInterval = 3) {
        let worker = MediaGuardWorker(holder: holder, store: MediaGuardStore(path: Self.makeStorePath()))
        self.worker = worker
        recheckTimer = DispatchSource.makeTimerSource(queue: worker.queue)
        recheckTimer.schedule(deadline: .now() + recheckInterval, repeating: recheckInterval)
        // Sendable so the handler is not main-actor isolated; it runs on the worker queue.
        recheckTimer.setEventHandler { @Sendable in worker.recheck() }
        recheckTimer.resume()
    }

    /// Holds or releases on change; the first call also clears a hold left by a crash.
    public func setShieldUp(_ shieldUp: Bool) {
        guard isShieldUp != shieldUp else { return }
        isShieldUp = shieldUp
        let worker = self.worker
        worker.queue.async { worker.setHolding(shieldUp) }
    }

    /// Releases before the process ends; waits at most `timeout` for the release to finish.
    public func releaseNow(timeout: TimeInterval = 1) {
        isShieldUp = false
        let worker = self.worker
        let releaseFinished = DispatchSemaphore(value: 0)
        worker.queue.async {
            worker.setHolding(false)
            releaseFinished.signal()
        }
        if releaseFinished.wait(timeout: .now() + timeout) == .timedOut {
            NSLog("media guard: release did not finish in time")
        }
    }

    /// The record shared by both apps of this user.
    private static func makeStorePath() -> String {
        NSHomeDirectory() + "/Library/Application Support/MediaGuard/record.json"
    }
}

/// The queue-bound half of `MediaGuard`.
private final class MediaGuardWorker: @unchecked Sendable {
    let queue = DispatchQueue(label: "eye-protector.media-guard")
    private let holder: String
    private let store: MediaGuardStore
    /// Only touched on `queue`, like `pauseCadence`.
    private var holdSync = HoldSync()
    private var pauseCadence = PauseCadence(interval: 30)

    init(holder: String, store: MediaGuardStore) {
        self.holder = holder
        self.store = store
    }

    func setHolding(_ holding: Bool) {
        holdSync.want(holding)
        saveHold()
    }

    /// Writes the wanted hold or release; a failure is retried on the next re-check.
    private func saveHold() {
        guard let holding = holdSync.isHoldWanted else { return }
        let holder = self.holder
        let pid = getpid()
        let isSaved = perform { record in
            holding
                ? record.hold(holder, pid: pid, output: OutputDevice.read())
                : record.release(holder)
        }
        if isSaved { holdSync.markSaved(holding) }
    }

    /// Retries a failed save, silences again while holding, and drops holders whose app died.
    /// Takes the lock only when a dry run on the unlocked record finds something to do.
    func recheck() {
        if holdSync.needsSave {
            saveHold()
            return
        }
        let isHolding = holdSync.isHoldSaved == true
        guard isHolding || store.hasRecord else { return }
        let holder = self.holder
        let pid = getpid()
        let isPauseDue = isHolding && pauseCadence.isDue(at: Date())
        let change = { (record: inout MediaGuardRecord) -> [MediaGuardAction] in
            let restoreActions = record.dropHolders(isAlive: Self.isProcessAlive)
            guard isHolding else { return restoreActions }
            let output = OutputDevice.read()
            return restoreActions + record.recheck(holder, pid: pid, output: output, isPauseDue: isPauseDue)
        }

        let savedRecord = store.readRecord()
        var previewRecord = savedRecord
        let previewActions = change(&previewRecord)
        guard !previewActions.isEmpty || previewRecord != savedRecord else { return }
        perform(change)
    }

    /// Saves the change, then runs its actions, inside the lock; false when saving failed.
    @discardableResult
    private func perform(_ change: (inout MediaGuardRecord) -> [MediaGuardAction]) -> Bool {
        do {
            try store.perform(change, execute: execute)
            return true
        } catch {
            NSLog("media guard: %@", String(describing: error))
            return false
        }
    }

    private func execute(_ action: MediaGuardAction) {
        switch action {
        case .pause:
            NowPlaying.pause()
            pauseCadence.markPaused(at: Date())
        case .mute: OutputDevice.setMuted(true)
        case .unmute: OutputDevice.setMuted(false)
        case .setVolume(let volume): OutputDevice.setVolume(volume)
        }
    }

    private static func isProcessAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

/// Sends pause to whatever is Now Playing, through the private MediaRemote framework.
/// Silently does nothing if the framework or symbol is missing.
private enum NowPlaying {
    private typealias SendCommand = @convention(c) (Int32, CFDictionary?) -> Bool

    /// `kMRPause`; pause rather than toggle, which could start playback.
    private static let pauseCommand: Int32 = 1

    private static let sendCommand: SendCommand? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let handle = dlopen(path, RTLD_LAZY),
            let symbol = dlsym(handle, "MRMediaRemoteSendCommand")
        else { return nil }
        return unsafeBitCast(symbol, to: SendCommand.self)
    }()

    static func pause() {
        _ = sendCommand?(pauseCommand, nil)
    }
}

/// Mute and volume of the default output device through CoreAudio.
private enum OutputDevice {
    private static let muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioObjectPropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static let volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioObjectPropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    static func read() -> OutputReading {
        guard let deviceID = getDefaultDeviceID() else { return OutputReading(isMuted: nil, volume: nil) }
        let muteValue: UInt32? = getValue(deviceID, address: muteAddress)
        let volumeValue: Float32? =
            canSetValue(deviceID, address: volumeAddress) ? getValue(deviceID, address: volumeAddress) : nil
        return OutputReading(
            isMuted: muteValue.map { $0 != 0 },
            canSetMute: canSetValue(deviceID, address: muteAddress),
            volume: volumeValue)
    }

    static func setMuted(_ muted: Bool) {
        guard let deviceID = getDefaultDeviceID() else { return }
        setValue(deviceID, address: muteAddress, value: UInt32(muted ? 1 : 0))
    }

    static func setVolume(_ volume: Float) {
        guard let deviceID = getDefaultDeviceID() else { return }
        setValue(deviceID, address: volumeAddress, value: Float32(volume))
    }

    private static func getDefaultDeviceID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    /// True when the device has the property and lets it be changed.
    private static func canSetValue(_ deviceID: AudioObjectID, address: AudioObjectPropertyAddress) -> Bool {
        var propertyAddress = address
        guard AudioObjectHasProperty(deviceID, &propertyAddress) else { return false }
        var isSettable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(deviceID, &propertyAddress, &isSettable) == noErr && isSettable.boolValue
    }

    /// The property's value, or nil when the device lacks it.
    private static func getValue<Value: BitwiseCopyable>(_ deviceID: AudioObjectID, address: AudioObjectPropertyAddress) -> Value? {
        var propertyAddress = address
        guard AudioObjectHasProperty(deviceID, &propertyAddress) else { return nil }
        var size = UInt32(MemoryLayout<Value>.size)
        let valuePointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
        defer { valuePointer.deallocate() }
        let status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &size, valuePointer)
        return status == noErr ? valuePointer.pointee : nil
    }

    private static func setValue<Value: BitwiseCopyable>(_ deviceID: AudioObjectID, address: AudioObjectPropertyAddress, value: Value) {
        var propertyAddress = address
        var propertyValue = value
        let size = UInt32(MemoryLayout<Value>.size)
        let status = AudioObjectSetPropertyData(deviceID, &propertyAddress, 0, nil, size, &propertyValue)
        if status != noErr { NSLog("media guard: setting output property failed (%d)", status) }
    }
}
