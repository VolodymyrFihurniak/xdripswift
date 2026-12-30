//
//  TreatmentDictation.swift
//  xdrip
//
//  Treatments typed or dictated as one sentence: "30 grams carbs and 4 units insulin at 14:30".
//  Port of the idea behind xDrip+ voice input (`Home.java` speech recognition + `initiallexicon.json`), see
//  docs/treatment-dictation.md. xDrip+ asks Android's speech recogniser for the text; on iOS the keyboard's
//  microphone (system dictation) fills a text field, so the app needs no speech permission, and the same
//  sentence can arrive from Siri or Shortcuts (`LogTreatmentFromTextIntent` in AppShortcuts.swift).
//
//  The parser is pure and never guesses: a number it cannot tie to a unit or a keyword is reported as not
//  understood, and the sheet (and the intent) then refuse to save. Every entry is checked against the same
//  limits as the treatment editor and shown in plain words before it is saved.
//

import Foundation
import SwiftUI

// MARK: - Texts

enum TreatmentDictationTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("dictation." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Model

enum DictatedGlucoseUnit: Equatable {
    case mgDl
    case mmol
}

struct DictatedTreatment: Equatable {
    enum Kind: Equatable {
        case carbs
        case insulin
        case exercise
        case glucose
        case note
    }

    let kind: Kind
    /// Grams, units, minutes, or a glucose value in `glucoseUnit` (the display unit when that is nil). 0 for a note.
    let value: Double
    let date: Date
    let glucoseUnit: DictatedGlucoseUnit?
    let note: String?
}

struct TreatmentDictationResult: Equatable {
    var treatments: [DictatedTreatment]
    /// Numbers the parser could not tie to a unit or a keyword. Anything here blocks saving.
    var unrecognised: [String]
}

// MARK: - Parser

enum TreatmentDictationParser {
    // MARK: tokens

    private enum Token: Equatable {
        case number(Double, String)
        case clock(Int, Int)
        case word(String)
    }

    // MARK: vocabulary (English and Ukrainian)

    private static let carbUnits: Set<String> = [
        "g", "gr", "gram", "grams", "gramme", "grammes", "г", "гр", "грам", "грама", "грами", "грамів"
    ]
    private static let carbKeywords: Set<String> = [
        "carbs", "carb", "carbohydrate", "carbohydrates", "ate", "eat", "eaten", "meal", "snack",
        "вуглеводи", "вуглевод", "вуглеводів", "вуглеводу", "їв", "їла", "з'їв", "з’їв", "з'їла", "з’їла",
        "обід", "сніданок", "вечеря", "перекус"
    ]
    private static let insulinUnits: Set<String> = [
        "u", "iu", "unit", "units", "од", "одиниця", "одиниці", "одиниць", "одиницю"
    ]
    private static let insulinKeywords: Set<String> = [
        "insulin", "bolus", "dose", "injected", "injection",
        "інсулін", "інсуліну", "болюс", "доза", "дози", "дозу", "вколов", "вколола", "уколов", "уколола"
    ]
    private static let minuteUnits: Set<String> = [
        "min", "mins", "minute", "minutes", "хв", "хвилина", "хвилини", "хвилин", "хвилину"
    ]
    private static let hourUnits: Set<String> = [
        "h", "hr", "hrs", "hour", "hours", "год", "година", "години", "годин", "годину"
    ]
    private static let exerciseKeywords: Set<String> = [
        "exercise", "workout", "walk", "walked", "run", "ran", "running", "jog", "jogged", "gym", "training",
        "trained", "swim", "swam", "bike", "cycling",
        "тренування", "тренувався", "тренувалась", "ходьба", "ходив", "ходила", "біг", "бігав", "бігала",
        "пробіжка", "прогулянка", "прогулянку", "зарядка", "спорт"
    ]
    private static let glucoseKeywords: Set<String> = [
        "glucose", "sugar", "bg", "fingerstick", "finger", "meter",
        "цукор", "цукру", "глюкоза", "глюкози", "глюкозу", "глюкометр", "глюкометра"
    ]
    private static let mmolUnits: Set<String> = ["mmol", "ммоль"]
    private static let mgUnits: Set<String> = ["mg", "mgdl", "мг", "мгдл"]
    private static let fillers: Set<String> = [
        "of", "is", "was", "at", "about", "around", "a", "an", "the", "and", "my", "for", "with", "to", "on",
        "на", "у", "в", "о", "об", "це", "був", "була", "близько", "приблизно", "і", "та", "з"
    ]
    private static let timePrefixes: Set<String> = ["at", "о", "в", "об"]
    private static let agoMarkers: Set<String> = ["ago", "тому"]
    private static let singularUnits: Set<String> = ["hour", "minute", "годину", "хвилину"]
    private static let noteKeywords: Set<String> = [
        "note", "notes", "нотатка", "нотатку", "нотатки", "запис", "коментар"
    ]

    // MARK: entry points

    /// Reads one sentence. `now` and `calendar` are parameters so that tests are exact.
    static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> TreatmentDictationResult {
        if let text = noteText(in: input) {
            return TreatmentDictationResult(treatments: [note(text, now: now)], unrecognised: [])
        }

        let tokens = tokenize(input)
        var consumed = [Bool](repeating: false, count: tokens.count)
        let date = time(in: tokens, consumed: &consumed, now: now, calendar: calendar)

        var treatments: [DictatedTreatment] = []
        var unrecognised: [String] = []
        for index in 0 ..< tokens.count {
            guard !consumed[index], case .number(let value, let text) = tokens[index] else { continue }
            consumed[index] = true
            if let treatment = classify(index: index, value: value, tokens: tokens, consumed: &consumed, date: date) {
                treatments.append(treatment)
            } else {
                unrecognised.append(text)
            }
        }
        return TreatmentDictationResult(treatments: treatments, unrecognised: unrecognised)
    }

    /// The whole text as a note, for when nothing in it was understood and the person chooses to keep it anyway.
    static func noteOnly(_ input: String, now: Date = Date()) -> DictatedTreatment? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : note(trimmed, now: now)
    }

    // MARK: note

    private static func note(_ text: String, now: Date) -> DictatedTreatment {
        DictatedTreatment(kind: .note, value: 0, date: now, glucoseUnit: nil, note: text)
    }

    /// "note: felt dizzy after the walk" -> "felt dizzy after the walk". Nil when the text does not start with a
    /// note keyword or nothing follows it.
    private static func noteText(in input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = trimmed.firstIndex(where: { $0.isWhitespace || $0 == ":" }) else { return nil }
        let first = String(trimmed[trimmed.startIndex ..< end]).lowercased()
        guard noteKeywords.contains(first) else { return nil }
        var separators = CharacterSet.whitespacesAndNewlines
        separators.insert(charactersIn: ":,-")
        let rest = String(trimmed[end...]).trimmingCharacters(in: separators)
        return rest.isEmpty ? nil : rest
    }

    // MARK: tokens

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    private static func tokenize(_ input: String) -> [Token] {
        let lowered = input.lowercased()
            .replacingOccurrences(of: "p.m.", with: "pm")
            .replacingOccurrences(of: "a.m.", with: "am")
        let chars = Array(lowered)
        var tokens: [Token] = []
        var index = 0
        while index < chars.count {
            let character = chars[index]
            if isDigit(character) {
                var end = index
                while end < chars.count, isDigit(chars[end]) { end += 1 }
                let whole = String(chars[index ..< end])
                // 14:30
                if end + 2 < chars.count, chars[end] == ":", isDigit(chars[end + 1]), isDigit(chars[end + 2]),
                   let hour = Int(whole), hour <= 23,
                   let minute = Int(String(chars[(end + 1) ... (end + 2)])), minute <= 59 {
                    tokens.append(.clock(hour, minute))
                    index = end + 3
                    continue
                }
                // 6.5 or 6,5
                if end + 1 < chars.count, chars[end] == "." || chars[end] == ",", isDigit(chars[end + 1]) {
                    var fractionEnd = end + 1
                    while fractionEnd < chars.count, isDigit(chars[fractionEnd]) { fractionEnd += 1 }
                    let text = whole + "." + String(chars[(end + 1) ..< fractionEnd])
                    if let value = Double(text) { tokens.append(.number(value, text)) }
                    index = fractionEnd
                    continue
                }
                if let value = Double(whole) { tokens.append(.number(value, whole)) }
                index = end
                continue
            }
            if character.isLetter {
                var end = index
                while end < chars.count, chars[end].isLetter || chars[end] == "'" || chars[end] == "’" { end += 1 }
                tokens.append(.word(String(chars[index ..< end])))
                index = end
                continue
            }
            index += 1
        }
        return tokens
    }

    // MARK: time

    /// "at 14:30", "2:30 pm", "20 minutes ago", "an hour ago". The first time found applies to the whole sentence;
    /// no time means now.
    private static func time(in tokens: [Token], consumed: inout [Bool], now: Date, calendar: Calendar) -> Date {
        for index in 0 ..< tokens.count {
            switch tokens[index] {
            case .clock(let hour, let minute):
                var hour24 = hour
                consumed[index] = true
                if index + 1 < tokens.count, case .word(let suffix) = tokens[index + 1], suffix == "am" || suffix == "pm" {
                    consumed[index + 1] = true
                    if (1 ... 12).contains(hour) {
                        if suffix == "pm", hour < 12 { hour24 = hour + 12 }
                        if suffix == "am", hour == 12 { hour24 = 0 }
                    }
                }
                if index > 0, case .word(let prefix) = tokens[index - 1], timePrefixes.contains(prefix) {
                    consumed[index - 1] = true
                }
                return clockDate(hour: hour24, minute: minute, now: now, calendar: calendar)
            case .word(let marker):
                guard agoMarkers.contains(marker), index >= 1, !consumed[index - 1],
                      case .word(let unit) = tokens[index - 1] else { continue }
                let unitSeconds: TimeInterval
                if minuteUnits.contains(unit) {
                    unitSeconds = 60
                } else if hourUnits.contains(unit) {
                    unitSeconds = 3600
                } else {
                    continue
                }
                if index >= 2, !consumed[index - 2], case .number(let count, _) = tokens[index - 2] {
                    consumed[index - 2] = true
                    consumed[index - 1] = true
                    consumed[index] = true
                    return now.addingTimeInterval(-count * unitSeconds)
                }
                if singularUnits.contains(unit) {
                    consumed[index - 1] = true
                    consumed[index] = true
                    return now.addingTimeInterval(-unitSeconds)
                }
            case .number(let hour, _):
                // "at 2 pm": a whole hour followed by am / pm.
                guard index + 1 < tokens.count, case .word(let suffix) = tokens[index + 1], suffix == "am" || suffix == "pm",
                      hour == hour.rounded(), (1.0 ... 12.0).contains(hour) else { continue }
                var hour24 = Int(hour)
                if suffix == "pm", hour24 < 12 { hour24 += 12 }
                if suffix == "am", hour24 == 12 { hour24 = 0 }
                consumed[index] = true
                consumed[index + 1] = true
                if index > 0, case .word(let prefix) = tokens[index - 1], timePrefixes.contains(prefix) {
                    consumed[index - 1] = true
                }
                return clockDate(hour: hour24, minute: 0, now: now, calendar: calendar)
            }
        }
        return now
    }

    /// Today at that time; a time more than an hour ahead is taken as yesterday's (said just after midnight).
    private static func clockDate(hour: Int, minute: Int, now: Date, calendar: Calendar) -> Date {
        guard let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) else { return now }
        if today.timeIntervalSince(now) > 3600, let earlier = calendar.date(byAdding: .day, value: -1, to: today) {
            return earlier
        }
        return today
    }

    // MARK: classification

    private static func keywordKind(_ word: String) -> DictatedTreatment.Kind? {
        if carbKeywords.contains(word) { return .carbs }
        if insulinKeywords.contains(word) { return .insulin }
        if exerciseKeywords.contains(word) { return .exercise }
        if glucoseKeywords.contains(word) { return .glucose }
        return nil
    }

    /// A unit word right after the number decides; else the nearest keyword before it (up to three plain words
    /// back, never across another number); else a keyword right after it.
    private static func classify(index: Int, value: Double, tokens: [Token], consumed: inout [Bool], date: Date) -> DictatedTreatment? {
        var kind: DictatedTreatment.Kind?
        var factor = 1.0
        var glucoseUnit: DictatedGlucoseUnit?

        let next = index + 1
        if next < tokens.count, !consumed[next], case .word(let word) = tokens[next] {
            if carbUnits.contains(word) {
                kind = .carbs
            } else if insulinUnits.contains(word) {
                kind = .insulin
            } else if minuteUnits.contains(word) {
                kind = .exercise
            } else if hourUnits.contains(word) {
                kind = .exercise
                factor = 60
            } else if mmolUnits.contains(word) {
                kind = .glucose
                glucoseUnit = .mmol
            } else if mgUnits.contains(word) {
                kind = .glucose
                glucoseUnit = .mgDl
            }
            if kind != nil {
                consumed[next] = true
                // "30 g of carbs", "4 units insulin": the keyword that repeats the unit belongs to this number.
                var after = next + 1
                while after < tokens.count, case .word(let repeated) = tokens[after], !consumed[after] {
                    if fillers.contains(repeated) {
                        after += 1
                        continue
                    }
                    if keywordKind(repeated) == kind { consumed[after] = true }
                    break
                }
            }
        }

        if kind == nil {
            var back = index - 1
            var plainWords = 0
            while back >= 0, plainWords < 3, case .word(let word) = tokens[back] {
                if consumed[back] || fillers.contains(word) {
                    back -= 1
                    continue
                }
                if let found = keywordKind(word) {
                    kind = found
                    consumed[back] = true
                    break
                }
                plainWords += 1
                back -= 1
            }
        }

        if kind == nil {
            var after = index + 1
            while after < tokens.count, case .word(let word) = tokens[after], !consumed[after] {
                if fillers.contains(word) {
                    after += 1
                    continue
                }
                if let found = keywordKind(word) {
                    kind = found
                    consumed[after] = true
                }
                break
            }
        }

        guard let resolved = kind else { return nil }
        return DictatedTreatment(kind: resolved, value: value * factor, date: date,
                                 glucoseUnit: resolved == .glucose ? glucoseUnit : nil, note: nil)
    }
}

