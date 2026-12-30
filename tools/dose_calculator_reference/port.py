"""Python port of `ExperimentalDoseCalculator` and `ExperimentalIobCobRisk` (ExperimentalTherapy.swift)."""
import math

PEN_STEP = 0.5
MAXIMUM_UNITS = 50.0
MEAL_TIME_TOLERANCE = 15 * 60
MAXIMUM_READING_AGE = 15 * 60


def finite(value):
    return value is not None and math.isfinite(value)


def positive(value):
    return finite(value) and value > 0


def tail_equivalent_carbs(protein, fat):
    units = (max(protein, 0) * 4 + max(fat, 0) * 9) / 100
    if units <= 0:
        return 0.0
    fraction = 0.30 if units < 1 else 0.42 if units < 2 else 0.55 if units < 4 else 0.65
    return min(max(units * 10 * fraction, 0), 80)


def units(dose_carbs, glucose, ratio, sensitivity, target, on_board):
    if not (positive(dose_carbs) and positive(ratio)):
        return None
    needed = 0.0
    if glucose is not None:
        if not (positive(glucose) and positive(sensitivity) and positive(target)):
            return None
        needed = max((glucose - target) / sensitivity, 0)
    on_board = on_board if positive(on_board) else 0.0
    credit = min(needed, on_board)
    return dose_carbs / ratio, max(needed - credit, 0), credit


def rounded_down(value, step):
    step = step if positive(step) else PEN_STEP
    return math.floor(value / step + 1e-4) * step


def advice(request, now):
    if request["external"]:
        return ("externalInsulin",)
    if not request["own_values"]:
        return ("needsOwnValues",)
    if abs(now - request["meal_date"]) > MEAL_TIME_TOLERANCE:
        return ("notNow",)
    if request["on_board"] is None:
        return ("noTreatments",)
    reading = request["reading"]
    if reading is not None:
        age = now - reading[0]
        if not (0 <= age <= MAXIMUM_READING_AGE and positive(reading[1])):
            reading = None
    if reading is not None and reading[1] < request["low"]:
        return ("low", reading[1])
    carbs = request["carbs"]
    if not positive(carbs):
        return ("noCarbs",)
    tail = tail_equivalent_carbs(request.get("protein") or 0, request.get("fat") or 0) if request["macros"] else 0.0
    glucose = reading[1] if reading else None
    result = units(carbs + tail, glucose, request["ratio"], request["sensitivity"], request["target"], request["on_board"])
    if result is None:
        return ("needsOwnValues",)
    food, correction, credit = result
    total = rounded_down(food + correction, request["step"])
    if not (math.isfinite(total) and total <= MAXIMUM_UNITS):
        return ("tooMuch",)
    return ("suggestion", food, correction, credit, total, glucose, request["on_board"])


def classify(iob, cob, ratio, sensitivity, glucose, low, very_low):
    """0 none, 1 borderline, 2 very low (IobCobRisk)."""
    if not (positive(iob) and positive(glucose)):
        return 0
    cob = cob if positive(cob) else 0.0
    ratio = ratio if positive(ratio) else 10.0
    sensitivity = sensitivity if positive(sensitivity) else 54.0
    low = low if positive(low) else 70.0
    very_low = min(very_low if positive(very_low) else 54.0, low)
    uncovered = max(0.0, iob - cob / ratio)
    if uncovered <= 0:
        return 0
    projected = glucose - uncovered * sensitivity
    if projected < very_low:
        return 2
    return 1 if projected < low else 0
