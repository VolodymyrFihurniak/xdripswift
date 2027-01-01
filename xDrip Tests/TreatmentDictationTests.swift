//
//  TreatmentDictationTests.swift
//  xdripTests
//
//  Treatments typed or dictated as one sentence (TreatmentDictation.swift): what the parser understands in English
//  and Ukrainian, the time of day it takes from the sentence, what it refuses to guess, the limits and the stored
//  glucose value. Expected values come from tools/treatment_dictation_reference.py (a Python port of the same
//  parser, UTC), not from reading the Swift.
//

import XCTest
@testable import xdrip

final class TreatmentDictationTests: XCTestCase {
    /// 2026-12-08 12:00 UTC, a Tuesday.
    private let now = Date(timeIntervalSince1970: 1_796_731_200)

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func parse(_ text: String) -> TreatmentDictationResult {
        TreatmentDictationParser.parse(text, now: now, calendar: utc)
    }

    private func assertSingle(_ text: String, _ kind: DictatedTreatment.Kind, _ value: Double, at time: TimeInterval = 1_796_731_200,
                              unit: DictatedGlucoseUnit? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let result = parse(text)
        XCTAssertEqual(result.treatments.count, 1, text, file: file, line: line)
        XCTAssertEqual(result.unrecognised, [], text, file: file, line: line)
        guard let treatment = result.treatments.first else { return }
        XCTAssertEqual(treatment.kind, kind, text, file: file, line: line)
        XCTAssertEqual(treatment.value, value, accuracy: 1e-9, text, file: file, line: line)
        XCTAssertEqual(treatment.date.timeIntervalSince1970, time, accuracy: 0.5, text, file: file, line: line)
        XCTAssertEqual(treatment.glucoseUnit, unit, text, file: file, line: line)
    }

    // MARK: what is understood

    func testCarbsAndInsulinInOneSentence() {
        let result = parse("30 grams carbs and 4 units insulin")
        XCTAssertEqual(result.treatments.map(\.kind), [.carbs, .insulin])
        XCTAssertEqual(result.treatments.map(\.value), [30, 4])
        XCTAssertEqual(result.unrecognised, [])
    }

    func testKeywordBeforeAndAfterTheNumber() {
        assertSingle("30 g carbs", .carbs, 30)
        assertSingle("carbs 45", .carbs, 45)
        assertSingle("ate 45", .carbs, 45)
        assertSingle("insulin 4,5", .insulin, 4.5)
        assertSingle("2.0 units", .insulin, 2)
    }

    func testTwoAmountsInEitherOrder() {
        for text in ["carbs 30 insulin 4", "30 carbs and 4 insulin", "30 g of carbs and 4 units of insulin"] {
            let result = parse(text)
            XCTAssertEqual(result.treatments.map(\.kind), [.carbs, .insulin], text)
            XCTAssertEqual(result.treatments.map(\.value), [30, 4], text)
            XCTAssertEqual(result.unrecognised, [], text)
        }
        let reversed = parse("insulin 4 carbs 30")
        XCTAssertEqual(reversed.treatments.map(\.kind), [.insulin, .carbs])
        XCTAssertEqual(reversed.treatments.map(\.value), [4, 30])
    }

    func testExerciseMinutesAndHours() {
        assertSingle("walk 30 minutes", .exercise, 30)
        assertSingle("walked for 1 hour", .exercise, 60)
        assertSingle("exercise 45", .exercise, 45)
        assertSingle("ходьба 30 хвилин", .exercise, 30)
    }

    func testGlucoseWithAndWithoutAUnit() {
        assertSingle("glucose 6.5", .glucose, 6.5)
        assertSingle("bg 120 mg", .glucose, 120, unit: .mgDl)
        assertSingle("6.5 mmol", .glucose, 6.5, unit: .mmol)
        assertSingle("цукор 6,5", .glucose, 6.5)
        assertSingle("sugar 7.2 mmol/l 10 minutes ago", .glucose, 7.2, at: 1_796_730_600, unit: .mmol)
    }

