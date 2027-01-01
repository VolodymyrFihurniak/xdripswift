import Foundation
import AVFoundation
import AudioToolbox
import os
import Speech
import UIKit

class BGReadingSpeaker:NSObject {
    
    // MARK: - public properties
    
    // MARK: - private properties
    
    /// reference to coreDataManager
    private var coreDataManager:CoreDataManager
    
    /// a BgReadingsAccessor
    private var bgReadingsAccessor:BgReadingsAccessor
    
    /// audioplayer used by app
    ///
    /// is used to verify if app happens to be playing a sound, in which case new readings shouldn't be spoken
    private var sharedSoundPlayer:SoundPlayer
    
    /// timestamp of last spoken reading, initially set to 1 jan 1970
    private var timeStampLastSpokenReading:Date
    
    /// when something was last said, so that two announcements of the same reading do not follow each other
    private var lastSpeechAt:Date?
    
    /// keeps the app running while the car announcement waits and speaks
    private var carSpeechTask:UIBackgroundTaskIdentifier = .invalid
    
    /// to solve problem that sometemes UserDefaults key value changes is triggered twice for just one change
    private let keyValueObserverTimeKeeper:KeyValueObserverTimeKeeper = KeyValueObserverTimeKeeper()
    
    /// speech synthesizer object
    /// this must be created here instead of locally in the say() function for it to work correctly in iOS16
    /// https://developer.apple.com/forums/thread/714984
    private let syn = AVSpeechSynthesizer.init()
    
    // MARK: - initializer
    
