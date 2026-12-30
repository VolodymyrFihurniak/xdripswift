import Foundation
import AVFoundation
import os

/// Allows playback and cancellation to be tested without producing audio.
protocol AlarmAudioPlaying: AnyObject {
    var numberOfLoops: Int { get set }
    var volume: Float { get set }
    var delegate: AVAudioPlayerDelegate? { get set }
    func play() -> Bool
    func pause()
    func stop()
}

extension AVAudioPlayer: AlarmAudioPlaying {}

/// Where an alarm sound file is: the bundled sounds first, then the ones the person imported.
enum AlarmSoundFiles {
    /// Plays nothing: for a notification that should only vibrate, and to keep the app running while a sound waits.
    static let silence = "20ms-of-silence.caf"

    /// iOS looks here, besides the app bundle, for the sound of a notification.
    static var importedDirectory: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library", isDirectory: true)
        return library.appendingPathComponent("Sounds", isDirectory: true)
    }

    static func url(for fileName: String, bundle: Bundle = .main, imported: URL = AlarmSoundFiles.importedDirectory) -> URL? {
        guard !fileName.isEmpty else { return nil }
        if let bundled = bundle.url(forResource: fileName, withExtension: "") { return bundled }
        let file = imported.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// The file behind an alarm type's sound name: a built-in sound, else an imported one, else the xDrip sound.
    static func fileName(forSoundName name: String, imported: URL = AlarmSoundFiles.importedDirectory) -> String {
        let builtIn = ConstantsSounds.allSoundsBySoundNameAndFileName()
        if let index = builtIn.soundNames.firstIndex(of: name) { return builtIn.fileNames[index] }
        let custom = CustomAlarmSounds.fileName(for: name)
        if FileManager.default.fileExists(atPath: imported.appendingPathComponent(custom).path) { return custom }
        return ConstantsSounds.getSoundFile(forSound: .xdripalert)
    }
}

/// Alarm sounds the person imported from a file. iOS plays a notification sound only when it is shorter than
/// 30 seconds and PCM, so every import becomes a 16-bit CAF in Library/Sounds, named `custom~<name>.caf`.
/// The alarm type stores the name, as it does for the built-in sounds.
enum CustomAlarmSounds {
    static let filePrefix = "custom~"
    static let maximumDuration: TimeInterval = 29.5
    private static let maximumNameLength = 40

    enum ImportError: Error {
        case unreadable
    }

    static func isCustom(fileName: String) -> Bool { fileName.hasPrefix(filePrefix) }

    static func fileName(for name: String) -> String { "\(filePrefix)\(name).caf" }