    func testUkrainian() {
        let first = parse("вуглеводи 30 г і інсулін 4 одиниці")
        XCTAssertEqual(first.treatments.map(\.kind), [.carbs, .insulin])
        XCTAssertEqual(first.treatments.map(\.value), [30, 4])

        let second = parse("30 грамів вуглеводів та 4 од інсуліну о 14:30")
        XCTAssertEqual(second.treatments.map(\.kind), [.carbs, .insulin])
        XCTAssertEqual(second.treatments.map { $0.date.timeIntervalSince1970 }, [1_796_653_800, 1_796_653_800])
        XCTAssertEqual(second.unrecognised, [])

        let third = parse("їв 45 і 4 одиниці інсуліну 20 хвилин тому")
        XCTAssertEqual(third.treatments.map(\.kind), [.carbs, .insulin])
        XCTAssertEqual(third.treatments.map(\.value), [45, 4])
        XCTAssertEqual(third.treatments.map { $0.date.timeIntervalSince1970 }, [1_796_730_000, 1_796_730_000])
    }

    // MARK: time

    func testClockTimeAheadOfAnHourIsYesterday() {
        // 14:30 is two and a half hours ahead of 12:00: said just after midnight it can only be yesterday.
        assertSingle("4.5 units insulin at 14:30", .insulin, 4.5, at: 1_796_653_800)
        assertSingle("2 units insulin 14:30", .insulin, 2, at: 1_796_653_800)
        assertSingle("30 carbs at 23:30", .carbs, 30, at: 1_796_686_200)
    }

    func testClockTimeWithinAnHourAheadIsToday() {
        assertSingle("30 g carbs at 13:00", .carbs, 30, at: 1_796_734_800)
        assertSingle("30 carbs at 12:30", .carbs, 30, at: 1_796_733_000)
    }

    func testMeridiemTimes() {
        assertSingle("30 g carbs at 2:30 pm", .carbs, 30, at: 1_796_653_800)
        assertSingle("30 g carbs at 11:30 pm", .carbs, 30, at: 1_796_686_200)
        assertSingle("30 g carbs at 12 am", .carbs, 30, at: 1_796_688_000)
        assertSingle("30 carbs at 2 pm", .carbs, 30, at: 1_796_652_000)
        assertSingle("30 carbs at 12 pm", .carbs, 30, at: 1_796_731_200)
    }

    func testTimeAgo() {
        assertSingle("30 carbs 20 minutes ago", .carbs, 30, at: 1_796_730_000)
        assertSingle("30 carbs an hour ago", .carbs, 30, at: 1_796_727_600)
        assertSingle("4 units insulin 1 hour ago", .insulin, 4, at: 1_796_727_600)
        assertSingle("3 hours ago 30 carbs", .carbs, 30, at: 1_796_720_400)
    }

    // MARK: what is never guessed

    func testNumbersWithoutAUnitOrKeywordAreNotUnderstood() {
        XCTAssertEqual(parse("30").unrecognised, ["30"])
        XCTAssertEqual(parse("30").treatments, [])
        XCTAssertEqual(parse("I had a big pizza 30").unrecognised, ["30"])
        XCTAssertEqual(parse("hello there"), TreatmentDictationResult(treatments: [], unrecognised: []))

        let second = parse("carbs 30 and 40")
        XCTAssertEqual(second.treatments.map(\.value), [30])
        XCTAssertEqual(second.unrecognised, ["40"])
    }

    /// "30 insulin 4" was read as 30 U of insulin. Nothing says which of the two numbers the word belongs to.
    func testAKeywordBetweenTwoNumbersIsNobodys() {
        for (text, numbers) in [("30 insulin 4", ["30", "4"]), ("40 dose 6", ["40", "6"]), ("30 інсулін 4", ["30", "4"]),
                                ("30 carbs 4", ["30", "4"]), ("30 carbs then 4", ["30", "4"]), ("30 carbs 4 insulin 8", ["30", "4", "8"]),
                                ("insulin 4 carbs 30 insulin", ["4", "30"])] {
            let result = parse(text)
            XCTAssertEqual(result.treatments, [], text)
            XCTAssertEqual(result.unrecognised, numbers, text)
        }
        // A unit, or a keyword on the other side of every number, settles it.
        let unit = parse("45 dose 6 units")
        XCTAssertEqual(unit.treatments.map(\.value), [6])
        XCTAssertEqual(unit.unrecognised, ["45"])
        XCTAssertEqual(parse("glucose 6.5 insulin 4 carbs 30").treatments.map(\.kind), [.glucose, .insulin, .carbs])
        XCTAssertEqual(parse("6.5 sugar 4 insulin").treatments.map(\.value), [6.5, 4])
        XCTAssertEqual(parse("carbs 45 bolus 4 insulin").unrecognised, [])
    }

