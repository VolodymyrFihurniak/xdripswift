#!/usr/bin/env python3
"""Python port of the pure parts of the alarm escalation (AlertKind.swift `AlarmEscalationPolicy`,
`AlarmEscalationLocation`, `AlarmEscalationMessage`), written from the xDrip+ Java original
(`eassist/AlertTracker.java`, `EmergencyAssist.java`, `GetLocation.java`) and used to produce the
expected values of `AlarmEscalationTests` in `xDrip Tests/OutboundApiTests.swift`.

Run it to print every value the tests pin:  python3 tools/alarm_escalation_reference.py
"""
import math

VERYLOW, LOW, HIGH, VERYHIGH = 0, 1, 2, 3          # AlertKind raw values
GROUP = {VERYLOW: "low", LOW: "low", HIGH: "high", VERYHIGH: "high"}
MIN_INTERVAL = 3 * 3600                             # xDrip+ MIN_MESSAGE_FREQUENCY
RETRY = 5 * 60
MARGIN = 9.0                                        # AlertKind.episodeResolvedMarginMgDl


def clamp(v, lo, hi):
    return min(max(v, lo), hi)


def minutes_for(settings, reason):
    if reason == "lowest":
        return clamp(settings["lowestMinutes"], 5, 360)
    if reason == "low":
        return clamp(settings["lowMinutes"], 5, 360)
    return clamp(settings["highMinutes"], 5, 720)


def due(state, settings, now):
    if not settings["enabled"]:
        return None
    candidates = [("lowest", [VERYLOW], "low"), ("low", [VERYLOW, LOW], "low"), ("high", [HIGH, VERYHIGH], "high")]
    for reason, kinds, group in candidates:
        if not settings[reason + "Enabled"]:
            continue
        starts = [state["episodes"][k]["startedAt"] for k in kinds if k in state["episodes"]]
        if not starts:
            continue
        started = min(starts)
        if now - started < minutes_for(settings, reason) * 60:
            continue
        sent = state["lastSentAt"].get(group)
        if sent is not None and now - sent < MIN_INTERVAL:
            continue
        attempt = state["lastAttemptAt"].get(group)
        if attempt is not None and now - attempt < RETRY:
            continue
        return reason, started
    return None


def resolved(kind, value, threshold):
    if not value > 0:
        return None
    if kind in (LOW, VERYLOW):
        return value >= threshold + MARGIN
    if kind in (HIGH, VERYHIGH):
        return value <= threshold - MARGIN
    return None


def reconcile(episodes, value, thresholds):
    return {k: e for k, e in episodes.items()
            if k in thresholds and resolved(k, value, thresholds[k]) is not True}


def map_url(lat, lon):
    return "https://maps.google.com/?q=%.6f,%.6f" % (lat, lon)


def gps_text(lat, lon, accuracy):
    text = "GPS: %.6f,%.6f" % (lat, lon)
    if accuracy is not None and accuracy >= 0:
        text += " (+/- %d" % math.floor(accuracy + 0.5) + "m)"
    return text


def address_line(sub, thoroughfare, locality):
    clean = lambda t: (t or "").strip() or None
    street = " ".join(x for x in (clean(sub), clean(thoroughfare)) if x)
    parts = [p for p in (street or None, clean(locality)) if p]
    return ", ".join(parts) if parts else None


def glucose_summary(mgdl, mmol, arrow, age_seconds, reading_clock):
    value = ("%.1f" % mmol + " mmol/L") if mmol is not None else ("%d" % math.floor(mgdl + 0.5) + " mg/dL")
    inner = value + ((" " + arrow) if arrow else "")
    if age_seconds > 600:
        inner += " at " + reading_clock
    return "(glucose " + inner + ")"


def compose(reason_text, near_text, map_link, location_age, location_clock, glucose, app):
    parts = [reason_text]
    if near_text is not None:
        near = "near " + near_text
        if location_age > 600:
            near += " (location of " + location_clock + ")"
        parts += [near, map_link]
    if glucose:
        parts.append(glucose)
    parts.append("automatic message from " + app)
    return " ".join(parts).strip()


