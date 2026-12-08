#!/usr/bin/env python3
"""Reference for the numbers in NocturneTests (xDrip/Managers/Nocturne/Nocturne.swift).

A line-by-line port of the pure rules: instance address normalisation, time formats, sync identifiers, trend
names, the record bodies, canonical JSON and its hash, form encoding, the data window, the treatment planner,
the batch halving search and the device-flow poll loop. Run it and copy the printed values into the tests;
never guess them.

    python3 tools/nocturne_reference.py
"""
import datetime
import hashlib
import json
import math
import urllib.parse
import zoneinfo

APP = "xDrip4iOS"
DATA_SOURCE = "xdrip4ios"
SCOPE = "glucose.readwrite treatments.readwrite devices.readwrite"
BATCH = 1000


def swift_round(x):
    """Swift's Double.rounded(): to nearest, ties away from zero."""
    return math.floor(abs(x) + 0.5) * (1 if x >= 0 else -1)


def rounded(value, places):
    factor = 10.0 ** places
    return swift_round(value * factor) / factor


def number(value):
    """What JSONSerialization prints for a number: whole doubles without a fraction."""
    if isinstance(value, bool):
        return value
    if isinstance(value, float) and value == int(value) and abs(value) < 1e15:
        return int(value)
    return value


def canonical(record):
    """Keys sorted, no spaces, slashes unescaped (`[.sortedKeys, .withoutEscapingSlashes]`)."""
    def fix(x):
        if isinstance(x, dict):
            return {k: fix(v) for k, v in x.items()}
        if isinstance(x, list):
            return [fix(v) for v in x]
        return number(x)
    return json.dumps(fix(record), sort_keys=True, separators=(",", ":"), ensure_ascii=False)


# --- instance address -------------------------------------------------------------------------------------------

def extract_host(rest):
    if rest.startswith("["):
        close = rest.find("]")
        return rest[:close + 1] if close > 0 else rest
    for index, ch in enumerate(rest):
        if ch in ":/":
            return rest[:index]
    return rest


def is_local_host(host):
    host = host.lower()
    if host.startswith("["):
        return host.startswith(("[::1", "[fc", "[fd", "[fe80"))
    if host.startswith("172."):
        octets = host.split(".")
        if len(octets) > 1 and octets[1].isdigit() and 16 <= int(octets[1]) <= 31:
            return True
    return host in ("localhost", "127.0.0.1") or host.startswith(("192.168.", "10.")) or host.endswith(".local")


def base_url(typed):
    text = typed.strip()
    if not text:
        return None
    if "://" not in text:
        text = "https://" + text
    lowered = text.lower()
    if lowered.startswith("http://"):
        rest = text[7:]
        if not is_local_host(extract_host(rest)):
            text = "https://" + rest
    elif not lowered.startswith("https://"):
        return None
    while text.endswith("/"):
        text = text[:-1]
    parts = urllib.parse.urlsplit(text)
    if not parts.hostname or parts.query or parts.fragment:
        return None
    return text


# --- time -------------------------------------------------------------------------------------------------------

def utc(ts):
    total_ms = int(swift_round(ts * 1000))
    seconds, rest = divmod(total_ms, 1000)
    moment = datetime.datetime.fromtimestamp(seconds, datetime.timezone.utc)
    return moment.strftime("%Y-%m-%dT%H:%M:%S") + ".%03dZ" % rest


