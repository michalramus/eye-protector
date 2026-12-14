import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import MediaGuardCore

/// Pauses Now Playing and mutes the output while a shield is up, and restores the output after.
/// When something still plays, presses the play/pause key, see `PlaybackPauser`.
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
    private var playbackPauser = PlaybackPauser()
    /// Changes with every shield up and down, so a check scheduled for an older episode is dropped.
    private var playbackEpisodeID = 0
    private var hasRequestedPostAccess = false

    init(holder: String, store: MediaGuardStore) {
        self.holder = holder
        self.store = store
    }

    func setHolding(_ holding: Bool) {
        if holdSync.isHoldWanted != holding { startPlaybackEpisode(holding) }
        holdSync.want(holding)
        saveHold()
    }

    /// Starts or ends the play/pause key attempts for one shield episode.
    private func startPlaybackEpisode(_ holding: Bool) {
        playbackEpisodeID += 1
        guard holding else {
            playbackPauser.end()
            return
        }
        playbackPauser.begin(at: Date())
        schedulePlaybackCheck(after: 1)
    }

    /// The one chain of playback checks for the current episode; each check schedules the next.
    private func schedulePlaybackCheck(after delay: TimeInterval) {
        let episodeID = playbackEpisodeID
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard episodeID == playbackEpisodeID, holdSync.isHoldWanted == true else { return }
            let hasSentKey = checkPlayback()
            schedulePlaybackCheck(after: hasSentKey ? 1.5 : 3)
        }
    }

    /// Presses play/pause when a media app still plays behind the shield; true when it pressed.
    /// Only the holder named key sender in the shared record presses, so two apps never toggle twice.
    /// With no key sender at all the checks still run, only to ask for the permission when a key is due.
    private func checkPlayback() -> Bool {
        guard playbackPauser.isCheckDue(at: Date()) else { return false }
        let record = store.readRecord()
        let isKeySender = record.canSendKeys(holder)
        guard isKeySender || record.keySender == nil else { return false }
        let action = playbackPauser.check(
            playing: AudioProcesses.readPlaying(), at: Date(), canPostKeys: { canPostKeys() && isKeySender })
        guard action == .sendMediaKey else { return false }
        NSLog("media guard: a media app still plays, pressing play/pause")
        // NSEvent is AppKit, so the key is built and posted on the main thread.
        DispatchQueue.main.async { MainActor.assumeIsolated { MediaKey.postPlayPause() } }
        return true
    }

    /// True when this app may post key events; asks the user once per launch otherwise.
    private func canPostKeys() -> Bool {
        if CGPreflightPostEventAccess() { return true }
        if !hasRequestedPostAccess {
            hasRequestedPostAccess = true
            NSLog("media guard: no Accessibility permission, asking; until then only mute works")
            DispatchQueue.main.async { _ = CGRequestPostEventAccess() }
        }
        return false
    }

    /// Writes the wanted hold or release; a failure is retried on the next re-check.
    private func saveHold() {
        guard let holding = holdSync.isHoldWanted else { return }
        let holder = self.holder
        let pid = getpid()
        let hasKeyPermission = holding && CGPreflightPostEventAccess()
        let isSaved = perform { record in
            holding
                ? record.hold(holder, pid: pid, output: OutputDevice.read(), hasKeyPermission: hasKeyPermission)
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

/// Presses the system play/pause media key, which toggles the Now Playing app.
/// Needs the Accessibility permission; without it the event is dropped.
@MainActor
private enum MediaKey {
    /// `NX_KEYTYPE_PLAY`.
    private static let playKeyCode = 16
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`.
    private static let auxControlSubtype: Int16 = 8

    static func postPlayPause() {
        post(isKeyDown: true)
        post(isKeyDown: false)
    }

    private static func post(isKeyDown: Bool) {
        // `NX_KEYDOWN` and `NX_KEYUP`.
        let keyState = isKeyDown ? 0xA : 0xB
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(keyState << 8)),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: auxControlSubtype,
            data1: (playKeyCode << 16) | (keyState << 8),
            data2: -1)
        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}

/// Processes CoreAudio reports as sending sound to an output right now.
private enum AudioProcesses {
    static func readPlaying() -> Set<PlayingProcess> {
        var playingProcesses = Set<PlayingProcess>()
        for processID in readProcessIDs() {
            let isRunningOutput: UInt32? = getValue(processID, selector: kAudioProcessPropertyIsRunningOutput)
            guard isRunningOutput == 1, let pid: pid_t = getValue(processID, selector: kAudioProcessPropertyPID)
            else { continue }
            playingProcesses.insert(PlayingProcess(pid: pid, bundleID: readBundleID(processID)))
        }
        return playingProcesses
    }

    private static func readProcessIDs() -> [AudioObjectID] {
        var address = makeAddress(kAudioHardwarePropertyProcessObjectList)
        let systemID = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemID, &address, 0, nil, &size) == noErr else { return [] }
        var processIDs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(systemID, &address, 0, nil, &size, &processIDs) == noErr else { return [] }
        return Array(processIDs.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// Empty for a process without a bundle.
    private static func readBundleID(_ processID: AudioObjectID) -> String {
        var address = makeAddress(kAudioProcessPropertyBundleID)
        var bundleID: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(processID, &address, 0, nil, &size, &bundleID) == noErr else { return "" }
        return bundleID?.takeRetainedValue() as String? ?? ""
    }

    private static func getValue<Value: BitwiseCopyable>(
        _ processID: AudioObjectID, selector: AudioObjectPropertySelector
    ) -> Value? {
        var address = makeAddress(selector)
        var size = UInt32(MemoryLayout<Value>.size)
        let valuePointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
        defer { valuePointer.deallocate() }
        let status = AudioObjectGetPropertyData(processID, &address, 0, nil, &size, valuePointer)
        return status == noErr ? valuePointer.pointee : nil
    }

    private static func makeAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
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