    // MARK: notes

    func testNotes() {
        let first = parse("note: felt dizzy after the walk")
        XCTAssertEqual(first.treatments.map(\.kind), [.note])
        XCTAssertEqual(first.treatments.first?.note, "felt dizzy after the walk")
        XCTAssertEqual(first.unrecognised, [])

        // Numbers inside a note stay text.
        XCTAssertEqual(parse("Note felt dizzy 20 minutes").treatments.first?.note, "felt dizzy 20 minutes")
        XCTAssertEqual(parse("нотатка: болить голова").treatments.first?.note, "болить голова")
        XCTAssertEqual(parse("note"), TreatmentDictationResult(treatments: [], unrecognised: []))
    }

    func testNoteOnlyKeepsTheWholeText() {
        let note = TreatmentDictationParser.noteOnly("  hello there ", now: now)
        XCTAssertEqual(note?.kind, .note)
        XCTAssertEqual(note?.note, "hello there")
        XCTAssertNil(TreatmentDictationParser.noteOnly("   ", now: now))
    }

    // MARK: limits

    private func problem(_ text: String, isMgDl: Bool = true) -> TreatmentDictationProblem? {
        let result = parse(text)
        XCTAssertEqual(result.treatments.count, 1, text)
        guard let treatment = result.treatments.first else { return nil }
        return TreatmentDictationValidator.problem(for: treatment, isMgDl: isMgDl, now: now)
    }

    func testAmountLimitsAreTheEditorsLimits() {
        XCTAssertEqual(problem("carbs 400"), .carbs)
        XCTAssertEqual(problem("0.5 g carbs"), .carbs)
        XCTAssertNil(problem("carbs 300"))
        XCTAssertEqual(problem("0.05 units insulin"), .insulin)
        XCTAssertEqual(problem("insulin 51"), .insulin)
        XCTAssertNil(problem("insulin 50"))
        XCTAssertEqual(problem("exercise 601"), .exercise)
        XCTAssertNil(problem("exercise 600"))
    }

    func testGlucoseLimitsFollowTheUnit() {
        // 6.5 with no unit is read in the display unit: 6.5 mg/dL is below the lowest value the app accepts.
        XCTAssertEqual(problem("bg 6.5", isMgDl: true), .glucose)
        XCTAssertNil(problem("bg 6.5", isMgDl: false))
        XCTAssertNil(problem("glucose 400 mg 5 minutes ago"))
        XCTAssertEqual(problem("glucose 401 mg"), .glucose)
        XCTAssertEqual(problem("glucose 37 mg"), .glucose)
        // 20 mmol/L is 360 mg/dL.
        XCTAssertNil(problem("glucose 20 mmol", isMgDl: true))
        XCTAssertNil(problem("glucose 20 mmol", isMgDl: false))
    }

    func testTimeLimits() {
        let ahead = DictatedTreatment(kind: .carbs, value: 30, date: now.addingTimeInterval(3601), glucoseUnit: nil, note: nil)
        XCTAssertEqual(TreatmentDictationValidator.problem(for: ahead, isMgDl: true, now: now), .future)
        let withinHour = DictatedTreatment(kind: .carbs, value: 30, date: now.addingTimeInterval(3600), glucoseUnit: nil, note: nil)
        XCTAssertNil(TreatmentDictationValidator.problem(for: withinHour, isMgDl: true, now: now))

        // A glucose check already happened: no future time at all (a minute of clock difference is allowed).
        let checkAhead = DictatedTreatment(kind: .glucose, value: 120, date: now.addingTimeInterval(61), glucoseUnit: .mgDl, note: nil)
        XCTAssertEqual(TreatmentDictationValidator.problem(for: checkAhead, isMgDl: true, now: now), .future)

        let old = DictatedTreatment(kind: .carbs, value: 30, date: now.addingTimeInterval(-7 * 86_400 - 1), glucoseUnit: nil, note: nil)
        XCTAssertEqual(TreatmentDictationValidator.problem(for: old, isMgDl: true, now: now), .tooOld)
        let weekAgo = DictatedTreatment(kind: .carbs, value: 30, date: now.addingTimeInterval(-7 * 86_400), glucoseUnit: nil, note: nil)
        XCTAssertNil(TreatmentDictationValidator.problem(for: weekAgo, isMgDl: true, now: now))
    }

