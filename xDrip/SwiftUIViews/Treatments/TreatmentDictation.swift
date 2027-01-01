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
//  The parser is pure and never guesses: a number it cannot tie to a unit or a keyword, or that two words claim
//  ("bolus for 30 carbs"), is reported as not understood. The intent then refuses the sentence; the sheet asks what the number is and saves nothing until it
//  is answered (`TreatmentDictationDraft`). Every entry is checked against the same limits as the treatment editor
//  and shown before it is saved.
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

    func moved(to date: Date) -> DictatedTreatment {
        DictatedTreatment(kind: kind, value: value, date: date, glucoseUnit: glucoseUnit, note: note)
    }
}

struct TreatmentDictationResult: Equatable {
    var treatments: [DictatedTreatment]
    /// Numbers the parser could not tie to a unit or a keyword. Anything here blocks saving.
    var unrecognised: [String]
    /// What was named without an amount that could be read: "four units insulin". It is told, and blocks nothing.
    var withoutAmount: [String] = []
}

/// The sentence with the place of every amount in it, as character offsets, for the sheet.
struct TreatmentDictationReading: Equatable {
    struct Item: Equatable {
        /// The number itself, or the whole text of a note.
        let number: Range<Int>
        /// The number and the words that were read with it.
        let words: [Range<Int>]
        /// As it was said: "20", "4.5".
        let text: String
        let value: Double
        /// nil: nothing says what the number is.
        let treatment: DictatedTreatment?
    }

    /// An insulin word, a unit or a number said as a word that no number used.
    struct Mention: Equatable {
        let text: String
        let kind: DictatedTreatment.Kind?
        /// A number was said, as a word: "four units". Without one the word may be only a mention.
        let hasNumberWord: Bool
    }

    var items: [Item]
    /// The time of the sentence, now when it has none.
    var date: Date
    var mentions: [Mention] = []

    /// The mentions to tell the person about, when entries of these kinds are there: "insulin" says nothing new beside
    /// an insulin entry, "four units insulin" does.
    func withoutAmount(kinds: [DictatedTreatment.Kind]) -> [String] {
        var texts: [String] = []
        for mention in mentions where mention.hasNumberWord || !(mention.kind.map(kinds.contains) ?? false) {
            if !texts.contains(mention.text) { texts.append(mention.text) }
        }
        return texts
    }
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
    /// "for 30" after an insulin word names what the dose is for, not the dose.
    private static let purposeWords: Set<String> = ["for", "на", "під", "до"]
    /// These name an occasion as often as an amount: "insulin 4 for the meal".
    private static let mealWords: Set<String> = ["meal", "snack", "обід", "сніданок", "вечеря", "перекус"]
    /// Numbers said as words are not read. They are known only so that no other number takes their keyword, and so that
    /// the person is told.
    private static let numberWords: Set<String> = [
        "half", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty",
        "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred",
        "пів", "півтора", "півтори", "один", "одна", "одну", "одне", "два", "дві", "три", "чотири", "п'ять", "п’ять",
        "шість", "сім", "вісім", "дев'ять", "дев’ять", "десять", "одинадцять", "дванадцять", "тринадцять",
        "чотирнадцять", "п'ятнадцять", "п’ятнадцять", "шістнадцять", "сімнадцять", "вісімнадцять",
        "дев'ятнадцять", "дев’ятнадцять", "двадцять", "тридцять", "сорок", "п'ятдесят", "п’ятдесят", "шістдесят",
        "сімдесят", "вісімдесят", "дев'яносто", "дев’яносто", "сто"
    ]
    private static let noteKeywords: Set<String> = [
        "note", "notes", "нотатка", "нотатку", "нотатки", "запис", "коментар"
    ]

    // MARK: entry points

    /// Reads one sentence. `now` and `calendar` are parameters so that tests are exact.
    static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> TreatmentDictationResult {
        let reading = read(input, now: now, calendar: calendar)
        let treatments = reading.items.compactMap(\.treatment)
        return TreatmentDictationResult(treatments: treatments,
                                        unrecognised: reading.items.filter { $0.treatment == nil }.map(\.text),
                                        withoutAmount: reading.withoutAmount(kinds: treatments.map(\.kind)))
    }

