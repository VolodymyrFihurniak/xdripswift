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
# "for 30" after an insulin word names what the dose is for, not the dose.
PURPOSE_WORDS = {"for", "на", "під", "до"}
# These name an occasion as often as an amount: "insulin 4 for the meal".
MEAL_WORDS = {"meal", "snack", "обід", "сніданок", "вечеря", "перекус"}
NUMBER_WORDS = {"half", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty",
                "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred",
                "пів", "півтора", "півтори", "один", "одна", "одну", "одне", "два", "дві", "три", "чотири", "п'ять", "п’ять",
                "шість", "сім", "вісім", "дев'ять", "дев’ять", "десять", "одинадцять", "дванадцять", "тринадцять",
                "чотирнадцять", "п'ятнадцять", "п’ятнадцять", "шістнадцять", "сімнадцять", "вісімнадцять",
                "дев'ятнадцять", "дев’ятнадцять", "двадцять", "тридцять", "сорок", "п'ятдесят", "п’ятдесят", "шістдесят",
                "сімдесят", "вісімдесят", "дев'яносто", "дев’яносто", "сто"}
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


def unit_kind(w):
    if w in CARB_UNITS:
        return "carbs"
    if w in INSULIN_UNITS:
        return "insulin"
    if w in MINUTE_UNITS or w in HOUR_UNITS:
        return "exercise"
    if w in MMOL_UNITS or w in MG_UNITS:
        return "glucose"
    return None


def word_at(index, tokens):
    return tokens[index][1] if 0 <= index < len(tokens) and tokens[index][0] == "word" else None


def past_fillers(index, step, tokens):
    while word_at(index, tokens) in FILLERS:
        index += step
    return index


def is_bare_time(index, tokens):
    return word_at(index - 1, tokens) in TIME_PREFIXES


def amount(keyword, step, tokens, consumed):
    """The number (or the word for one) that a keyword can belong to on one side: past fillers and two plain words."""
    index = keyword + step
    plain = 0
    while 0 <= index < len(tokens):
        if tokens[index][0] == "clock":
            return None
        if tokens[index][0] == "number":
            return None if is_bare_time(index, tokens) else index
        word = tokens[index][1]
        if word in NUMBER_WORDS:
            return index
        if keyword_kind(word) is not None:
            return None
        if word not in FILLERS and not consumed[index]:
            plain += 1
            if plain == 3:
                return None
        index += step
    return None


def is_claimed(keyword, tokens, consumed):
    """True when the number after the keyword needs it: no unit or keyword of its own says what that number is."""
    number = amount(keyword, 1, tokens, consumed)
    if number is None or consumed[number]:
        return False
    after = number + 1
    while word_at(after, tokens) in NUMBER_WORDS:
        after += 1
    if after < len(tokens) and consumed[after]:
        return tokens[number][0] == "number"
    kind = keyword_kind(tokens[keyword][1])
    unit = unit_kind(word_at(after, tokens))
    if unit is not None:
        return unit == kind
    after = past_fillers(after, 1, tokens)
    other = keyword_kind(word_at(after, tokens))
    return other is None or other == kind or is_claimed(after, tokens, consumed)


def contradicts(kind, index, tokens, consumed):
    """Another kind's keyword at the place, which no number after it needs."""
    word = word_at(index, tokens)
    other = keyword_kind(word)
    if other is None or other == kind or consumed[index] or word in MEAL_WORDS:
        return False
    return not is_claimed(index, tokens, consumed)


def is_ambiguous_before(kind, keyword, index, tokens, consumed, unclear):
    """The number at `index` has the keyword before it; something else says that it is not its amount."""
    if kind != "glucose" and is_bare_time(index, tokens):
        return True
    if kind == "insulin" and word_at(index - 1, tokens) in PURPOSE_WORDS:
        return True
    if contradicts(kind, past_fillers(index + 1, 1, tokens), tokens, consumed):
        return True
    # "insulin for the meal 4": two keywords in front.
    before = past_fillers(keyword - 1, -1, tokens)
    other = keyword_kind(word_at(before, tokens))
    if other is not None and other != kind and not consumed[before]:
        return True
    # "30 insulin 4": the number in front could not be told either.
    previous = amount(keyword, -1, tokens, consumed)
    return previous is not None and (previous in unclear or tokens[previous][0] == "word")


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


def classify(index, value, tokens, consumed, date, unclear):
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
            if word in NUMBER_WORDS:
                return None
            found = keyword_kind(word)
            if found is not None:
                if is_ambiguous_before(found, back, index, tokens, consumed, unclear):
                    return None
                kind = found
                consumed[back] = True
                break
            plain += 1
            back -= 1
    if kind is None and is_bare_time(index, tokens):
        return None
    if kind is None:
        after = index + 1
        while after < len(tokens) and tokens[after][0] == "word" and not consumed[after]:
            word = tokens[after][1]
            if word in FILLERS:
                after += 1
                continue
            found = keyword_kind(word)
            if found is not None:
                if is_claimed(after, tokens, consumed) or contradicts(found, past_fillers(after + 1, 1, tokens), tokens, consumed):
                    return None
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