    /// init is private, to avoid creation
    init(sharedSoundPlayer:SoundPlayer, coreDataManager:CoreDataManager) {
        
        // initialize non optional private properties
        self.sharedSoundPlayer = sharedSoundPlayer
        self.coreDataManager = coreDataManager
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        
        // initialize timeStampLastSpokenReading
        timeStampLastSpokenReading = Date(timeIntervalSince1970: 0)
        
        // call super.init
        super.init()
        
        // set languageCode in Texts_SpeakReading to value stored in defaults
        Texts_SpeakReading.setLanguageCode(code: UserDefaults.standard.speakReadingLanguageCode)
        
        // changing speakerLanguage code requires action
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.speakReadingLanguageCode.rawValue, options: .new, context: nil)

    }
    
    // MARK: - public functions
    
    /// will speak the latest reading in the iPhone's language
    ///
    /// conditions:
    ///     - speakReadings is on
    ///     - the current local time is within the daily schedule, if scheduling is enabled
    ///     - no other sound is playing (via sharedAudioPlayer)
    ///     - there' s a recent reading less than 4.5 minutes old
    ///     - time since last spoken reading > interval defined by user (UserDefaults.standard.speakInterval)
    ///     - lastConnectionStatusChangeTimeStamp : when was the last transmitter dis/reconnect
    public func speakNewReading(lastConnectionStatusChangeTimeStamp: Date) {
        
        // Shortcuts control only the master switch. The optional schedule is a separate gate
        // for new announcements and does not interrupt speech already in progress.
        // Vehicle mode (after xDrip+) speaks while driving even when Speak readings is off or outside its schedule.
        if !UserDefaults.standard.shouldSpeakReadings() && !VehicleMode.speaksReadings {
            return
        }
        
        // if app shared soundPlayer is playing, then don't say the text
        if sharedSoundPlayer.isPlaying() {
            return
        }

        // a fired alarm is being read aloud, it names the value itself
        if AlarmSpeaker.shared.isAnnouncing {
            return
        }
        
        // get latest reading, ignore sensor, rawdata, timestamp - only 1
        let lastReadings = bgReadingsAccessor.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4.0)

        // if there's no readings, then no further processing
        if lastReadings.count == 0 {
            return
        }
        
        // if an interval is defined, and if time since last spoken reading is less than interval, then don't speak
        // substract 10 seconds, because user will probably select a multiple of 5, and also readings usually arrive every 5 minutes
        // example user selects 10 minutes interval, next reading will arrive in exactly 10 minutes, time interval to be checked will be 590 seconds
        if Int(Date().timeIntervalSince(timeStampLastSpokenReading)) < (UserDefaults.standard.speakInterval * 60 - 10) {
            return
        }
        
        // check if timeStampLastSpokenReading is at least minimiumTimeBetweenTwoReadingsInMinutes earlier than now (or it's at least minimiumTimeBetweenTwoReadingsInMinutes minutes ago that reading was spoken) - otherwise don't speak the reading
        // exception : there's been a disconnect/reconnect after the last spoken reading
        if (abs(timeStampLastSpokenReading.timeIntervalSince(Date())) < ConstantsSpeakReading.minimiumTimeBetweenTwoReadingsInMinutes * 60.0 && lastConnectionStatusChangeTimeStamp.timeIntervalSince(timeStampLastSpokenReading) < 0) {
            
            return
            
        }
        
        // assign bgReadingToSpeak
        let bgReadingToSpeak = lastReadings[0]
        
        // if reading older dan 4.5 minutes, then no further processing
        if Date().timeIntervalSince(bgReadingToSpeak.timeStamp) > 4.5 * 60 {
            return
        }
        
        say(text: Self.readingText(lastReadings), language: Texts_SpeakReading.languageCode)
        timeStampLastSpokenReading = bgReadingToSpeak.timeStamp
    }

    /// Reads the newest value once when the phone connects to the car (vehicle mode), whatever the
    /// schedule and interval say.
    func speakOnCarConnection() {
        endCarSpeechTask()
        carSpeechTask = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endCarSpeechTask() }
        // the car needs a moment to switch to the phone's audio, or it cuts the first words
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.sayLatestReadingForCar()
            // long enough for the sentence
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.endCarSpeechTask() }
        }
    }

    private func sayLatestReadingForCar() {
        if sharedSoundPlayer.isPlaying() || AlarmSpeaker.shared.isAnnouncing { return }
        // the automatic announcement of a new reading may have come first
        if let lastSpeechAt, Date().timeIntervalSince(lastSpeechAt) < 30 { return }
        let readings = bgReadingsAccessor.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4.0)
        guard let reading = readings.first, Date().timeIntervalSince(reading.timeStamp) <= 11 * 60 else { return }
        say(text: Self.readingText(readings), language: Texts_SpeakReading.languageCode)
        timeStampLastSpokenReading = reading.timeStamp
    }

    private func endCarSpeechTask() {
        guard carSpeechTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(carSpeechTask)
        carSpeechTask = .invalid
    }

    /// Use the same wording for automatic readings and the settings preview.
    private static func readingText(_ readings: [BgReading]) -> String {
        let reading = readings[0]
        return speechText(
            glucose: reading.unitizedString(unitIsMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl),
            trend: reading.slopeName,
            delta: reading.unitizedDeltaString(previousBgReading: readings.count > 1 ? readings[1] : nil, showUnit: false, highGranularity: true, mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        )
    }

    /// A manual preview uses readings up to 11 minutes old and does not change the automatic schedule or interval.
    static func previewText(coreDataManager: CoreDataManager?) -> String {
        if let coreDataManager {
            let readings = BgReadingsAccessor(coreDataManager: coreDataManager).get2LatestBgReadings(minimumTimeIntervalInMinutes: 4.0)
            if let reading = readings.first, Date().timeIntervalSince(reading.timeStamp) <= 11 * 60 {
                return readingText(readings)
            }
        }
        return speechText(glucose: UserDefaults.standard.bloodGlucoseUnitIsMgDl ? "100" : "5.6", trend: "Flat", delta: "0")
    }

    static func speechText(glucose: String, trend: String, delta: String) -> String {
        // start creating the text that needs to be spoken
        var currentBgReadingOutput = UserDefaults.standard.speakIntroduction ? Texts_SpeakReading.currentGlucose + " ,, " : ""
        
        //Glucose
        // create reading value
        let spoken = spokenGlucose(glucose)
        currentBgReadingOutput += (spoken.isWord ? ". " : "") + spoken.text + ". "
        
        // Trend
        // if trend needs to be spoken, then compose trend text
        if UserDefaults.standard.speakTrend {

            //add trend to text (slope)
            currentBgReadingOutput += Texts_SpeakReading.currentTrend + " " + searchTranslationForCurrentTrend(currentTrend: trend) + ". ";
            
        }
        
        // Delta
        // if delta needs to be spoken then compose delta
        if UserDefaults.standard.speakDelta {
            
            var currentDelta = delta

            //Format current delta in case of anomalies
            if currentDelta == "ERR" || currentDelta == "???"{
                currentDelta = Texts_SpeakReading.deltanoncomputable
            }
            
            if (currentDelta == "0.0" || currentDelta == "+0" || currentDelta == "-0") {
                currentDelta = "0"
            }
            
            currentDelta = formatLocaleSpecific(number: currentDelta, languageCode: Texts_SpeakReading.languageCode)
            
            currentBgReadingOutput += Texts_SpeakReading.currentDelta + " " + currentDelta + "."
            
        }
        
        return currentBgReadingOutput
    }

    /// The value as it is read aloud: mmol/L keeps one decimal, and the words HIGH and LOW
    /// (in the language of the phone) become words of the speech language.
    private static func spokenGlucose(_ glucose: String) -> (text: String, isWord: Bool) {
        if glucose == "HIGH" || glucose == Texts_Common.HIGH { return (Texts_SpeakReading.high, true) }
        if glucose == "LOW" || glucose == Texts_Common.LOW { return (Texts_SpeakReading.low, true) }
        var value = glucose
        // copied from Spike
        if !UserDefaults.standard.bloodGlucoseUnitIsMgDl {
            value = assertFractionalDigits(number: value)
        }
        return (formatLocaleSpecific(number: value, languageCode: Texts_SpeakReading.languageCode), false)
    }

    /// What a fired alarm says: its name and, for a glucose alarm, the value. Nil for alarms that are not spoken.
    static func alarmText(kind: AlertKind, glucose: String?) -> String? {
        guard let name = Texts_SpeakReading.alarmName(kind) else { return nil }
        guard let glucose, !glucose.isEmpty else { return name + "." }
        return name + ". " + spokenGlucose(glucose).text + "."
    }

    // MARK: - private functions

    /// will speak the text, using language code for pronunciation
    private func say(text:String, language:String?) {
        
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.51
        utterance.pitchMultiplier = 1
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        syn.speak(utterance)
        lastSpeechAt = Date()

    }

    /// copied from Spike -
    /// if number is a Double value, and if it has no "." then a "." is added - otherwise returns number
    private static func assertFractionalDigits(number:String) -> String {
        
        let newNumber = number.replacingOccurrences(of: " ", with: "")
        
        if Double(newNumber) != nil {
            if !number.contains(find: ".") {
               return number + ".0"
            }
        }
        
        return number
        
    }
    
    /// copied from Spike
    /// - parameters:
    ///     - languageCode : must be format like en-EN
    private static func formatLocaleSpecific(number:String, languageCode:String?) -> String {
        
        let newNumber = number.replacingOccurrences(of: " ", with: "")
        
        if Double(newNumber) != nil, let languageCode = languageCode {
            if languageCode.uppercased().startsWith("DE") {
                return number.replacingOccurrences(of: ".", with: ",")
            }
        }
        
        return number
    }
    
    /// translates currentTrend string to local string
    ///
    /// example if currentTrend = trenddoubledown, then for en-EN, return dramatically downward
    private static func searchTranslationForCurrentTrend(currentTrend:String) -> String {
        
        if (currentTrend == "NONE" || currentTrend == "NON COMPUTABLE") {
            return Texts_SpeakReading.trendnoncomputable
        }
        else if (currentTrend == "DoubleDown") {
            return Texts_SpeakReading.trenddoubledown
        }
        else if (currentTrend == "SingleDown") {
            return Texts_SpeakReading.trendsingledown
        }
        else if (currentTrend == "FortyFiveDown") {
            return Texts_SpeakReading.trendfortyfivedown
        }
        else if (currentTrend == "Flat") {
            return Texts_SpeakReading.trendflat
        }
        else if (currentTrend == "FortyFiveUp") {
            return Texts_SpeakReading.trendfortyfiveup
        }
        else if (currentTrend == "SingleUp") {
            return Texts_SpeakReading.trendsingleup
        }
        else if (currentTrend == "DoubleUp") {
            return Texts_SpeakReading.trenddoubleup
        }
        return currentTrend
    }
    
    // MARK:- observe function
    
    /// when user changes Speak Reading language code, action to do
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        
        if let keyPath = keyPath {
            
            if let keyPathEnum = UserDefaults.Key(rawValue: keyPath) {
                
                switch keyPathEnum {
                    
                case UserDefaults.Key.speakReadingLanguageCode :
                    
                    // change by user, should not be done within 200 ms
                    if (keyValueObserverTimeKeeper.verifyKey(forKey: keyPathEnum.rawValue, withMinimumDelayMilliSeconds: 200)) {
                        
                        // UserDefaults.standard.speakReadingLanguageCode shouldn't be nil normally, if it is would be a coding error, however need to check anyway so assign default if nil
                        Texts_SpeakReading.setLanguageCode(code: UserDefaults.standard.speakReadingLanguageCode)
                        
                    }
                    
                default:
                    break
                }
            }
        }
    }
    

}