    /// The same, with the place of every amount in the sentence.
    static func read(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> TreatmentDictationReading {
        if let text = noteText(in: input) {
            let whole = 0 ..< input.count
            let item = TreatmentDictationReading.Item(number: whole, words: [whole], text: text, value: 0, treatment: note(text, now: now))
            return TreatmentDictationReading(items: [item], date: now)
        }

        let (tokens, ranges) = tokenize(input)
        var consumed = [Bool](repeating: false, count: tokens.count)
        let date = time(in: tokens, consumed: &consumed, now: now, calendar: calendar)

        var items: [TreatmentDictationReading.Item] = []
        var unclear: Set<Int> = []
        for index in 0 ..< tokens.count {
            guard !consumed[index], case .number(let value, let text) = tokens[index] else { continue }
            consumed[index] = true
            let before = consumed
            let treatment = classify(index: index, value: value, tokens: tokens, consumed: &consumed, date: date, unclear: unclear)
            if treatment == nil { unclear.insert(index) }
            let used = (0 ..< tokens.count).filter { $0 == index || consumed[$0] != before[$0] }
            items.append(TreatmentDictationReading.Item(number: ranges[index], words: joined(used, tokens: tokens, ranges: ranges),
                                                        text: text, value: value, treatment: treatment))
        }
        return TreatmentDictationReading(items: items, date: date,
                                         mentions: mentions(tokens: tokens, consumed: consumed, ranges: ranges, characters: Array(input)))
    }

    /// The places of the tokens an amount used, as one piece where only filler words stand between them.
    private static func joined(_ used: [Int], tokens: [Token], ranges: [Range<Int>]) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var previous: Int?
        for index in used {
            if let last = previous, let piece = pieces.last, tokens[(last + 1) ..< index].allSatisfy(isFiller) {
                pieces[pieces.count - 1] = piece.lowerBound ..< ranges[index].upperBound
            } else {
                pieces.append(ranges[index])
            }
            previous = index
        }
        return pieces
    }