if __name__ == "__main__":
    t0 = 1_800_000_000
    base = {"enabled": True, "lowestEnabled": True, "lowEnabled": True, "highEnabled": True,
            "lowestMinutes": 60, "lowMinutes": 60, "highMinutes": 240}
    ep = lambda *kinds: {k: {"startedAt": t0} for k in kinds}
    state = lambda episodes, sent=None, attempt=None: {"episodes": episodes, "lastSentAt": sent or {}, "lastAttemptAt": attempt or {}}

    print("low 59:59 ->", due(state(ep(LOW)), base, t0 + 3599))
    print("low 60:00 ->", due(state(ep(LOW)), base, t0 + 3600))
    s2 = dict(base, lowMinutes=30)
    print("verylow +30min, low 30 / lowest 60 ->", due(state(ep(VERYLOW)), s2, t0 + 1800))
    print("verylow +60min, low 30 / lowest 60 ->", due(state(ep(VERYLOW)), s2, t0 + 3600))
    print("verylow +60min, lowest off ->", due(state(ep(VERYLOW)), dict(base, lowestEnabled=False), t0 + 3600))
    print("high +239:59 ->", due(state(ep(HIGH)), base, t0 + 14399))
    print("high +240:00 ->", due(state(ep(VERYHIGH)), base, t0 + 14400))
    print("master off ->", due(state(ep(LOW)), dict(base, enabled=False), t0 + 7200))
    now = t0 + 20000
    print("low sent 10799 s ago ->", due(state(ep(LOW), sent={"low": now - 10799}), base, now))
    print("low sent 10800 s ago ->", due(state(ep(LOW), sent={"low": now - 10800}), base, now))
    print("high episode, low sent 100 s ago ->", due(state(ep(HIGH), sent={"low": now - 100}), base, now))
    print("low attempt 299 s ago ->", due(state(ep(LOW), attempt={"low": now - 299}), base, now))
    print("low attempt 300 s ago ->", due(state(ep(LOW), attempt={"low": now - 300}), base, now))
    print("clamp: low 1 ->", minutes_for(dict(base, lowMinutes=1), "low"), " low 9999 ->", minutes_for(dict(base, lowMinutes=9999), "low"),
          " high 9999 ->", minutes_for(dict(base, highMinutes=9999), "high"))

    thresholds = {LOW: 70.0, VERYLOW: 55.0, HIGH: 180.0, VERYHIGH: 250.0}
    for kind, value in ((LOW, 78.9), (LOW, 79.0), (HIGH, 171.1), (HIGH, 171.0), (VERYLOW, 63.9), (VERYLOW, 64.0)):
        left = reconcile(ep(kind), value, thresholds)
        print("reconcile kind", kind, "value", value, "-> episode", "kept" if kind in left else "closed")
    print("reconcile, alarm off (no threshold) ->", "kept" if LOW in reconcile(ep(LOW), 60.0, {HIGH: 180.0}) else "closed")

    print(map_url(50.4501, 30.5234))
    print(gps_text(50.4501, 30.5234, 19.6))
    print(gps_text(50.4501, 30.5234, None))
    print(address_line("5", "Main Street", "Springfield"), "|", address_line(None, "Main Street", None), "|", address_line("", " ", ""))
    print(glucose_summary(54.4, None, "↓", 120, "14:05"))
    print(glucose_summary(54.4, None, "↓", 601, "14:05"))
    print(glucose_summary(None, 3.0155, "", 0, "14:05"))
    reason = "Anna did not acknowledge a low glucose alert for 1 hour"
    print(compose(reason, "5 Main Street, Springfield", map_url(50.4501, 30.5234), 60, "14:05", glucose_summary(54.4, None, "↓", 0, ""), "xDrip4iOS"))
    print(compose(reason, gps_text(50.4501, 30.5234, 19.6), map_url(50.4501, 30.5234), 601, "14:05", "", "xDrip4iOS"))
    print(compose(reason, None, "", 0, "", "", "xDrip4iOS"))