// MARK: - Spoken alarms

/// Reads a fired alarm aloud (Settings > Alerts and notifications > Alerting > Speak alarms).
protocol AlarmSpeaking: AnyObject {
    /// True from the moment an announcement is planned until it has been spoken.
    var isAnnouncing: Bool { get }
    /// Says `text` after `delay` seconds, replacing a planned or running announcement. `duck` is called
    /// with true while the voice is heard, so that the alarm sound can step back.
    func announce(_ text: String, kind: AlertKind, after delay: TimeInterval, duck: @escaping (Bool) -> Void)
    /// Drops the announcement of `kind`, or any announcement when nil.
    func cancel(kind: AlertKind?)
}

final class AlarmSpeaker: NSObject, AlarmSpeaking, AVSpeechSynthesizerDelegate {
    static let shared = AlarmSpeaker()

    /// A voice that never reports back must not keep the readings silent.
    private static let longestAnnouncement: TimeInterval = 15

    /// Only used on the main thread (`announce` and `cancel` hop to it).
    private nonisolated(unsafe) let synthesizer = AVSpeechSynthesizer()
    private var kind: AlertKind?
    private var utterance: AVSpeechUtterance?
    private var planned: DispatchWorkItem?
    private var watchdog: DispatchWorkItem?
    private var duck: ((Bool) -> Void)?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isAnnouncing: Bool { kind != nil }