// MARK: - Limits

enum TreatmentDictationProblem: Equatable {
    case carbs
    case insulin
    case exercise
    case glucose
    case future
    case tooOld

    var message: String {
        switch self {
        case .carbs: return TreatmentDictationTexts.text("problem.carbs", "Carbs must be between 1 and 300 g.")
        case .insulin: return TreatmentDictationTexts.text("problem.insulin", "Insulin must be between 0.1 and 50 U.")
        case .exercise: return TreatmentDictationTexts.text("problem.exercise", "Exercise must last between 1 and 600 minutes.")
        case .glucose: return TreatmentDictationTexts.text("problem.glucose", "The glucose value is outside the range the app accepts.")
        case .future: return TreatmentDictationTexts.text("problem.future", "The time is in the future.")
        case .tooOld: return TreatmentDictationTexts.text("problem.old", "The time is more than 7 days ago.")
        }
    }
}

/// The same limits as the treatment editor and the carbs / insulin shortcuts (`QuickTreatmentLog`).
enum TreatmentDictationValidator {
    static let exerciseRange = 1.0 ... 600.0
    static let maximumAge: TimeInterval = 7 * 24 * 3600
    static let maximumFutureInterval: TimeInterval = 3600

    /// The glucose value in mg/dL: as said when a unit was said, else in the display unit.
    static func glucoseInMgDl(_ treatment: DictatedTreatment, isMgDl: Bool) -> Double {
        switch treatment.glucoseUnit {
        case .some(.mgDl): return treatment.value
        case .some(.mmol): return treatment.value.mmolToMgdl()
        case .none: return treatment.value.mmolToMgdl(mgDl: isMgDl)
        }
    }