    // MARK: stored value

    func testGlucoseIsStoredInMgDlRoundedAsTheEditorRoundsIt() throws {
        let mmol = try XCTUnwrap(parse("6.5 mmol").treatments.first)
        // 6.5 mmol/L = 117.117... mg/dL: whole mg/dL for a mg/dL phone, one decimal for an mmol/L phone.
        XCTAssertEqual(TreatmentDictationValidator.storedValue(mmol, isMgDl: true), 117, accuracy: 1e-9)
        XCTAssertEqual(TreatmentDictationValidator.storedValue(mmol, isMgDl: false), 117.1, accuracy: 1e-9)

        let mg = try XCTUnwrap(parse("bg 120 mg").treatments.first)
        XCTAssertEqual(TreatmentDictationValidator.storedValue(mg, isMgDl: true), 120, accuracy: 1e-9)
        XCTAssertEqual(TreatmentDictationValidator.storedValue(mg, isMgDl: false), 120, accuracy: 1e-9)

        let plain = try XCTUnwrap(parse("glucose 6.5").treatments.first)
        XCTAssertEqual(TreatmentDictationValidator.storedValue(plain, isMgDl: false), 117.1, accuracy: 1e-9)

        let carbs = try XCTUnwrap(parse("30 g carbs").treatments.first)
        XCTAssertEqual(TreatmentDictationValidator.storedValue(carbs, isMgDl: true), 30, accuracy: 1e-9)
        let note = try XCTUnwrap(parse("note: tired").treatments.first)
        XCTAssertEqual(TreatmentDictationValidator.storedValue(note, isMgDl: true), 0, accuracy: 1e-9)
    }

    func testTreatmentTypes() {
        XCTAssertEqual(TreatmentDictationValidator.treatmentType(for: .carbs), .Carbs)
        XCTAssertEqual(TreatmentDictationValidator.treatmentType(for: .insulin), .Insulin)
        XCTAssertEqual(TreatmentDictationValidator.treatmentType(for: .exercise), .Exercise)
        XCTAssertEqual(TreatmentDictationValidator.treatmentType(for: .glucose), .BgCheck)
        XCTAssertEqual(TreatmentDictationValidator.treatmentType(for: .note), .Note)
    }

    // MARK: plain words

    func testSummaryShowsGlucoseInTheDisplayUnit() throws {
        let mmol = try XCTUnwrap(parse("6.5 mmol").treatments.first)
        XCTAssertTrue(TreatmentDictationFormat.summary(mmol, isMgDl: false).contains("6.5"))
        XCTAssertTrue(TreatmentDictationFormat.summary(mmol, isMgDl: true).contains("117"))
        let carbs = try XCTUnwrap(parse("30 g carbs").treatments.first)
        XCTAssertTrue(TreatmentDictationFormat.summary(carbs, isMgDl: true).contains("30"))
    }

    /// "bolus for 30 carbs" was read as 30 units of insulin and "at 8 insulin 4" as 8. A number that two words claim, or
    /// a bare hour, is asked about.
    func testANumberTwoWordsClaimIsNotADose() {
        for text in ["bolus for 30 carbs", "insulin four and 30 carbs", "болюс на 30 вуглеводів"] {
            let result = parse(text)
            XCTAssertEqual(result.treatments, [], text)
            XCTAssertEqual(result.unrecognised, ["30"], text)
        }
        for text in ["at 8 insulin 4", "о 8 інсулін 4"] {
            let result = parse(text)
            XCTAssertEqual(result.treatments.map(\.value), [4], text)
            XCTAssertEqual(result.treatments.map(\.kind), [.insulin], text)
            XCTAssertEqual(result.unrecognised, ["8"], text)
        }
        XCTAssertEqual(parse("insulin at 19").unrecognised, ["19"])
    }

