#!/usr/bin/env python3
"""Reference for the numbers in VehicleModeTests (xDrip/Managers/VehicleMode/VehicleMode.swift).

A line-by-line port of the pure rules: the motion state machine (enter on automotive with at least medium confidence,
leave on walking / running / cycling, leave after the stationary hold), the raised low threshold (xDrip+
`vehicle_mode_adjust_mgdl` = 18 mg/dL), the repeat notice interval (xDrip+ 90 minutes), the 12 hour safety expiry and
the car audio route match. Run it and copy the printed values into the tests; never guess them.

    python3 tools/vehicle_mode_reference.py
"""

MINUTE = 60.0
HOUR = 3600.0

LOW_OFFSET_MG_DL = 18.0
STATIONARY_HOLD = 5 * MINUTE
MAXIMUM_DURATION = 12 * HOUR
REPEAT_INTERVAL = 90 * MINUTE

LOW, MEDIUM, HIGH = 0, 1, 2
UNKNOWN, STATIONARY, WALKING, RUNNING, CYCLING, AUTOMOTIVE = range(6)
KIND_NAMES = ["unknown", "stationary", "walking", "running", "cycling", "automotive"]

# AlertKind raw values that follow the raised limit: verylow 0, low 1, predictedLow 16
RAISED_KINDS = {0, 1, 16}


def next_motion_state(samples, was_active, now):
    """samples: list of (date, kind, confidence), oldest first. Returns True, False or None (no information)."""
    usable = [s for s in samples if s[1] != UNKNOWN and s[2] >= MEDIUM]
    if not usable:
        return None
    last = usable[0]
    for s in usable:
        if s[0] >= last[0]:
            last = s
    date, kind, _ = last
    if kind == AUTOMOTIVE:
        return True
    if not was_active:
        return False
    if kind in (WALKING, RUNNING, CYCLING):
        return False
    # stationary while driving: a red light or a traffic jam, until the hold has passed
    return (now - date) < STATIONARY_HOLD


def effective_low(kind, value, active, raise_low):
    if active and raise_low and kind in RAISED_KINDS:
        return value + LOW_OFFSET_MG_DL
    return value


def stationary_recheck_delay(samples, now):
    usable = [s for s in samples if s[1] != UNKNOWN and s[2] >= MEDIUM]
    if not usable:
        return None
    last = usable[0]
    for s in usable:
        if s[0] >= last[0]:
            last = s
    if last[1] != STATIONARY:
        return None
    return max(1.0, STATIONARY_HOLD - (now - last[0]) + 1)


def updated(snap, motion, audio, now):
    """snap: dict(motionActive, motionConfirmedAt, audioActive, activeSince, lastNoticeAt). Returns a new dict."""
    r = dict(snap)
    if motion is not None:
        r["motionActive"] = motion
        r["motionConfirmedAt"] = now if motion else None
    elif r["motionActive"]:
        confirmed = r["motionConfirmedAt"] if r["motionConfirmedAt"] is not None else now
        if now - confirmed >= MAXIMUM_DURATION:
            r["motionActive"] = False
            r["motionConfirmedAt"] = None
        elif r["motionConfirmedAt"] is None:
            r["motionConfirmedAt"] = now
    if audio is not None:
        r["audioActive"] = audio
    active = r["motionActive"] or r["audioActive"]
    was_active = snap["motionActive"] or snap["audioActive"]
    if active:
        if not was_active:
            r["activeSince"] = now
            r["lastNoticeAt"] = None
    else:
        r["activeSince"] = None
        r["lastNoticeAt"] = None
    return r


def should_repeat(last_notice, now):
    return last_notice is not None and (now - last_notice) > REPEAT_INTERVAL


def is_car_route(ports, learned):
    """ports: list of (is_car_audio, is_bluetooth, name)."""
    wanted = learned.strip().lower()
    for is_car, is_bluetooth, name in ports:
        if is_car:
            return True
        if is_bluetooth and wanted and name.strip().lower() == wanted:
            return True
    return False