    static func problem(for treatment: DictatedTreatment, isMgDl: Bool, now: Date) -> TreatmentDictationProblem? {
        switch treatment.kind {
        case .carbs:
            if !QuickTreatmentLog.carbRange.contains(treatment.value) { return .carbs }
        case .insulin:
            if !QuickTreatmentLog.insulinRange.contains(treatment.value) { return .insulin }
        case .exercise:
            if !exerciseRange.contains(treatment.value) { return .exercise }
        case .glucose:
            let mgDl = glucoseInMgDl(treatment, isMgDl: isMgDl)
            if mgDl < ConstantsGlucoseChart.absoluteMinimumChartValueInMgdl
                || mgDl > ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue { return .glucose }
        case .note:
            break
        }
        // A glucose check is a measurement that already happened; the editor allows no future time for it either.
        let allowedFuture = treatment.kind == .glucose ? 60 : maximumFutureInterval
        if treatment.date.timeIntervalSince(now) > allowedFuture { return .future }
        if now.timeIntervalSince(treatment.date) > maximumAge { return .tooOld }
        return nil
    }

    /// The value written to the entry: a glucose check in mg/dL rounded as the editor rounds it.
    static func storedValue(_ treatment: DictatedTreatment, isMgDl: Bool) -> Double {
        switch treatment.kind {
        case .glucose: return glucoseInMgDl(treatment, isMgDl: isMgDl).bgValueRounded(mgDl: isMgDl)
        case .note: return 0
        case .carbs, .insulin, .exercise: return treatment.value
        }
    }