    /// "for 30" after an insulin word is what the dose is for; two keywords in front of one number leave it open too.
    func testADoseForSomethingIsAskedAbout() {
        for (text, number) in [("bolus for 30", "30"), ("болюс на 4", "4"), ("інсулін на обід 4", "4"), ("insulin carbs 30", "30"),
                               ("carbs 45 insulin", "45"), ("insulin four 30", "30"), ("four insulin 30", "30")] {
            let result = parse(text)
            XCTAssertEqual(result.treatments, [], text)
            XCTAssertEqual(result.unrecognised, [number], text)
        }
        let both = parse("bolus for 30 carbs 4 units")
        XCTAssertEqual(both.treatments.map(\.value), [4])
        XCTAssertEqual(both.unrecognised, ["30"])

        // A unit decides, and the name of a meal is not an amount of carbs.
        assertSingle("болюс на 4 од", .insulin, 4)
        assertSingle("інсулін 4 на обід", .insulin, 4)
        assertSingle("insulin 4 with the meal", .insulin, 4)
        let dinner = parse("вколола 4 на вечерю, обід 45")
        XCTAssertEqual(dinner.treatments.map(\.kind), [.insulin, .carbs])
        XCTAssertEqual(dinner.treatments.map(\.value), [4, 45])
    }

    // MARK: what has no amount

    func testAnAmountSaidAsAWordIsTold() {
        for (text, told) in [("30 grams carbs and four units insulin", ["four units insulin"]),
                             ("30 г вуглеводів і Чотири одиниці інсуліну", ["Чотири одиниці інсуліну"]),
                             ("30 carbs insulin four", ["insulin four"]), ("45 g carbs and insulin", ["insulin"]),
                             ("carbs 30 two hours ago", ["two hours"]), ("4 units and six units insulin", ["six units insulin"])] {
            let result = parse(text)
            XCTAssertEqual(result.withoutAmount, told, text)
            XCTAssertEqual(result.treatments.count, 1, text)
            XCTAssertEqual(result.unrecognised, [], text)
        }
        for text in ["injected 4 units of insulin", "bolus insulin 4", "4 insulin one hour ago", "sugar 7.2 mmol/l", "hello there", "note: two units"] {
            XCTAssertEqual(parse(text).withoutAmount, [], text)
        }
        XCTAssertNil(TreatmentDictationFormat.withoutAmount([]))
        XCTAssertTrue(TreatmentDictationFormat.withoutAmount(["six units", "insulin"])?.hasSuffix("six units, insulin") ?? false)
    }

    func testTheSheetTellsWhatHasNoAmountOnceTheNumbersAreAnswered() {
        var draft = TreatmentDictationDraft()
        let text = "bolus for 30 carbs"
        func told() -> [String] {
            draft.withoutAmount(for: text, rows: draft.rows(for: text, now: now, calendar: utc), now: now, calendar: utc)
        }
        XCTAssertEqual(told(), [])
        choose(&draft, .carbs, 30, number: 0, in: text)
        XCTAssertEqual(told(), ["bolus"])
        choose(&draft, .insulin, 30, number: 0, in: text)
        XCTAssertEqual(told(), [])
    }

    func testTheInsulinIsNamedFirst() {
        let entries = parse("45 g carbs, walk 20 minutes and 4.5 units insulin").treatments
        let insulin = TreatmentDictationFormat.summary(entries[2], isMgDl: true)
        let carbs = TreatmentDictationFormat.summary(entries[0], isMgDl: true)
        XCTAssertEqual(TreatmentDictationFormat.doses(entries, isMgDl: true), insulin + ", " + carbs)
        XCTAssertNil(TreatmentDictationFormat.doses([entries[1]], isMgDl: true))

        // The question of the shortcut names everything, and the time only when it is not now.
        let walk = TreatmentDictationFormat.summary(entries[1], isMgDl: true)
        XCTAssertEqual(TreatmentDictationFormat.question(entries, isMgDl: true, now: now), [insulin, carbs, walk].joined(separator: ", "))
        let earlier = parse("4 units insulin 2 hours ago").treatments
        let time = TreatmentDictationFormat.timeText(now.addingTimeInterval(-7200), now: now)
        XCTAssertEqual(TreatmentDictationFormat.question(earlier, isMgDl: true, now: now),
                       TreatmentDictationFormat.summary(earlier[0], isMgDl: true) + ", " + time)
    }