    func announce(_ text: String, kind: AlertKind, after delay: TimeInterval, duck: @escaping (Bool) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.announce(text, kind: kind, after: delay, duck: duck) }
            return
        }
        cancel(kind: nil)
        self.kind = kind
        self.duck = duck
        // A planned announcement must survive the end of a Bluetooth wake.
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AlarmSpeaker") { [weak self] in
            self?.cancel(kind: nil)
        }
        let item = DispatchWorkItem { [weak self] in self?.say(text) }
        planned = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func cancel(kind: AlertKind?) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.cancel(kind: kind) }
            return
        }
        guard let current = self.kind, kind == nil || kind == current else { return }
        if utterance != nil { synthesizer.stopSpeaking(at: .immediate) }
        finish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    private func say(_ text: String) {
        planned = nil
        Texts_SpeakReading.setLanguageCode(code: UserDefaults.standard.speakReadingLanguageCode)
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.51
        utterance.pitchMultiplier = 1
        utterance.voice = AVSpeechSynthesisVoice(language: Texts_SpeakReading.languageCode)
        self.utterance = utterance
        duck?(true)
        synthesizer.speak(utterance)
        let item = DispatchWorkItem { [weak self] in self?.finish() }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestAnnouncement, execute: item)
    }

    private func ended(_ finished: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            // A replaced announcement must not end the new one.
            guard let self, self.utterance === finished else { return }
            self.finish()
        }
    }

    private func finish() {
        planned?.cancel()
        planned = nil
        watchdog?.cancel()
        watchdog = nil
        utterance = nil
        kind = nil
        duck?(false)
        duck = nil
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