    static func treatmentType(for kind: DictatedTreatment.Kind) -> TreatmentType {
        switch kind {
        case .carbs: return .Carbs
        case .insulin: return .Insulin
        case .exercise: return .Exercise
        case .glucose: return .BgCheck
        case .note: return .Note
        }
    }
}

// MARK: - Plain words

enum TreatmentDictationFormat {
    private static func compact(_ value: Double) -> String {
        ExperimentalPredictionModel.compact(value)
    }

    static func summary(_ treatment: DictatedTreatment, isMgDl: Bool) -> String {
        switch treatment.kind {
        case .carbs:
            return String(format: TreatmentDictationTexts.text("summary.carbs", "%@ g carbs"), compact(treatment.value))
        case .insulin:
            return String(format: TreatmentDictationTexts.text("summary.insulin", "%@ U insulin"), compact(treatment.value))
        case .exercise:
            return String(format: TreatmentDictationTexts.text("summary.exercise", "%@ min exercise"), compact(treatment.value))
        case .glucose:
            let mgDl = TreatmentDictationValidator.glucoseInMgDl(treatment, isMgDl: isMgDl)
            let shown = mgDl.mgDlToMmol(mgDl: isMgDl).bgValueToString(mgDl: isMgDl)
            let unit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
            return String(format: TreatmentDictationTexts.text("summary.glucose", "Glucose %@ %@"), shown, unit)
        case .note:
            return String(format: TreatmentDictationTexts.text("summary.note", "Note: %@"), treatment.note ?? "")
        }
    }