    // MARK: the sheet

    private func words(_ text: String) -> [[String]] {
        let characters = Array(text)
        return TreatmentDictationParser.read(text, now: now, calendar: utc).items.map { $0.words.map { String(characters[$0]) } }
    }

    func testTheWordsOfEveryAmountAreFound() {
        XCTAssertEqual(words("45 г вуглеводів і 4,5 одиниці інсуліну о 19:10, цукор 7.4, 20"),
                       [["45 г вуглеводів"], ["4,5 одиниці інсуліну"], ["цукор 7.4"], ["20"]])
        XCTAssertEqual(words("30 g of carbs at 2 p.m. and Insulin 4"), [["30 g of carbs"], ["Insulin 4"]])
        // A word in between that says nothing is not coloured.
        XCTAssertEqual(words("ate pizza 30"), [["ate", "30"]])
        XCTAssertEqual(words("note: tired"), [["note: tired"]])
    }

    private func states(_ draft: TreatmentDictationDraft, _ text: String) -> [TreatmentDictationDraft.State] {
        draft.rows(for: text, now: now, calendar: utc).map(\.state)
    }

    private func treatment(_ kind: DictatedTreatment.Kind, _ value: Double) -> DictatedTreatment {
        DictatedTreatment(kind: kind, value: value, date: now, glucoseUnit: nil, note: nil)
    }

    private func choose(_ draft: inout TreatmentDictationDraft, _ kind: DictatedTreatment.Kind?, _ value: Double, number: Int, in text: String) {
        let item = draft.rows(for: text, now: now, calendar: utc)[number].item
        draft.choose(kind.map { TreatmentDictationDraft.Entry(kind: $0, value: value, glucoseUnit: nil, date: nil) }, for: item, in: text)
    }

    func testAnUnclearNumberWaitsForTheAnswer() {
        var draft = TreatmentDictationDraft()
        let text = "45 g carbs, 20"
        XCTAssertEqual(states(draft, text), [.entry(treatment(.carbs, 45)), .unclear])
        choose(&draft, .exercise, 20, number: 1, in: text)
        XCTAssertEqual(states(draft, text), [.entry(treatment(.carbs, 45)), .entry(treatment(.exercise, 20))])
        choose(&draft, nil, 20, number: 1, in: text)
        XCTAssertEqual(states(draft, text), [.entry(treatment(.carbs, 45)), .dropped])
        draft.restoreDropped()
        XCTAssertEqual(states(draft, text), [.entry(treatment(.carbs, 45)), .unclear])
    }

    func testAnAnswerNeverMovesToAnotherNumber() {
        var draft = TreatmentDictationDraft()
        choose(&draft, .insulin, 4, number: 0, in: "4")
        XCTAssertEqual(states(draft, "4"), [.entry(treatment(.insulin, 4))])
        // More words after it keep the answer.
        XCTAssertEqual(states(draft, "4 and 30 carbs"), [.entry(treatment(.insulin, 4)), .entry(treatment(.carbs, 30))])
        // A longer number, another number in front, or a unit that says something else: asked or read again.
        XCTAssertEqual(states(draft, "45"), [.unclear])
        XCTAssertEqual(states(draft, "30 4"), [.unclear, .unclear])
        XCTAssertEqual(states(draft, "4 g"), [.entry(treatment(.carbs, 4))])
        XCTAssertEqual(states(draft, "4 minutes ago"), [])
    }

    func testAChangedAmountKeepsTheTimeOfTheSentence() {
        var draft = TreatmentDictationDraft()
        let text = "carbs 30 at 11:00"
        choose(&draft, .carbs, 35, number: 0, in: text)
        let row = draft.rows(for: text, now: now, calendar: utc).first
        XCTAssertEqual(row?.treatment?.value, 35)
        XCTAssertEqual(row?.treatment?.date, now.addingTimeInterval(-3600))
    }
}
