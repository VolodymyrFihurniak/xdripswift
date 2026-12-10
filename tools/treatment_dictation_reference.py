#!/usr/bin/env python3
"""Reference port of TreatmentDictationParser (xDrip/SwiftUIViews/Treatments/TreatmentDictation.swift).

The Swift tests in `xDrip Tests/TreatmentDictationTests.swift` take every expected number from this script:
run it and compare. Calendar = UTC Gregorian, now = 2026-12-08 12:00:00 UTC (a Tuesday) = 1796731200.

    python3 tools/treatment_dictation_reference.py
"""

from datetime import datetime, timedelta, timezone

NOW = datetime(2026, 12, 8, 12, 0, 0, tzinfo=timezone.utc)

CARB_UNITS = {"g", "gr", "gram", "grams", "gramme", "grammes", "г", "гр", "грам", "грама", "грами", "грамів"}
CARB_KEYWORDS = {"carbs", "carb", "carbohydrate", "carbohydrates", "ate", "eat", "eaten", "meal", "snack",
                 "вуглеводи", "вуглевод", "вуглеводів", "вуглеводу", "їв", "їла", "з'їв", "з’їв", "з'їла", "з’їла",
                 "обід", "сніданок", "вечеря", "перекус"}
INSULIN_UNITS = {"u", "iu", "unit", "units", "од", "одиниця", "одиниці", "одиниць", "одиницю"}
INSULIN_KEYWORDS = {"insulin", "bolus", "dose", "injected", "injection",
                    "інсулін", "інсуліну", "болюс", "доза", "дози", "дозу", "вколов", "вколола", "уколов", "уколола"}
MINUTE_UNITS = {"min", "mins", "minute", "minutes", "хв", "хвилина", "хвилини", "хвилин", "хвилину"}
HOUR_UNITS = {"h", "hr", "hrs", "hour", "hours", "год", "година", "години", "годин", "годину"}
EXERCISE_KEYWORDS = {"exercise", "workout", "walk", "walked", "run", "ran", "running", "jog", "jogged", "gym",
                     "training", "trained", "swim", "swam", "bike", "cycling",
                     "тренування", "тренувався", "тренувалась", "ходьба", "ходив", "ходила", "біг", "бігав",
                     "бігала", "пробіжка", "прогулянка", "прогулянку", "зарядка", "спорт"}
GLUCOSE_KEYWORDS = {"glucose", "sugar", "bg", "fingerstick", "finger", "meter",
                    "цукор", "цукру", "глюкоза", "глюкози", "глюкозу", "глюкометр", "глюкометра"}
MMOL_UNITS = {"mmol", "ммоль"}
MG_UNITS = {"mg", "mgdl", "мг", "мгдл"}
FILLERS = {"of", "is", "was", "at", "about", "around", "a", "an", "the", "and", "my", "for", "with", "to", "on",
           "на", "у", "в", "о", "об", "це", "був", "була", "близько", "приблизно", "і", "та", "з"}
TIME_PREFIXES = {"at", "о", "в", "об"}
AGO_MARKERS = {"ago", "тому"}
SINGULAR_UNITS = {"hour", "minute", "годину", "хвилину"}
NOTE_KEYWORDS = {"note", "notes", "нотатка", "нотатку", "нотатки", "запис", "коментар"}


def is_digit(c):
    return c in "0123456789"


def tokenize(text):
    chars = list(text.lower().replace("p.m.", "pm").replace("a.m.", "am"))
    tokens = []
    i = 0
    n = len(chars)
    while i < n:
        c = chars[i]
        if is_digit(c):
            end = i
            while end < n and is_digit(chars[end]):
                end += 1
            whole = "".join(chars[i:end])
            if (end + 2 < n and chars[end] == ":" and is_digit(chars[end + 1]) and is_digit(chars[end + 2])
                    and int(whole) <= 23 and int("".join(chars[end + 1:end + 3])) <= 59):
                tokens.append(("clock", int(whole), int("".join(chars[end + 1:end + 3]))))
                i = end + 3
                continue
            if end + 1 < n and chars[end] in ".," and is_digit(chars[end + 1]):
                f = end + 1
                while f < n and is_digit(chars[f]):
                    f += 1
                t = whole + "." + "".join(chars[end + 1:f])
                tokens.append(("number", float(t), t))
                i = f
                continue
            tokens.append(("number", float(whole), whole))
            i = end
            continue
        if c.isalpha():
            end = i
            while end < n and (chars[end].isalpha() or chars[end] in "'’"):
                end += 1
            tokens.append(("word", "".join(chars[i:end])))
            i = end
            continue
        i += 1
    return tokens