    /// "now" when the time is within a minute of `now`, else the time (with the day when it is not today).
    static func timeText(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if abs(date.timeIntervalSince(now)) < 60 { return TreatmentDictationTexts.text("now", "now") }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = calendar.isDate(date, inSameDayAs: now) ? .none : .short
        return formatter.string(from: date)
    }
}

// MARK: - Saving

enum TreatmentDictationSaver {
    /// Adds every treatment as the treatment editor does: a new entry, marked for the next Nightscout sync.
    /// Nothing is written unless every treatment passes the limits. Call it on the main thread (the main context).
    static func save(_ treatments: [DictatedTreatment], isMgDl: Bool, now: Date = Date(), enteredBy: String?,
                     coreDataManager: CoreDataManager, synchronously: Bool) -> Bool {
        guard !treatments.isEmpty else { return false }
        for treatment in treatments where TreatmentDictationValidator.problem(for: treatment, isMgDl: isMgDl, now: now) != nil {
            return false
        }

        for treatment in treatments {
            let isNote = treatment.kind == .note
            _ = TreatmentEntry(date: treatment.date,
                               value: TreatmentDictationValidator.storedValue(treatment, isMgDl: isMgDl),
                               treatmentType: TreatmentDictationValidator.treatmentType(for: treatment.kind),
                               nightscoutEventType: isNote ? ConstantsNightscout.noteEventType : nil,
                               enteredBy: enteredBy,
                               notes: isNote ? treatment.note : nil,
                               nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        }
        // An intent's process can end right after its dialog, so its entries must be on disk before success is reported.
        let saved = synchronously ? coreDataManager.saveChangesSynchronously() : coreDataManager.saveChanges()
        guard saved else { return false }
        UserDefaults.standard.timeStampLatestNightscoutSyncRequest = .now
        UserDefaults.standard.nightscoutSyncRequired = true
        for treatment in treatments where treatment.kind == .glucose {
            JournalCalibration.record(date: treatment.date,
                                      mgDl: TreatmentDictationValidator.storedValue(treatment, isMgDl: isMgDl))
        }
        return true
    }
}

// MARK: - Sheet

/// Opened from the Treatments screen: a text field (use the keyboard's microphone to dictate), what was
/// understood, and Save. Nothing is saved until the person presses Save.
struct TreatmentDictationView: View {
    let coreDataManager: CoreDataManager
    let onSave: () -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @State private var saveFailed = false
    @FocusState private var fieldIsFocused: Bool