    static func names(in directory: URL = AlarmSoundFiles.importedDirectory) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasPrefix(filePrefix) && $0.hasSuffix(".caf") }
            .map { String($0.dropFirst(filePrefix.count).dropLast(4)) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The imported file's own name, fit for a file name and different from every `taken` sound name.
    static func uniqueName(for original: String, taken: [String]) -> String {
        let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        var base = original.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasPrefix(".") { base.removeFirst() }
        base = String(base.prefix(maximumNameLength)).trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Sound" }
        let used = Set(taken.map { $0.lowercased() })
        var name = base
        var number = 2
        while used.contains(name.lowercased()) {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    /// Copies at most the first 29.5 seconds of an audio file into Library/Sounds and returns the sound's name.
    /// `reserved` are names that mean something else in the sound list.
    static func importSound(from source: URL, reserved: [String] = [], into directory: URL = AlarmSoundFiles.importedDirectory) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard input.length > 0, format.sampleRate > 0, format.channelCount <= 2 else { throw ImportError.unreadable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = uniqueName(for: source.deletingPathExtension().lastPathComponent,
                              taken: ConstantsSounds.allSoundsBySoundNameAndFileName().soundNames + names(in: directory) + reserved)
        let destination = directory.appendingPathComponent(fileName(for: name))
        do {
            try copy(input, format: format, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return name
    }

    /// The output file is closed when this returns.
    private static func copy(_ input: AVAudioFile, format: AVAudioFormat, to destination: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw ImportError.unreadable }
        let end = min(input.length, AVAudioFramePosition(maximumDuration * format.sampleRate))
        while input.framePosition < end {
            try input.read(into: buffer, frameCount: AVAudioFrameCount(min(8192, end - input.framePosition)))
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }

    static func delete(_ name: String, from directory: URL = AlarmSoundFiles.importedDirectory) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName(for: name)))
    }
}

/// Plays audio through the playback session, overriding the silent switch.
class SoundPlayer: NSObject, AVAudioPlayerDelegate {
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryPlaySound)
    // Audio route negotiation must not block the main thread.
    private static let activationQueue = DispatchQueue(label: "SoundPlayer.audioSessionActivation")

    private var audioPlayer: AlarmAudioPlaying?
    /// The sound that waits while the phone only vibrates.
    private var delayedPlayer: AlarmAudioPlaying?
    private var cancelDelayedStart: (() -> Void)?
    private var playbackID: UUID?
    private var activationID: UUID?
    private var repeats = false
    private var interrupted = false
    private var paused = false
    private var completion: (() -> Void)?
    private var repeatVibration: (() -> Void)?
    private var vibrationID: UUID?
    private var cancelVibration: (() -> Void)?
    private var observers = [NSObjectProtocol]()
    private let activateSession: (@escaping (Error?) -> Void) -> Void
    private let makePlayer: (URL) throws -> AlarmAudioPlaying
    private let scheduleVibration: (@escaping () -> Void) -> (() -> Void)
    private let scheduleStart: (TimeInterval, @escaping () -> Void) -> (() -> Void)

    init(
        activateSession: @escaping (@escaping (Error?) -> Void) -> Void = SoundPlayer.activateAudioSession,
        makePlayer: @escaping (URL) throws -> AlarmAudioPlaying = { try AVAudioPlayer(contentsOf: $0) },
        scheduleVibration: @escaping (@escaping () -> Void) -> (() -> Void) = SoundPlayer.scheduleRepeatedVibration,
        scheduleStart: @escaping (TimeInterval, @escaping () -> Void) -> (() -> Void) = SoundPlayer.scheduleOnce
    ) {
        self.activateSession = activateSession
        self.makePlayer = makePlayer
        self.scheduleVibration = scheduleVibration
        self.scheduleStart = scheduleStart
        super.init()
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            let options = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            self?.handleInterruption(type: type, shouldResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            self?.interrupted = false
            self?.stopPlaying()
        })
    }

    static func activateAudioSession(completion: @escaping (Error?) -> Void) {
        activationQueue.async {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, options: .mixWithOthers)
                try session.setActive(true)
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }

    private static func scheduleRepeatedVibration(action: @escaping () -> Void) -> (() -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Repeat the standard vibration once per second while the sound loops.
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler(handler: action)
        timer.resume()
        return { timer.cancel() }
    }

    private static func scheduleOnce(after delay: TimeInterval, action: @escaping () -> Void) -> (() -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler(handler: action)
        timer.resume()
        return { timer.cancel() }
    }

    /// Play the file once unless repetition is requested. With `startDelay` the phone only vibrates
    /// (when `repeatVibration` is given) until then, while silence keeps the app running.
    func playSound(soundFileName: String, repeatSound: Bool = false, repeatVibration: (() -> Void)? = nil,
                   startDelay: TimeInterval = 0, onFinished: (() -> Void)? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.playSound(soundFileName: soundFileName, repeatSound: repeatSound, repeatVibration: repeatVibration,
                                startDelay: startDelay, onFinished: onFinished)
            }
            return
        }
        stopPlaying()
        playbackID = UUID()
        repeats = repeatSound
        self.repeatVibration = repeatVibration
        completion = onFinished
        do {
            let sound = try preparedPlayer(for: soundFileName, loops: repeatSound)
            if startDelay > 0 {
                delayedPlayer = sound
                audioPlayer = try preparedPlayer(for: AlarmSoundFiles.silence, loops: true)
                let waitingID = playbackID
                cancelDelayedStart = scheduleStart(startDelay) { [weak self] in self?.startDelayedSound(waitingID) }
            } else {
                audioPlayer = sound
            }
            activateAndPlay()
        } catch {
            playbackFailed(error)
        }
    }

    private func preparedPlayer(for soundFileName: String, loops: Bool) throws -> AlarmAudioPlaying {
        guard let url = AlarmSoundFiles.url(for: soundFileName) else { throw CocoaError(.fileNoSuchFile) }
        let player = try makePlayer(url)
        player.delegate = self
        player.numberOfLoops = loops ? -1 : 0
        return player
    }

    /// The vibration-only part is over: the alarm sound takes the place of the silence.
    private func startDelayedSound(_ waitingID: UUID?) {
        guard let waitingID, playbackID == waitingID, let sound = delayedPlayer else { return }
        delayedPlayer = nil
        cancelDelayedStart?()
        cancelDelayedStart = nil
        stopRepeatedVibration()
        audioPlayer?.stop()
        audioPlayer?.delegate = nil
        audioPlayer = sound
        activationID = nil
        repeatVibration?()
        activateAndPlay()
    }

    /// Lets a spoken announcement be heard over the sound.
    func setDucked(_ ducked: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setDucked(ducked) }
            return
        }
        audioPlayer?.volume = ducked ? 0.2 : 1
    }

    private func activateAndPlay() {
        guard let playbackID, !paused, activationID == nil else { return }
        // iOS does not always send an interruption end. Let a new attempt activate the session.
        interrupted = false
        let activationID = UUID()
        self.activationID = activationID
        activateSession { [weak self] error in
            let finish = {
                guard let self, self.playbackID == playbackID,
                      self.activationID == activationID, !self.interrupted, !self.paused else { return }
                self.activationID = nil
                if let error {
                    self.playbackFailed(error)
                } else if self.audioPlayer?.play() != true {
                    self.playbackFailed(CocoaError(.fileReadUnknown))
                } else {
                    self.startRepeatedVibration()
                }
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
    }

    private func startRepeatedVibration() {
        stopRepeatedVibration()
        // While a delayed sound waits, the phone vibrates even for an alarm that does not repeat.
        guard repeats || delayedPlayer != nil, repeatVibration != nil, let playbackID, !paused, !interrupted else { return }
        // Ignore callbacks queued before a pause or a replacement alarm.
        let vibrationID = UUID()
        self.vibrationID = vibrationID
        cancelVibration = scheduleVibration { [weak self] in
            guard let self, self.playbackID == playbackID, self.vibrationID == vibrationID,
                  !self.paused, !self.interrupted else { return }
            self.repeatVibration?()
        }
    }

    private func stopRepeatedVibration() {
        vibrationID = nil
        cancelVibration?()
        cancelVibration = nil
    }

    /// Keep Speak Glucose suppressed while playback is pending or interrupted.
    func isPlaying() -> Bool {
        return playbackID != nil
    }

    /// Pause previews without losing the current position.
    func pausePlaying() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.pausePlaying() }
            return
        }
        guard playbackID != nil else { return }
        paused = true
        stopRepeatedVibration()
        activationID = nil
        audioPlayer?.pause()
    }

    func resumePlaying() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.resumePlaying() }
            return
        }
        guard playbackID != nil, paused else { return }
        paused = false
        activateAndPlay()
    }

    /// Retry an interrupted repeating alarm during the next alert check.
    func retryInterruptedPlayback() {
        guard repeats, interrupted else { return }
        activateAndPlay()
    }

    func stopPlaying() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.stopPlaying() }
            return
        }
        stopRepeatedVibration()
        cancelDelayedStart?()
        cancelDelayedStart = nil
        delayedPlayer?.delegate = nil
        delayedPlayer = nil
        repeatVibration = nil
        playbackID = nil
        activationID = nil
        audioPlayer?.stop()
        audioPlayer?.delegate = nil
        audioPlayer = nil
        let onFinished = completion
        completion = nil
        repeats = false
        paused = false
        onFinished?()
    }

    /// Resume only the current alarm after an audio interruption.
    func handleInterruption(type: AVAudioSession.InterruptionType, shouldResume: Bool) {
        switch type {
        case .began:
            interrupted = true
            stopRepeatedVibration()
            activationID = nil
            audioPlayer?.pause()
            if !repeats && delayedPlayer == nil { stopPlaying() }
        case .ended:
            let wasInterrupted = interrupted
            interrupted = false
            // A new alarm or preview may have already recovered the audio session.
            guard wasInterrupted else { return }
            if shouldResume && playbackID != nil {
                activateAndPlay()
            } else {
                stopPlaying()
            }
        @unknown default:
            break
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard let current = audioPlayer, current === player else { return }
        if !flag { trace("alarm sound did not finish successfully", log: log, category: ConstantsLog.categoryPlaySound, type: .error) }
        stopPlaying()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard let current = audioPlayer, current === player else { return }
        playbackFailed(error ?? CocoaError(.fileReadCorruptFile))
    }

    private func playbackFailed(_ error: Error) {
        trace("could not play alarm sound: %{public}@", log: log, category: ConstantsLog.categoryPlaySound, type: .error, error.localizedDescription)
        stopPlaying()
    }

    deinit {
        cancelDelayedStart?()
        cancelVibration?()
        observers.forEach(NotificationCenter.default.removeObserver)
        audioPlayer?.stop()
    }
}