def keyword_kind(w):
    if w in CARB_KEYWORDS:
        return "carbs"
    if w in INSULIN_KEYWORDS:
        return "insulin"
    if w in EXERCISE_KEYWORDS:
        return "exercise"
    if w in GLUCOSE_KEYWORDS:
        return "glucose"
    return None


def clock_date(hour, minute, now):
    today = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if (today - now).total_seconds() > 3600:
        return today - timedelta(days=1)
    return today


def time_in(tokens, consumed, now):
    for index, tok in enumerate(tokens):
        if tok[0] == "clock":
            hour24 = tok[1]
            consumed[index] = True
            if index + 1 < len(tokens) and tokens[index + 1][0] == "word" and tokens[index + 1][1] in ("am", "pm"):
                suffix = tokens[index + 1][1]
                consumed[index + 1] = True
                if 1 <= tok[1] <= 12:
                    if suffix == "pm" and tok[1] < 12:
                        hour24 = tok[1] + 12
                    if suffix == "am" and tok[1] == 12:
                        hour24 = 0
            if index > 0 and tokens[index - 1][0] == "word" and tokens[index - 1][1] in TIME_PREFIXES:
                consumed[index - 1] = True
            return clock_date(hour24, tok[2], now)
        if tok[0] == "word":
            marker = tok[1]
            if not (marker in AGO_MARKERS and index >= 1 and not consumed[index - 1]
                    and tokens[index - 1][0] == "word"):
                continue
            unit = tokens[index - 1][1]
            if unit in MINUTE_UNITS:
                unit_seconds = 60
            elif unit in HOUR_UNITS:
                unit_seconds = 3600
            else:
                continue
            if index >= 2 and not consumed[index - 2] and tokens[index - 2][0] == "number":
                consumed[index - 2] = consumed[index - 1] = consumed[index] = True
                return now - timedelta(seconds=tokens[index - 2][1] * unit_seconds)
            if unit in SINGULAR_UNITS:
                consumed[index - 1] = consumed[index] = True
                return now - timedelta(seconds=unit_seconds)
        if tok[0] == "number":
            if not (index + 1 < len(tokens) and tokens[index + 1][0] == "word"
                    and tokens[index + 1][1] in ("am", "pm") and tok[1] == round(tok[1]) and 1 <= tok[1] <= 12):
                continue
            suffix = tokens[index + 1][1]
            hour24 = int(tok[1])
            if suffix == "pm" and hour24 < 12:
                hour24 += 12
            if suffix == "am" and hour24 == 12:
                hour24 = 0
            consumed[index] = consumed[index + 1] = True
            if index > 0 and tokens[index - 1][0] == "word" and tokens[index - 1][1] in TIME_PREFIXES:
                consumed[index - 1] = True
            return clock_date(hour24, 0, now)
    return now


def classify(index, value, tokens, consumed, date):
    kind = None
    factor = 1.0
    glucose_unit = None
    nxt = index + 1
    if nxt < len(tokens) and not consumed[nxt] and tokens[nxt][0] == "word":
        word = tokens[nxt][1]
        if word in CARB_UNITS:
            kind = "carbs"
        elif word in INSULIN_UNITS:
            kind = "insulin"
        elif word in MINUTE_UNITS:
            kind = "exercise"
        elif word in HOUR_UNITS:
            kind = "exercise"
            factor = 60.0
        elif word in MMOL_UNITS:
            kind = "glucose"
            glucose_unit = "mmol"
        elif word in MG_UNITS:
            kind = "glucose"
            glucose_unit = "mgdl"
        if kind is not None:
            consumed[nxt] = True
            after = nxt + 1
            while after < len(tokens) and tokens[after][0] == "word" and not consumed[after]:
                repeated = tokens[after][1]
                if repeated in FILLERS:
                    after += 1
                    continue
                if keyword_kind(repeated) == kind:
                    consumed[after] = True
                break
    if kind is None:
        back = index - 1
        plain = 0
        while back >= 0 and plain < 3 and tokens[back][0] == "word":
            word = tokens[back][1]
            if consumed[back] or word in FILLERS:
                back -= 1
                continue
            found = keyword_kind(word)
            if found is not None:
                kind = found
                consumed[back] = True
                break
            plain += 1
            back -= 1
    if kind is None:
        after = index + 1
        while after < len(tokens) and tokens[after][0] == "word" and not consumed[after]:
            word = tokens[after][1]
            if word in FILLERS:
                after += 1
                continue
            found = keyword_kind(word)
            if found is not None:
                kind = found
                consumed[after] = True
            break
    if kind is None:
        return None
    return (kind, value * factor, date, glucose_unit if kind == "glucose" else None, None)