    private static func isFiller(_ token: Token) -> Bool {
        if case .word(let word) = token { return fillers.contains(word) }
        return false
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

    /// The tokens and where each stands in `input`. Letters are lowered one by one, so that the places stay the same.
    private static func tokenize(_ input: String) -> (tokens: [Token], ranges: [Range<Int>]) {
        let chars = input.map { character -> Character in
            let lowered = character.lowercased()
            return lowered.count == 1 ? Character(lowered) : character
        }
        var tokens: [Token] = []
        var ranges: [Range<Int>] = []
        var index = 0
        while index < chars.count {
            let character = chars[index]
            let start = index
            // Every token that the pass below adds ends where the next pass starts.
            defer { if tokens.count > ranges.count { ranges.append(start ..< index) } }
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
                // "p.m." and "a.m." are one word.
                if character == "p" || character == "a", index + 3 < chars.count, String(chars[(index + 1) ... (index + 3)]) == ".m." {
                    tokens.append(.word(String(character) + "m"))
                    index += 4
                    continue
                }
                var end = index
                while end < chars.count, chars[end].isLetter || chars[end] == "'" || chars[end] == "’" { end += 1 }
                tokens.append(.word(String(chars[index ..< end])))
                index = end
                continue
            }
            index += 1
        }
        return (tokens, ranges)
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

    private static func unitKind(_ word: String) -> DictatedTreatment.Kind? {
        if carbUnits.contains(word) { return .carbs }
        if insulinUnits.contains(word) { return .insulin }
        if minuteUnits.contains(word) || hourUnits.contains(word) { return .exercise }
        if mmolUnits.contains(word) || mgUnits.contains(word) { return .glucose }
        return nil
    }

    private static func word(at index: Int, in tokens: [Token]) -> String? {
        guard tokens.indices.contains(index), case .word(let word) = tokens[index] else { return nil }
        return word
    }

    private static func isNumberWord(at index: Int, in tokens: [Token]) -> Bool {
        word(at: index, in: tokens).map(numberWords.contains) ?? false
    }

    private static func keyword(at index: Int, in tokens: [Token]) -> DictatedTreatment.Kind? {
        word(at: index, in: tokens).flatMap(keywordKind)
    }

    /// The first place from `index` on, in the direction of `step`, that is not a filler word.
    private static func pastFillers(from index: Int, step: Int, in tokens: [Token]) -> Int {
        var index = index
        while let word = word(at: index, in: tokens), fillers.contains(word) { index += step }
        return index
    }

    /// "at 8": a time word right before a number without am or pm.
    private static func isBareTime(at index: Int, in tokens: [Token]) -> Bool {
        word(at: index - 1, in: tokens).map(timePrefixes.contains) ?? false
    }

    /// The number, or the word for one, that a keyword can belong to on one side: past fillers and two plain words.
    private static func amount(besides keyword: Int, step: Int, tokens: [Token], consumed: [Bool]) -> Int? {
        var index = keyword + step
        var plainWords = 0
        while tokens.indices.contains(index) {
            switch tokens[index] {
            case .clock:
                return nil
            case .number:
                return isBareTime(at: index, in: tokens) ? nil : index
            case .word(let word):
                if numberWords.contains(word) { return index }
                if keywordKind(word) != nil { return nil }
                if !fillers.contains(word), !consumed[index] {
                    plainWords += 1
                    if plainWords == 3 { return nil }
                }
            }
            index += step
        }
        return nil
    }

    /// The number after the keyword needs it: no unit or keyword of its own says what that number is.
    private static func isClaimed(keyword place: Int, tokens: [Token], consumed: [Bool]) -> Bool {
        guard let kind = keyword(at: place, in: tokens),
              let number = amount(besides: place, step: 1, tokens: tokens, consumed: consumed), !consumed[number] else { return false }
        var after = number + 1
        while isNumberWord(at: after, in: tokens) { after += 1 }
        if after < tokens.count, consumed[after] {
            // "one hour ago" is a time, not an amount.
            return !isNumberWord(at: number, in: tokens)
        }
        if let unit = word(at: after, in: tokens).flatMap(unitKind) { return unit == kind }
        after = pastFillers(from: after, step: 1, in: tokens)
        guard let other = keyword(at: after, in: tokens) else { return true }
        return other == kind || isClaimed(keyword: after, tokens: tokens, consumed: consumed)
    }

    /// Another kind's keyword at the place, which no number after it needs.
    private static func contradicts(_ kind: DictatedTreatment.Kind, at index: Int, tokens: [Token], consumed: [Bool]) -> Bool {
        guard let word = word(at: index, in: tokens), let other = keywordKind(word), other != kind, !consumed[index],
              !mealWords.contains(word) else { return false }
        return !isClaimed(keyword: index, tokens: tokens, consumed: consumed)
    }

    /// The number at `index` has the keyword before it, but something else says that it may not be its amount.
    private static func isAmbiguous(_ kind: DictatedTreatment.Kind, keyword place: Int, before index: Int, tokens: [Token],
                                    consumed: [Bool], unclear: Set<Int>) -> Bool {
        // "insulin at 8"
        if kind != .glucose, isBareTime(at: index, in: tokens) { return true }
        // "bolus for 30"
        if kind == .insulin, let word = word(at: index - 1, in: tokens), purposeWords.contains(word) { return true }
        // "insulin 30 carbs"
        if contradicts(kind, at: pastFillers(from: index + 1, step: 1, in: tokens), tokens: tokens, consumed: consumed) { return true }
        // "insulin for the meal 4": two keywords in front.
        let before = pastFillers(from: place - 1, step: -1, in: tokens)
        if let other = keyword(at: before, in: tokens), other != kind, !consumed[before] { return true }
        // "30 insulin 4": the number in front could not be told either.
        guard let previous = amount(besides: place, step: -1, tokens: tokens, consumed: consumed) else { return false }
        return unclear.contains(previous) || isNumberWord(at: previous, in: tokens)
    }

    /// Insulin words, units and words for numbers that no number used, as they stand in the sentence.
    private static func mentions(tokens: [Token], consumed: [Bool], ranges: [Range<Int>], characters: [Character]) -> [TreatmentDictationReading.Mention] {
        var marked: Set<Int> = []
        var numbers: Set<Int> = []
        for index in tokens.indices where !consumed[index] {
            guard let said = word(at: index, in: tokens) else { continue }
            if insulinKeywords.contains(said) { marked.insert(index) }
            if let kind = unitKind(said), kind != .exercise { marked.insert(index) }
            guard numberWords.contains(said) else { continue }

            let before = pastFillers(from: index - 1, step: -1, in: tokens)
            if numbers.contains(index - 1) {
                numbers.insert(index)
            } else if keyword(at: before, in: tokens) != nil, !consumed[before] {
                marked.insert(before)
                numbers.insert(index)
            }
            var after = index + 1
            while isNumberWord(at: after, in: tokens) { after += 1 }
            guard after < tokens.count, !consumed[after], let next = word(at: after, in: tokens),
                  let kind = unitKind(next) ?? keywordKind(next) else { continue }
            marked.insert(after)
            numbers.insert(index)
            let repeated = pastFillers(from: after + 1, step: 1, in: tokens)
            if keyword(at: repeated, in: tokens) == kind, !consumed[repeated] { marked.insert(repeated) }
        }

        var phrases: [[Int]] = []
        for index in marked.union(numbers).sorted() {
            if let last = phrases.last?.last, tokens[(last + 1) ..< index].allSatisfy(isFiller) {
                phrases[phrases.count - 1].append(index)
            } else {
                phrases.append([index])
            }
        }
        return phrases.map { phrase in
            let words = phrase.compactMap { word(at: $0, in: tokens) }
            return TreatmentDictationReading.Mention(text: String(characters[ranges[phrase[0]].lowerBound ..< ranges[phrase[phrase.count - 1]].upperBound]),
                                                     kind: words.lazy.compactMap { unitKind($0) ?? keywordKind($0) }.first,
                                                     hasNumberWord: !numbers.isDisjoint(with: phrase))
        }
    }

    /// A unit word right after the number decides; else the nearest keyword before it (up to three plain words
    /// back, never across another number); else a keyword right after it. A keyword that could belong to another
    /// number too, or a number that two words claim, decides nothing: the number is asked about.
    private static func classify(index: Int, value: Double, tokens: [Token], consumed: inout [Bool], date: Date,
                                 unclear: Set<Int>) -> DictatedTreatment? {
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
                // "insulin four 30": the word has the keyword.
                if numberWords.contains(word) { return nil }
                if let found = keywordKind(word) {
                    if isAmbiguous(found, keyword: back, before: index, tokens: tokens, consumed: consumed, unclear: unclear) { return nil }
                    kind = found
                    consumed[back] = true
                    break
                }
                plainWords += 1
                back -= 1
            }
        }