def main():
    now = 1_800_000_000.0

    print("== motion state (now = %d) ==" % now)
    cases = [
        ("automotive medium, was off", [(now - 60, AUTOMOTIVE, MEDIUM)], False),
        ("automotive high, was off", [(now - 60, AUTOMOTIVE, HIGH)], False),
        ("automotive low, was off", [(now - 60, AUTOMOTIVE, LOW)], False),
        ("walking high, was on", [(now - 60, WALKING, HIGH)], True),
        ("running medium, was on", [(now - 60, RUNNING, MEDIUM)], True),
        ("cycling high, was on", [(now - 60, CYCLING, HIGH)], True),
        ("walking low, was on", [(now - 60, WALKING, LOW)], True),
        ("stationary 2 min ago, was on", [(now - 120, STATIONARY, HIGH)], True),
        ("stationary 299 s ago, was on", [(now - 299, STATIONARY, HIGH)], True),
        ("stationary 300 s ago, was on", [(now - 300, STATIONARY, HIGH)], True),
        ("stationary 10 min ago, was on", [(now - 600, STATIONARY, MEDIUM)], True),
        ("stationary 10 min ago, was off", [(now - 600, STATIONARY, MEDIUM)], False),
        ("unknown, was on", [(now - 60, UNKNOWN, HIGH)], True),
        ("empty, was on", [], True),
        ("automotive then walking, was off",
         [(now - 900, AUTOMOTIVE, HIGH), (now - 300, WALKING, HIGH)], False),
        ("walking then automotive, was off",
         [(now - 900, WALKING, HIGH), (now - 300, AUTOMOTIVE, MEDIUM)], False),
        ("automotive then stationary 3 min, was on",
         [(now - 1800, AUTOMOTIVE, HIGH), (now - 180, STATIONARY, HIGH)], True),
        ("automotive then low walking, was on",
         [(now - 1800, AUTOMOTIVE, HIGH), (now - 180, WALKING, LOW)], True),
        ("same instant: automotive after walking, was on",
         [(now - 60, WALKING, HIGH), (now - 60, AUTOMOTIVE, HIGH)], True),
    ]
    for name, samples, was_active in cases:
        print("%-52s -> %s" % (name, next_motion_state(samples, was_active, now)))

    print("\n== raised low limit ==")
    for kind, label in ((0, "verylow"), (1, "low"), (16, "predictedLow"), (2, "high"), (3, "veryhigh"), (7, "fastdrop")):
        print("%-13s 70 active+raise=%s  active only=%s  raise only=%s"
              % (label, effective_low(kind, 70.0, True, True), effective_low(kind, 70.0, True, False),
                 effective_low(kind, 70.0, False, True)))
    print("low 55 active+raise = %s" % effective_low(1, 55.0, True, True))
    print("low 3.9 mmol (70.2 mg/dL) + 18 = %.1f mg/dL = %.2f mmol/L" % (3.9 * 18.0182 + 18, (3.9 * 18.0182 + 18) / 18.0182))

    print("\n== stationary recheck delay ==")
    for name, samples in (
        ("stationary 2 min ago", [(now - 120, STATIONARY, HIGH)]),
        ("stationary 299 s ago", [(now - 299, STATIONARY, HIGH)]),
        ("stationary 400 s ago", [(now - 400, STATIONARY, MEDIUM)]),
        ("stationary low confidence", [(now - 120, STATIONARY, LOW)]),
        ("automotive", [(now - 120, AUTOMOTIVE, HIGH)]),
        ("stationary then automotive", [(now - 600, STATIONARY, HIGH), (now - 60, AUTOMOTIVE, HIGH)]),
        ("empty", []),
    ):
        print("%-28s -> %s" % (name, stationary_recheck_delay(samples, now)))

    print("\n== snapshot updates ==")
    off = dict(motionActive=False, motionConfirmedAt=None, audioActive=False, activeSince=None, lastNoticeAt=None)
    on = dict(motionActive=True, motionConfirmedAt=now - 3600, audioActive=False, activeSince=now - 3600, lastNoticeAt=now - 3000)
    audio_on = dict(motionActive=False, motionConfirmedAt=None, audioActive=True, activeSince=now - 600, lastNoticeAt=now - 600)
    for name, snap, motion, audio in (
        ("off + motion true", off, True, None),
        ("off + audio true", off, None, True),
        ("off + both nil", off, None, None),
        ("on + motion true (confirmed again)", on, True, None),
        ("on + motion false", on, False, None),
        ("on + nil (still fresh)", on, None, None),
        ("audio on + motion false", audio_on, False, None),
        ("audio on + audio false", audio_on, None, False),
        ("on + motion true + audio true", on, True, True),
    ):
        print("%-36s -> %s" % (name, sorted(updated(snap, motion, audio, now).items())))
    stale = dict(on, motionConfirmedAt=now - 12 * HOUR, activeSince=now - 13 * HOUR)
    print("stale 12 h + nil                     -> %s" % sorted(updated(stale, None, None, now).items()))
    almost = dict(on, motionConfirmedAt=now - (12 * HOUR - 60))
    print("11 h 59 min + nil                    -> %s" % sorted(updated(almost, None, None, now).items()))
    unset = dict(on, motionConfirmedAt=None)
    print("confirmed time missing + nil         -> %s" % sorted(updated(unset, None, None, now).items()))
    audio_keeps = dict(on, motionConfirmedAt=now - 12 * HOUR, audioActive=True)
    print("stale motion, audio on + nil         -> %s" % sorted(updated(audio_keeps, None, None, now).items()))

    print("\n== repeat ==")
    for minutes in (30, 89, 90, 91, 200):
        print("repeat after %3d min: %s" % (minutes, should_repeat(now - minutes * MINUTE, now)))
    print("repeat with no earlier notice: %s" % should_repeat(None, now))

    print("\n== car audio route ==")
    print("CarPlay port:                 %s" % is_car_route([(True, False, "CarPlay")], ""))
    print("learned name, bluetooth:      %s" % is_car_route([(False, True, "My Car")], "my car"))
    print("learned name with spaces:     %s" % is_car_route([(False, True, "My Car")], "  MY CAR "))
    print("other bluetooth device:       %s" % is_car_route([(False, True, "AirPods")], "My Car"))
    print("same name, built-in speaker:  %s" % is_car_route([(False, False, "My Car")], "My Car"))
    print("nothing learned, bluetooth:   %s" % is_car_route([(False, True, "My Car")], ""))
    print("two outputs, second matches:  %s" % is_car_route([(False, False, "Speaker"), (False, True, "My Car")], "My Car"))


if __name__ == "__main__":
    main()