def note_text(text):
    trimmed = text.strip()
    end = None
    for i, c in enumerate(trimmed):
        if c.isspace() or c == ":":
            end = i
            break
    if end is None:
        return None
    first = trimmed[:end].lower()
    if first not in NOTE_KEYWORDS:
        return None
    rest = trimmed[end:].strip(" \t\r\n:,-")
    return rest or None


def parse(text, now=NOW):
    note = note_text(text)
    if note is not None:
        return [("note", 0.0, now, None, note)], []
    tokens = tokenize(text)
    consumed = [False] * len(tokens)
    date = time_in(tokens, consumed, now)
    treatments, unrecognised = [], []
    for index, tok in enumerate(tokens):
        if consumed[index] or tok[0] != "number":
            continue
        consumed[index] = True
        t = classify(index, tok[1], tokens, consumed, date)
        if t is None:
            unrecognised.append(tok[2])
        else:
            treatments.append(t)
    return treatments, unrecognised


def epoch(d):
    return int(d.timestamp())


PHRASES = [
    "30 grams carbs and 4 units insulin",
    "30 g carbs",
    "carbs 45",
    "ate 45",
    "4.5 units insulin at 14:30",
    "insulin 4,5",
    "walk 30 minutes",
    "walked for 1 hour",
    "exercise 45",
    "glucose 6.5",
    "bg 120 mg",
    "6.5 mmol",
    "sugar 7.2 mmol/l 10 minutes ago",
    "30 carbs 20 minutes ago",
    "30 carbs an hour ago",
    "30 g carbs at 2:30 pm",
    "30 g carbs at 12 am",
    "30 g carbs at 13:00",
    "30 g carbs at 11:30 pm",
    "carbs 30 insulin 4",
    "30 carbs and 4 insulin",
    "insulin 4 carbs 30",
    "30 g of carbs and 4 units of insulin",
    "30 carbs 4",
    "carbs 30 and 40",
    "30 insulin 4",
    "note: felt dizzy after the walk",
    "Note felt dizzy 20 minutes",
    "note",
    "hello there",
    "30",
    "вуглеводи 30 г і інсулін 4 одиниці",
    "30 грамів вуглеводів та 4 од інсуліну о 14:30",
    "їв 45 і 4 одиниці інсуліну 20 хвилин тому",
    "ходьба 30 хвилин",
    "цукор 6,5",
    "нотатка: болить голова",
    "I had a big pizza 30",
    "2 units insulin 14:30",
    "2.0 units",
    "0.05 units insulin",
    "carbs 400",
    "bg 6.5",
    "glucose 400 mg 5 minutes ago",
    "glucose 20 mmol",
    "30 carbs at 23:30",
    "30 carbs at 12:30",
    "4 units insulin 1 hour ago",
    "3 hours ago 30 carbs",
]


def show(text):
    treatments, unrecognised = parse(text)
    parts = []
    for kind, value, date, unit, note in treatments:
        extra = f" unit={unit}" if unit else ""
        extra += f" note={note!r}" if note else ""
        parts.append(f"{kind} {value:g} t={epoch(date)}{extra}")
    print(f"{text!r}\n    -> [{'; '.join(parts)}] unrecognised={unrecognised}")


if __name__ == "__main__":
    print("now =", epoch(NOW))
    for phrase in PHRASES:
        show(phrase)