        // "at 8 insulin 4": the keyword belongs to the next number, the 8 is a time.
        if kind == nil, isBareTime(at: index, in: tokens) { return nil }

        if kind == nil {
            var after = index + 1
            while after < tokens.count, case .word(let word) = tokens[after], !consumed[after] {
                if fillers.contains(word) {
                    after += 1
                    continue
                }
                if let found = keywordKind(word) {
                    // "30 insulin 4", "30 insulin and carbs"
                    let following = pastFillers(from: after + 1, step: 1, in: tokens)
                    if isClaimed(keyword: after, tokens: tokens, consumed: consumed)
                        || contradicts(found, at: following, tokens: tokens, consumed: consumed) { return nil }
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

    /// The insulin and the carbs, insulin first: "4 U insulin, 45 g carbs". nil without either.
    static func doses(_ treatments: [DictatedTreatment], isMgDl: Bool) -> String? {
        let doses = treatments.filter { $0.kind == .insulin } + treatments.filter { $0.kind == .carbs }
        return doses.isEmpty ? nil : doses.map { summary($0, isMgDl: isMgDl) }.joined(separator: ", ")
    }

    /// Everything that will be saved, insulin first, with the time when it is not now: what a shortcut asks about.
    static func question(_ treatments: [DictatedTreatment], isMgDl: Bool, now: Date) -> String {
        let ordered = treatments.filter { $0.kind == .insulin } + treatments.filter { $0.kind != .insulin }
        let amounts = ordered.map { summary($0, isMgDl: isMgDl) }.joined(separator: ", ")
        guard let date = treatments.first?.date, abs(date.timeIntervalSince(now)) >= 60 else { return amounts }
        return amounts + ", " + timeText(date, now: now)
    }

    /// "No amount was understood for: four units insulin". nil when everything named has its amount.
    static func withoutAmount(_ texts: [String]) -> String? {
        guard !texts.isEmpty else { return nil }
        return String(format: TreatmentDictationTexts.text("noAmountFormat", "No amount was understood for: %@"), texts.joined(separator: ", "))
    }

    /// The bare number, as it is shown and edited.
    static func number(_ treatment: DictatedTreatment, isMgDl: Bool) -> String {
        guard treatment.kind == .glucose else { return TreatmentAmountRuler.text(treatment.value) }
        return TreatmentDictationValidator.glucoseInMgDl(treatment, isMgDl: isMgDl).mgDlToMmol(mgDl: isMgDl).bgValueToString(mgDl: isMgDl)
    }

    static func unit(_ kind: DictatedTreatment.Kind, isMgDl: Bool) -> String {
        switch kind {
        case .carbs: return Texts_TreatmentsView.carbsUnit
        case .insulin: return Texts_TreatmentsView.insulinUnit
        case .exercise: return Texts_TreatmentsView.exerciseUnit
        case .glucose: return isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        case .note: return ""
        }
    }

    static func amount(_ treatment: DictatedTreatment, isMgDl: Bool) -> String {
        number(treatment, isMgDl: isMgDl) + " " + unit(treatment.kind, isMgDl: isMgDl)
    }

    /// "Save 3 entries". Ukrainian needs three forms; a sentence never holds the 21 that would need the first again.
    static func saveTitle(count: Int) -> String {
        switch count {
        case ...1: return TreatmentDictationTexts.text("save.one", "Save 1 entry")
        case 2 ... 4: return String(format: TreatmentDictationTexts.text("save.few", "Save %d entries"), count)
        default: return String(format: TreatmentDictationTexts.text("save.many", "Save %d entries"), count)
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

// MARK: - The sheet's draft

/// What the person settled by hand for the sentence in the sheet: what an unclear number is, a changed amount or time,
/// and what must not be saved. Each choice belongs to one number. It is forgotten as soon as the text up to that number
/// changes, or the parser reads the number in another way, so it can never land on another amount.
struct TreatmentDictationDraft {
    struct Entry: Equatable {
        var kind: DictatedTreatment.Kind
        var value: Double
        var glucoseUnit: DictatedGlucoseUnit?
        /// nil: the time of the sentence.
        var date: Date?
    }

    enum State: Equatable {
        case entry(DictatedTreatment)
        /// A number nobody explained yet. It blocks saving.
        case unclear
        case dropped
    }

    struct Row: Identifiable, Equatable {
        let item: TreatmentDictationReading.Item
        let state: State

        var id: Int { item.number.lowerBound }
        var treatment: DictatedTreatment? {
            if case .entry(let treatment) = state { return treatment }
            return nil
        }
    }

    private struct Choice {
        /// The text up to and including the number.
        let prefix: [Character]
        let read: DictatedTreatment?
        /// nil: not to be saved.
        let entry: Entry?
    }

    private var choices: [Choice] = []

    func rows(for text: String, now: Date, calendar: Calendar = .current) -> [Row] {
        let reading = TreatmentDictationParser.read(text, now: now, calendar: calendar)
        let characters = Array(text)
        return reading.items.map { item in
            if let choice = choices.last(where: { Self.applies($0, to: item, in: characters) }) {
                guard let entry = choice.entry else { return Row(item: item, state: .dropped) }
                return Row(item: item, state: .entry(DictatedTreatment(kind: entry.kind, value: entry.value, date: entry.date ?? reading.date,
                                                                      glucoseUnit: entry.glucoseUnit, note: nil)))
            }
            return Row(item: item, state: item.treatment.map { State.entry($0) } ?? .unclear)
        }
    }

    /// Insulin words and units that no amount in `rows` covers. While a number still waits for its answer only the
    /// amounts said as words are told: the answer may explain the rest.
    func withoutAmount(for text: String, rows: [Row], now: Date, calendar: Calendar = .current) -> [String] {
        let reading = TreatmentDictationParser.read(text, now: now, calendar: calendar)
        let isWaiting = rows.contains { $0.state == .unclear }
        let kinds: [DictatedTreatment.Kind] = isWaiting ? [.carbs, .insulin, .exercise, .glucose] : rows.compactMap { $0.treatment?.kind }
        return reading.withoutAmount(kinds: kinds)
    }

    /// `entry` nil leaves the number out.
    mutating func choose(_ entry: Entry?, for item: TreatmentDictationReading.Item, in text: String) {
        let characters = Array(text)
        guard item.number.upperBound <= characters.count else { return }
        choices.removeAll { Self.applies($0, to: item, in: characters) }
        choices.append(Choice(prefix: Array(characters[..<item.number.upperBound]), read: item.treatment, entry: entry))
    }

    /// Brings back everything that was left out.
    mutating func restoreDropped() {
        choices.removeAll { $0.entry == nil }
    }

    private static func applies(_ choice: Choice, to item: TreatmentDictationReading.Item, in characters: [Character]) -> Bool {
        item.number.upperBound == choice.prefix.count && characters.starts(with: choice.prefix)
            && item.treatment?.kind == choice.read?.kind && item.treatment?.value == choice.read?.value
            && item.treatment?.glucoseUnit == choice.read?.glucoseUnit
    }
}

// MARK: - Sheet

/// Opened from the microphone of the Treatments screen and the entry panel: a text field (the keyboard's microphone
/// dictates into it), what will be saved, a question for every number that is not clear, and Save. Nothing is saved
/// until the person presses Save.
struct TreatmentDictationView: View {
    let coreDataManager: CoreDataManager
    let onSave: () -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @State private var draft = TreatmentDictationDraft()
    @State private var editedRow: TreatmentDictationDraft.Row?
    @State private var saveFailed = false

    private var isMgDl: Bool { UserDefaults.standard.bloodGlucoseUnitIsMgDl }

    var body: some View {
        let now = Date()
        let rows = draft.rows(for: text, now: now)
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field(rows)
                    if isEmpty {
                        examples
                    } else {
                        entryList(rows, now: now)
                        ForEach(rows.filter { $0.state == .unclear }) { row in
                            question(row)
                        }
                        droppedLine(rows)
                        if rows.isEmpty {
                            caption(TreatmentDictationTexts.text("nothingUnderstood", "No amount was found in the text."))
                        }
                    }
                    if saveFailed {
                        caption(TreatmentDictationTexts.text("saveFailed", "The entries could not be saved."))
                            .foregroundStyle(ConstantsAppColors.urgent)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(ConstantsAppColors.background)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isEmpty { saveBar(rows, now: now) }
            }
            .navigationTitle(TreatmentDictationTexts.text("title", "Say an entry"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                    }
                    .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                    .accessibilityLabel(Texts_Common.Cancel)
                }
            }
            .sheet(item: $editedRow) { row in
                if let treatment = row.treatment {
                    DictatedTreatmentEditor(treatment: treatment, isMgDl: isMgDl, onDone: { entry in
                        draft.choose(entry, for: row.item, in: text)
                        editedRow = nil
                    }, onCancel: { editedRow = nil })
                }
            }
        }
    }

    // MARK: the field

    private func field(_ rows: [TreatmentDictationDraft.Row]) -> some View {
        let placeholder = TreatmentDictationTexts.text("placeholder", "Speak or type")
        return VStack(alignment: .leading, spacing: 8) {
            DictationTextField(text: $text, placeholder: placeholder, highlights: highlights(rows))
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if text.isEmpty {
                Label(TreatmentDictationTexts.text("microphone", "the microphone is at the bottom right of the keyboard"), systemImage: "mic")
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .padding(16)
        .background(ConstantsAppColors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(ConstantsAppColors.accent, lineWidth: 1.5)
        }
    }

    /// The words of every amount in the colour of its entry; an unclear number in amber.
    private func highlights(_ rows: [TreatmentDictationDraft.Row]) -> [DictationTextField.Highlight] {
        rows.flatMap { row -> [DictationTextField.Highlight] in
            let color: Color
            switch row.state {
            case .entry(let treatment): color = tint(treatment.kind)
            case .unclear: color = ConstantsAppColors.warning
            case .dropped: return []
            }
            return row.item.words.map { DictationTextField.Highlight(range: $0, color: UIColor(color).withAlphaComponent(0.3)) }
        }
    }

    private func tint(_ kind: DictatedTreatment.Kind) -> Color {
        TreatmentEntryColors.tint(for: TreatmentDictationValidator.treatmentType(for: kind))
    }

    // MARK: examples

    private var examples: some View {
        let glucose = isMgDl ? TreatmentDictationTexts.text("example.glucoseMgDl", "sugar 130")
            : TreatmentDictationTexts.text("example.glucoseMmol", "sugar 7.4")
        return VStack(alignment: .leading, spacing: 8) {
            heading(TreatmentDictationTexts.text("examples", "For example"))
            example(.carbs, TreatmentDictationTexts.text("example.carbs", "45 g carbs"))
            example(.insulin, TreatmentDictationTexts.text("example.insulin", "4 units insulin at 14:30"))
            example(.glucose, glucose)
            example(.exercise, TreatmentDictationTexts.text("example.exercise", "run 30 minutes"))
            example(.note, TreatmentDictationTexts.text("example.note", "note: new needle"))
            caption(TreatmentDictationTexts.text("hint", "Several entries fit in one sentence. Without a time they are saved for now."))
                .padding(.top, 4)
        }
    }

    private func example(_ kind: DictatedTreatment.Kind, _ words: String) -> some View {
        HStack(spacing: 12) {
            icon(kind, size: 30)
            Text(String(format: TreatmentDictationTexts.text("quotedFormat", "“%@”"), words))
                .foregroundStyle(ConstantsAppColors.primaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(ConstantsAppColors.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func icon(_ kind: DictatedTreatment.Kind, size: CGFloat) -> some View {
        Image(systemName: TreatmentDictationValidator.treatmentType(for: kind).iconSystemName)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint(kind))
            .frame(width: size, height: size)
            .background(tint(kind).opacity(0.2), in: Circle())
            .accessibilityHidden(true)
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ConstantsAppColors.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private func caption(_ words: String) -> some View {
        Text(words)
            .font(.footnote)
            .foregroundStyle(ConstantsAppColors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: what will be saved

    @ViewBuilder private func entryList(_ rows: [TreatmentDictationDraft.Row], now: Date) -> some View {
        let entries = rows.filter { $0.treatment != nil }
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    heading(TreatmentDictationTexts.text("understood", "Will be saved"))
                    Spacer()
                    Text(TreatmentDictationTexts.text("tapToChange", "tap to change"))
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                VStack(spacing: 0) {
                    ForEach(entries) { row in
                        if let treatment = row.treatment {
                            entryRow(row, treatment, now: now)
                            if row.id != entries.last?.id {
                                Divider().padding(.leading, 60)
                            }
                        }
                    }
                }
                .background(ConstantsAppColors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }

    private func entryRow(_ row: TreatmentDictationDraft.Row, _ treatment: DictatedTreatment, now: Date) -> some View {
        let problem = TreatmentDictationValidator.problem(for: treatment, isMgDl: isMgDl, now: now)
        let isNote = treatment.kind == .note
        return HStack(spacing: 4) {
            Button {
                editedRow = row
            } label: {
                HStack(spacing: 12) {
                    icon(treatment.kind, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(isNote ? treatment.note ?? "" : TreatmentDictationValidator.treatmentType(for: treatment.kind).asString())
                            .foregroundStyle(ConstantsAppColors.primaryText)
                            .multilineTextAlignment(.leading)
                        Text(problem?.message ?? TreatmentDictationFormat.timeText(treatment.date, now: now))
                            .font(.footnote)
                            .foregroundStyle(problem == nil ? ConstantsAppColors.secondaryText : ConstantsAppColors.urgent)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    if !isNote {
                        Text(TreatmentDictationFormat.amount(treatment, isMgDl: isMgDl))
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(tint(treatment.kind))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isNote)

            Button {
                // A note is the whole sentence.
                if isNote { text = "" } else { draft.choose(nil, for: row.item, in: text) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TreatmentDictationTexts.text("leaveOut", "Do not save") + ": " + TreatmentDictationFormat.summary(treatment, isMgDl: isMgDl))
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
    }

    /// What was left out, and the way back.
    @ViewBuilder private func droppedLine(_ rows: [TreatmentDictationDraft.Row]) -> some View {
        let dropped = rows.filter { $0.state == .dropped }.map(\.item.text)
        if !dropped.isEmpty {
            HStack {
                caption(String(format: TreatmentDictationTexts.text("leftOutFormat", "Will not be saved: %@"), dropped.joined(separator: ", ")))
                Spacer()
                Button(TreatmentDictationTexts.text("restore", "Bring back")) { draft.restoreDropped() }
                    .font(.footnote.weight(.semibold))
            }
        }
    }

    // MARK: an unclear number

    private func question(_ row: TreatmentDictationDraft.Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                heading(String(format: TreatmentDictationTexts.text("whatIsFormat", "“%@”: what is it?"), row.item.text))
                caption(TreatmentDictationTexts.text("unanswered", "nothing is saved without an answer"))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    answer(row, .carbs)
                    answer(row, .insulin)
                    answer(row, .exercise)
                    answer(row, nil)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        answer(row, .carbs)
                        answer(row, .insulin)
                    }
                    HStack(spacing: 8) {
                        answer(row, .exercise)
                        answer(row, nil)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ConstantsAppColors.warning.opacity(0.15), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(ConstantsAppColors.warning.opacity(0.7), lineWidth: 1)
        }
    }

    /// `kind` nil: the number means nothing and is left out.
    private func answer(_ row: TreatmentDictationDraft.Row, _ kind: DictatedTreatment.Kind?) -> some View {
        let title: String
        switch kind {
        case .some(.carbs): title = TreatmentDictationTexts.text("answer.carbs", "g carbs")
        case .some(.insulin): title = TreatmentDictationTexts.text("answer.insulin", "U insulin")
        case .some(.exercise): title = TreatmentDictationTexts.text("answer.exercise", "min exercise")
        default: title = TreatmentDictationTexts.text("answer.nothing", "Nothing")
        }
        return Button {
            draft.choose(kind.map { TreatmentDictationDraft.Entry(kind: $0, value: row.item.value, glucoseUnit: nil, date: nil) }, for: row.item, in: text)
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ConstantsAppColors.primaryText)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(ConstantsAppColors.secondCard, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: saving

    /// Says how many entries it saves, and right above it names the insulin and the carbs, because the list itself can be
    /// behind the keyboard. A sentence without any number can only be kept as a note, and the button says so.
    private func saveBar(_ rows: [TreatmentDictationDraft.Row], now: Date) -> some View {
        let treatments = rows.compactMap(\.treatment)
        let isUnclear = rows.contains { $0.state == .unclear }
        let hasProblem = treatments.contains { TreatmentDictationValidator.problem(for: $0, isMgDl: isMgDl, now: now) != nil }
        let isEnabled = rows.isEmpty || (!treatments.isEmpty && !isUnclear && !hasProblem)

        let doses = TreatmentDictationFormat.doses(treatments, isMgDl: isMgDl)
        let missing = TreatmentDictationFormat.withoutAmount(draft.withoutAmount(for: text, rows: rows, now: now))

        return VStack(spacing: 8) {
            if let missing {
                Label(missing, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let doses {
                Text(doses)
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(ConstantsAppColors.primaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            saveControl(rows, treatments, isEnabled: isEnabled, doses: doses, now: now)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(ConstantsAppColors.background)
    }

    private func saveControl(_ rows: [TreatmentDictationDraft.Row], _ treatments: [DictatedTreatment], isEnabled: Bool, doses: String?, now: Date) -> some View {
        Button {
            if rows.isEmpty {
                if let note = TreatmentDictationParser.noteOnly(text, now: Date()) { persist([note]) }
            } else {
                // "Now" is the moment of the press, not of the last word.
                persist(treatments.map { $0.date == now ? $0.moved(to: Date()) : $0 })
            }
        } label: {
            Text(rows.isEmpty ? TreatmentDictationTexts.text("saveAsNote", "Save as a note") : TreatmentDictationFormat.saveTitle(count: treatments.count))
                .font(.headline)
                .foregroundStyle(isEnabled ? Color.white : ConstantsAppColors.secondaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(isEnabled ? ConstantsAppColors.accent : ConstantsAppColors.secondCard, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityValue(doses ?? "")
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

// MARK: - Changing one entry

/// The type, amount and time of one entry of the sentence.
private struct DictatedTreatmentEditor: View {
    let treatment: DictatedTreatment
    let isMgDl: Bool
    let onDone: (TreatmentDictationDraft.Entry) -> Void
    let onCancel: () -> Void

    @State private var kind: DictatedTreatment.Kind
    @State private var amount: String
    @State private var date: Date
    @FocusState private var amountIsFocused: Bool
    private let openedAt = Date()
    private let shownAmount: String

    init(treatment: DictatedTreatment, isMgDl: Bool, onDone: @escaping (TreatmentDictationDraft.Entry) -> Void, onCancel: @escaping () -> Void) {
        self.treatment = treatment
        self.isMgDl = isMgDl
        self.onDone = onDone
        self.onCancel = onCancel
        shownAmount = TreatmentDictationFormat.number(treatment, isMgDl: isMgDl)
        _kind = State(initialValue: treatment.kind)
        _amount = State(initialValue: shownAmount)
        _date = State(initialValue: treatment.date)
    }

    /// Untouched parts stay exactly as they were said.
    private var entry: TreatmentDictationDraft.Entry? {
        let isSameAmount = amount == shownAmount && kind == treatment.kind
        guard let value = isSameAmount ? treatment.value : amount.toDouble() else { return nil }
        return TreatmentDictationDraft.Entry(kind: kind, value: value, glucoseUnit: isSameAmount ? treatment.glucoseUnit : nil,
                                             date: date == treatment.date ? nil : date)
    }

    private var problem: TreatmentDictationProblem? {
        entry.flatMap { entry in
            TreatmentDictationValidator.problem(for: DictatedTreatment(kind: entry.kind, value: entry.value, date: date,
                                                                      glucoseUnit: entry.glucoseUnit, note: nil),
                                                isMgDl: isMgDl, now: openedAt)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(Texts_TreatmentsView.treatmentType, selection: $kind) {
                        ForEach([DictatedTreatment.Kind.carbs, .insulin, .exercise, .glucose], id: \.self) { kind in
                            Text(TreatmentDictationValidator.treatmentType(for: kind).asString()).tag(kind)
                        }
                    }
                    HStack {
                        TextField("0", text: $amount)
                            .keyboardType(.decimalPad)
                            .focused($amountIsFocused)
                            .font(.title2.weight(.semibold))
                            .accessibilityLabel(TreatmentDictationValidator.treatmentType(for: kind).asString())
                        Text(TreatmentDictationFormat.unit(kind, isMgDl: isMgDl))
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                    DatePicker(Texts_BgReadings.date, selection: $date,
                               in: ...openedAt.addingTimeInterval(kind == .glucose ? 0 : TreatmentDictationValidator.maximumFutureInterval),
                               displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    if let problem {
                        Text(problem.message)
                            .foregroundStyle(ConstantsAppColors.urgent)
                    }
                }
            }
            .navigationTitle(TreatmentDictationValidator.treatmentType(for: kind).asString())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Texts_Common.Cancel, action: onCancel)
                        .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.Ok) {
                        if let entry { onDone(entry) }
                    }
                    .disabled(entry == nil || problem != nil)
                }
            }
            .onAppear { amountIsFocused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Field

/// A growing text field with coloured places behind some of its words. The text itself is never touched: changing its
/// attributes while the keyboard dictates could end the dictation, so the colours are views behind the letters.
private struct DictationTextField: UIViewRepresentable {
    struct Highlight: Equatable {
        /// Character offsets in the text.
        let range: Range<Int>
        let color: UIColor
    }

    @Binding var text: String
    let placeholder: String
    let highlights: [Highlight]

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeUIView(context: Context) -> HighlightingTextView {
        let view = HighlightingTextView()
        view.delegate = context.coordinator
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = UIColor(ConstantsAppColors.primaryText)
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.accessibilityLabel = placeholder
        return view
    }

    func updateUIView(_ view: HighlightingTextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text { view.text = text }
        view.highlights = highlights.compactMap { highlight in
            guard let range = Self.utf16Range(highlight.range, in: text) else { return nil }
            return (range, highlight.color)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HighlightingTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: fitting.height)
    }

    /// Character offsets as the UTF-16 offsets of UIKit.
    static func utf16Range(_ range: Range<Int>, in text: String) -> Range<Int>? {
        guard let start = text.index(text.startIndex, offsetBy: range.lowerBound, limitedBy: text.endIndex),
              let end = text.index(text.startIndex, offsetBy: range.upperBound, limitedBy: text.endIndex) else { return nil }
        let lower = text.utf16.distance(from: text.startIndex, to: start)
        return lower ..< lower + text.utf16.distance(from: start, to: end)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text ?? ""
        }
    }
}

private final class HighlightingTextView: UITextView {
    /// UTF-16 offsets.
    var highlights: [(range: Range<Int>, color: UIColor)] = [] {
        didSet { setNeedsLayout() }
    }

    private var markers: [UIView] = []
    private var hasBeenFocused = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !hasBeenFocused else { return }
        hasBeenFocused = true
        DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var places: [(rect: CGRect, color: UIColor)] = []
        for highlight in highlights {
            guard let start = position(from: beginningOfDocument, offset: highlight.range.lowerBound),
                  let end = position(from: beginningOfDocument, offset: highlight.range.upperBound),
                  let range = textRange(from: start, to: end) else { continue }
            // The first and last rectangles of a selection are its empty handles.
            for selection in selectionRects(for: range) where selection.rect.width > 1 {
                places.append((selection.rect.insetBy(dx: -3, dy: 0), highlight.color))
            }
        }
        while markers.count < places.count {
            let marker = UIView()
            marker.isUserInteractionEnabled = false
            marker.layer.cornerRadius = 6
            insertSubview(marker, at: 0)
            markers.append(marker)
        }
        for (index, marker) in markers.enumerated() {
            marker.isHidden = index >= places.count
            guard index < places.count else { continue }
            marker.frame = places[index].rect
            marker.backgroundColor = places[index].color
        }
    }
}