    private var isMgDl: Bool { UserDefaults.standard.bloodGlucoseUnitIsMgDl }

    var body: some View {
        let now = Date()
        let result = TreatmentDictationParser.parse(text, now: now)
        let problems = result.treatments.map { TreatmentDictationValidator.problem(for: $0, isMgDl: isMgDl, now: now) }
        let canSave = !result.treatments.isEmpty && result.unrecognised.isEmpty && problems.allSatisfy { $0 == nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        return NavigationStack {
            Form {
                Section {
                    TextField(TreatmentDictationTexts.text("placeholder", "30 g carbs and 4 units insulin"),
                              text: $text, axis: .vertical)
                        .lineLimit(2 ... 6)
                        .focused($fieldIsFocused)
                } footer: {
                    Text(TreatmentDictationTexts.text("hint", "Tap the microphone on the keyboard and speak, or type. Say what and how much: carbs in grams, insulin in units, exercise in minutes, glucose with its value. Add a time such as \"at 14:30\" or \"20 minutes ago\"; no time means now. Start with \"note\" to save a text note."))
                }

                if !result.treatments.isEmpty {
                    Section(header: Text(TreatmentDictationTexts.text("understood", "Understood"))) {
                        ForEach(0 ..< result.treatments.count, id: \.self) { position in
                            let treatment = result.treatments[position]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(TreatmentDictationFormat.summary(treatment, isMgDl: isMgDl))
                                Text(TreatmentDictationFormat.timeText(treatment.date, now: now))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                if let problem = problems[position] {
                                    Text(problem.message)
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                }

                if !result.unrecognised.isEmpty {
                    Section {
                        Text(String(format: TreatmentDictationTexts.text("unrecognised", "Not understood: %@. Say what each number is, for example \"30 g carbs\"."),
                                    result.unrecognised.joined(separator: ", ")))
                            .foregroundStyle(.red)
                    }
                }

                if result.treatments.isEmpty && result.unrecognised.isEmpty && !trimmed.isEmpty {
                    Section {
                        Button(TreatmentDictationTexts.text("saveAsNote", "Save as a note")) {
                            if let note = TreatmentDictationParser.noteOnly(text, now: Date()) {
                                persist([note])
                            }
                        }
                    } footer: {
                        Text(TreatmentDictationTexts.text("nothingUnderstood", "No amount was found in the text."))
                    }
                }

                if saveFailed {
                    Section {
                        Text(TreatmentDictationTexts.text("saveFailed", "The entries could not be saved."))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(TreatmentDictationTexts.text("title", "Dictate treatment"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Texts_Common.Cancel, action: onCancel)
                        .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.save) { persist(result.treatments) }
                        .disabled(!canSave)
                }
            }
            .onAppear { fieldIsFocused = true }
        }
        .colorScheme(.dark)
    }

    private func persist(_ treatments: [DictatedTreatment]) {
        let saved = TreatmentDictationSaver.save(treatments, isMgDl: isMgDl, enteredBy: ConstantsHomeView.applicationName,
                                                 coreDataManager: coreDataManager, synchronously: false)
        if saved {
            onSave()
        } else {
            saveFailed = true
        }
    }
}