def offset_minutes(zone, ts):
    moment = datetime.datetime.fromtimestamp(ts, zoneinfo.ZoneInfo(zone))
    return int(moment.utcoffset().total_seconds() // 60)


def treatment_id(uri):
    return "xd-" + hashlib.sha256(("treatment|" + uri).encode()).digest()[:16].hex()


# --- records ----------------------------------------------------------------------------------------------------

def slope_name(slope_per_ms):
    per_minute = slope_per_ms * 60000
    if per_minute <= -3.5:
        return "DoubleDown"
    if per_minute <= -2:
        return "SingleDown"
    if per_minute <= -1:
        return "FortyFiveDown"
    if per_minute <= 1:
        return "Flat"
    if per_minute <= 2:
        return "FortyFiveUp"
    if per_minute <= 3.5:
        return "SingleUp"
    if per_minute <= 40:
        return "DoubleUp"
    return "NONE"


KNOWN = ["None", "DoubleUp", "SingleUp", "FortyFiveUp", "Flat", "FortyFiveDown", "SingleDown", "DoubleDown",
         "NotComputable", "RateOutOfRange"]


def direction(name):
    normalised = name.replace(" ", "").replace("_", "").lower()
    if normalised == "outofrange":
        return "RateOutOfRange"
    return next((k for k in KNOWN if k.lower() == normalised), None)


def header(ts, zone, device):
    record = {"timestamp": utc(ts), "utcOffset": offset_minutes(zone, ts), "app": APP, "dataSource": DATA_SOURCE}
    if device and device.strip():
        record["device"] = device.strip()[:256]
    return record


def sensor_glucose(sample, zone):
    if not (0 < sample["mgdl"] <= 10000) or not sample["id"]:
        return None
    record = header(sample["date"], zone, sample.get("device") or APP)
    record["mgdl"] = rounded(sample["mgdl"], 2)
    record["syncIdentifier"] = sample["id"]
    if sample["hidden"]:
        record["direction"] = "NotComputable"
    else:
        name = direction(slope_name(sample["slope"]))
        if name:
            record["direction"] = name
        record["trendRate"] = rounded(sample["slope"] * 60000, 2)
        record["delta"] = rounded(sample["slope"] * 5 * 60000, 2)
    if sample["raw"] > 0:
        raw = swift_round(sample["raw"] * 1000)
        record["filtered"] = raw
        record["unfiltered"] = raw
    return record


def calibration(sample, zone):
    if sample["slope"] == 0:
        return None
    record = header(sample["date"], zone, sample.get("device") or APP)
    record["slope"] = sample["slope"]
    record["intercept"] = sample["intercept"]
    return record


def macro(token, notes):
    low = notes.lower()
    at = low.find(token.lower())
    if at < 0:
        return 0.0
    digits = ""
    for ch in notes[at + len(token):]:
        if ch.isdigit() or ch in ".,":
            digits += ch
        else:
            break
    try:
        return float(digits.replace(",", "."))
    except ValueError:
        return 0.0


def treatment(sample, zone):
    if not sample["id"]:
        return None
    record = header(sample["date"], zone, APP)
    record["syncIdentifier"] = sample["id"]
    notes = (sample.get("notes") or "").strip()
    kind, value = sample["kind"], sample["value"]
    if kind == "bolus":
        if value <= 0:
            return None
        record["insulin"] = rounded(value, 3)
        record["kind"] = "Manual"
        if sample.get("notes") and "novorapid" in sample["notes"].lower():
            record["insulinType"] = sample["notes"].splitlines()[0].strip()[:128]
    elif kind == "carbs":
        if value <= 0:
            return None
        record["carbs"] = rounded(value, 3)
        protein, fat = macro("P:", notes), macro("F:", notes)
        if protein > 0:
            record["proteinGrams"] = rounded(protein, 3)
        if fat > 0:
            record["fatGrams"] = rounded(fat, 3)
    elif kind == "basalInjection":
        if value <= 0:
            return None
        record["units"] = rounded(value, 3)
        if notes:
            record["notes"] = notes[:4096]
    elif kind == "bgCheck":
        if not (0 < value <= 10000):
            return None
        record["glucose"] = rounded(value, 2)
        record["units"] = "MgDl"
        record["glucoseType"] = "Finger"
    elif kind == "note":
        if not notes:
            return None
        event = sample.get("eventType") or "Note"
        record["text"] = notes[:10000]
        record["eventType"] = event[:256]
        record["isAnnouncement"] = event == "Announcement"
    else:
        record["eventType"] = {"sensorStart": "SensorStart", "siteChange": "SiteChange",
                               "pumpBatteryChange": "PumpBatteryChange"}[kind]
        if notes:
            record["notes"] = notes[:10000]
    return record


def phone_status(percent, charging, ts, zone):
    record = header(ts, zone, APP)
    record["type"] = "phone"
    record["isCharging"] = charging
    if percent is not None:
        record["battery"] = min(max(percent, 0), 100)
    return record


def fingerprint(record):
    return hashlib.sha256(canonical(record).encode()).hexdigest()


def form_escape(text):
    return urllib.parse.quote(text, safe="-._~")


# --- window, planner, batches, poll loop ------------------------------------------------------------------------

DAY = 86400
MAX_LOOKBACK = 60 * DAY


def window_start(cursor, now, backfill_days, overlap):
    earliest = now - MAX_LOOKBACK
    if cursor is not None:
        return max(min(cursor, now) - overlap, earliest)
    return max(now - backfill_days * DAY, earliest)


def chunks(start, end, length=DAY):
    result, frm = [], start
    while frm < end:
        to = min(frm + length, end)
        result.append((frm, to))
        frm = to
    return result


def plan(current, ledger, window, active):
    """current: list of (id, kind, fingerprint); ledger: id -> (kind, fingerprint, date)."""
    upserts, deletions, kinds = [], [], {}
    for ident, kind, fp in current:
        kinds[ident] = kind
        if ident not in ledger:
            upserts.append(ident)
            continue
        entry = ledger[ident]
        if entry[0] != kind:
            deletions.append((ident, entry))
            upserts.append(ident)
        elif entry[1] != fp:
            upserts.append(ident)
    for ident, entry in ledger.items():
        if ident not in kinds and entry[2] >= window and entry[0] in active:
            deletions.append((ident, entry))
    deletions.sort(key=lambda d: (d[1][2], d[0]))
    return upserts, [d[0] for d in deletions]


def halving(count, bad, budget=40):
    """Sizes of the requests made while the single record `bad` is searched for, and what is accepted."""
    sizes, accepted = [], []
    state = {"budget": budget}

    def go(lo, hi):
        sizes.append(hi - lo)
        if lo <= bad < hi:
            if hi - lo == 1:
                return
            if state["budget"] <= 0:
                raise RuntimeError("budget")
            state["budget"] -= 1
            mid = (hi - lo) // 2
            go(lo, lo + mid)
            go(lo + mid, hi)
        else:
            accepted.append((lo, hi))
    go(0, count)
    return sizes, accepted


def poll_loop(results, expires_in, interval):
    """Sleeps made by the device-flow wait; the fake clock advances by each sleep."""
    clock, deadline, sleeps, step = 0, expires_in, [], iter(results)
    while clock < deadline:
        sleeps.append(interval)
        clock += interval
        result = next(step, "pending")
        if result == "success":
            return sleeps, "success"
        if result == "slowDown":
            interval += 5
        elif result in ("expired", "denied"):
            return sleeps, result
    return sleeps, "timedOut"


if __name__ == "__main__":
    print("== instance addresses")
    for typed in ["nocturne.example.com", " https://nocturne.example.com/ ", "http://nocturne.example.com/",
                  "http://192.168.1.5:1612", "http://172.20.0.1", "http://172.32.0.1", "http://[::1]:8080",
                  "http://[2001:db8::1]:8080", "http://localhost:1612/", "http://nas.local/nocturne/",
                  "https://example.com:8443/prefix//", "ftp://example.com", "", "   ", "https://", "https://example.com?x=1"]:
        print(repr(typed), "->", repr(base_url(typed)))

    print("== time")
    for ts, zone in [(1_700_000_000.5, "Europe/Berlin"), (1_720_000_000.25, "Europe/Berlin"),
                     (1_700_000_000, "America/New_York")]:
        print(ts, zone, utc(ts), offset_minutes(zone, ts))

    print("== treatment ids")
    uri = "x-coredata://11111111-2222-3333-4444-555555555555/TreatmentEntry/p42"
    print(treatment_id(uri))
    print(treatment_id(uri + "1"))

    print("== trend names (per minute -> direction)")
    for per_minute in [-4, -3.5, -2.5, -1.5, 0, 1, 1.5, 3, 5, 50]:
        print(per_minute, direction(slope_name(per_minute / 60000)))
    for name in ["NOT COMPUTABLE", "OUT OF RANGE", "NONE", "Flat", "garbage"]:
        print(repr(name), direction(name))

    zone = "Europe/Berlin"
    t = 1_700_000_000.5
    print("== records (Berlin)")
    reading = {"id": "r1", "date": t, "mgdl": 123.456, "slope": 1.5 / 60000, "hidden": False,
               "device": "Dexcom G6", "raw": 118.123}
    print(canonical(sensor_glucose(reading, zone)))
    hidden = dict(reading, id="r2", hidden=True, device=None, raw=0)
    print(canonical(sensor_glucose(hidden, zone)))
    print(sensor_glucose(dict(reading, mgdl=0), zone), sensor_glucose(dict(reading, mgdl=10000.5), zone))
    print(canonical(calibration({"date": t, "slope": 0.95, "intercept": -4.5, "device": None}, zone)))
    base = {"id": "xd-1", "date": t, "notes": None}
    cases = [
        dict(base, kind="bolus", value=2.5, notes="NovoRapid\nmeal"),
        dict(base, kind="bolus", value=2.5, notes="manual"),
        dict(base, kind="carbs", value=45, notes="P:20 F:15"),
        dict(base, kind="carbs", value=30),
        dict(base, kind="basalInjection", value=18, notes="Tresiba"),
        dict(base, kind="bgCheck", value=104.4),
        dict(base, kind="note", value=0, notes="Walked the dog"),
        dict(base, kind="note", value=0, notes="Pizza", eventType="Announcement"),
        dict(base, kind="sensorStart", value=0),
        dict(base, kind="siteChange", value=0, notes="left arm"),
        dict(base, kind="pumpBatteryChange", value=0),
        dict(base, kind="bolus", value=0),
        dict(base, kind="note", value=0, notes="  "),
    ]
    for case in cases:
        record = treatment(case, zone)
        print(case["kind"], repr(case.get("notes")), "->", canonical(record) if record else None)
    print(canonical(phone_status(87, True, t, zone)))
    print(canonical(phone_status(None, False, t, zone)))
    print(canonical(phone_status(250, False, t, zone)))

    print("== fingerprints")
    small = {"app": APP, "mgdl": 120.5, "n": 3, "path": "a/b"}
    print(canonical(small), fingerprint(small))
    print(canonical([small, {"z": 1}]))

    print("== form encoding")
    print(form_escape("a b&c=d/é~-._"))
    print("client_id=" + form_escape("cid-1") + "&scope=" + form_escape(SCOPE))
    print("grant_type=" + form_escape("urn:ietf:params:oauth:grant-type:device_code") + "&client_id=cid-1&device_code=dev%20code")

    print("== window")
    now = 1_800_000_000
    print(window_start(None, now, 14, 1200) - now, window_start(None, now, 30, 0) - now)
    print(window_start(now - 600, now, 14, 1200) - now, window_start(now - 600, now, 14, 3 * 3600) - now)
    print(window_start(now + 600, now, 14, 1200) - now, window_start(now - 100 * DAY, now, 14, 1200) - now)
    print([(a - now, b - now) for a, b in chunks(now - 2.5 * DAY, now)])

    print("== planner")
    kinds_all = {"bolus", "carbs", "bgCheck", "note"}
    win = now - 14 * DAY
    ledger = {
        "a": ("bolus", "fa", now - 100), "b": ("carbs", "fb", now - 200), "c": ("bolus", "fc", now - 300),
        "d": ("bgCheck", "fd", now - 400), "old": ("bolus", "fo", now - 20 * DAY), "e": ("note", "fe", now - 500),
    }
    current = [("a", "bolus", "fa"), ("b", "carbs", "CHANGED"), ("c", "carbs", "fc"), ("n", "bolus", "fn")]
    print(plan(current, ledger, win, kinds_all))
    print(plan(current, ledger, win, {"bolus", "carbs"}))

    print("== halving")
    for count, bad in [(8, 5), (1, 0), (5, 0), (2000, 1234)]:
        sizes, accepted = halving(count, bad)
        print(count, bad, sizes, len(sizes), accepted if count <= 8 else "")

    print("== poll loop")
    print(poll_loop(["pending", "slowDown", "pending", "success"], 300, 5))
    print(poll_loop([], 20, 5))
    print(poll_loop(["pending", "expired"], 300, 5))
    print(poll_loop(["denied"], 300, 5))