def unexplained(tokens, consumed, kinds):
    """Insulin words, units and words for numbers that no number used, as phrases."""
    marked = set()
    certain = set()
    for index, tok in enumerate(tokens):
        if consumed[index] or tok[0] != "word":
            continue
        word = tok[1]
        if word in INSULIN_KEYWORDS or unit_kind(word) in ("carbs", "insulin", "glucose"):
            marked.add(index)
        if word not in NUMBER_WORDS:
            continue
        before = past_fillers(index - 1, -1, tokens)
        if index - 1 in certain or (keyword_kind(word_at(before, tokens)) is not None and not consumed[before]):
            marked.add(before)
            certain.add(index)
        after = index + 1
        while word_at(after, tokens) in NUMBER_WORDS:
            after += 1
        said = word_at(after, tokens)
        if said is not None and not consumed[after] and (unit_kind(said) or keyword_kind(said)):
            marked.add(after)
            certain.add(index)
            repeated = past_fillers(after + 1, 1, tokens)
            if keyword_kind(word_at(repeated, tokens)) == (unit_kind(said) or keyword_kind(said)) and not consumed[repeated]:
                marked.add(repeated)
    marked |= certain
    phrases = []
    for index in sorted(marked):
        if phrases and all(word_at(i, tokens) in FILLERS for i in range(phrases[-1][-1] + 1, index)):
            phrases[-1].append(index)
        else:
            phrases.append([index])
    result = []
    for phrase in phrases:
        kind = next((unit_kind(tokens[i][1]) or keyword_kind(tokens[i][1]) for i in phrase
                     if unit_kind(tokens[i][1]) or keyword_kind(tokens[i][1])), None)
        # Without a number word the word is only a loose mention when the kind has an amount.
        if certain & set(phrase) or kind not in kinds:
            words = " ".join(tokens[i][1] for i in range(phrase[0], phrase[-1] + 1))
            if words not in result:
                result.append(words)
    return result


def parse(text, now=NOW):
    return read(text, now)[:2]


def read(text, now=NOW):
    note = note_text(text)
    if note is not None:
        return [("note", 0.0, now, None, note)], [], []
    tokens = tokenize(text)
    consumed = [False] * len(tokens)
    date = time_in(tokens, consumed, now)
    treatments, unrecognised = [], []
    unclear = set()
    for index, tok in enumerate(tokens):
        if consumed[index] or tok[0] != "number":
            continue
        consumed[index] = True
        t = classify(index, tok[1], tokens, consumed, date, unclear)
        if t is None:
            unclear.add(index)
            unrecognised.append(tok[2])
        else:
            treatments.append(t)
    return treatments, unrecognised, unexplained(tokens, consumed, {t[0] for t in treatments})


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
    # A number that two words claim, or that stands on both sides of one keyword, is asked about.
    "bolus for 30 carbs", "болюс на 30 вуглеводів", "bolus for 30", "bolus for 30 carbs 4", "bolus for 30 carbs 4 units",
    "insulin four and 30 carbs", "insulin four 30", "at 8 insulin 4", "о 8 інсулін 4", "insulin at 19", "insulin 4 at 8",
    "40 dose 6", "30 інсулін 4", "45 dose 6 units", "30 insulin 4 carbs", "30 insulin 4 g", "30 carbs 4 insulin 8",
    "insulin 4 carbs 30 insulin", "insulin 4 carbs", "insulin 4 carbs 20 minutes ago", "30 carbs then 4",
    "інсулін на обід 4", "інсулін 4 на обід", "інсулін 4 на обід 45", "insulin 4 with the meal", "carbs 45 bolus 4 insulin",
    "glucose 6.5 insulin 4 carbs 30", "6.5 sugar 4 insulin", "insulin carbs 30", "30 insulin carbs", "four insulin 30",
    "30 carbs insulin four",
    # Words that no number used.
    "30 grams carbs and four units insulin", "30 г вуглеводів і чотири одиниці інсуліну", "45 g carbs and insulin",
    "injected 4 units of insulin", "4 insulin one hour ago", "carbs 30 two hours ago", "30 g carbs, twenty five minutes walk",
]


def show(text):
    treatments, unrecognised, words = read(text)
    parts = []
    for kind, value, date, unit, note in treatments:
        extra = f" unit={unit}" if unit else ""
        extra += f" note={note!r}" if note else ""
        parts.append(f"{kind} {value:g} t={epoch(date)}{extra}")
    print(f"{text!r}\n    -> [{'; '.join(parts)}] unrecognised={unrecognised}" + (f" unexplained={words}" if words else ""))


if __name__ == "__main__":
    print("now =", epoch(NOW))
    for phrase in PHRASES:
        show(phrase)
