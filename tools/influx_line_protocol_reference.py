#!/usr/bin/env python3
"""Reference for the numbers in the InfluxDB tests of OutboundApiTests (xDrip/Managers/OutboundApi/OutboundApi.swift).

A line-by-line port of the pure InfluxDB rules: float formatting, the `glucose`, `meter` and `calibration`
lines of the xDrip+ InfluxDBUploader, the write URL, Basic authentication and the backfill batch planner.
Run it and copy the printed values into the tests; never guess them.

    python3 tools/influx_line_protocol_reference.py
"""
import base64
import math
import urllib.parse

MGDL_TO_MMOLL = 0.0555  # ConstantsBloodGlucose.mgDlToMmoll
SLACK = 10.0


def swift_round(x):
    """Swift's Double.rounded(): to nearest, ties away from zero."""
    return math.floor(x + 0.5) if x >= 0 else -math.floor(-x + 0.5)


def flt(value, decimals):
    if not math.isfinite(value):
        return None
    text = "%.*f" % (decimals, value)
    if "." in text:
        text = text.rstrip("0")
        if text.endswith("."):
            text += "0"
    return "0.0" if text == "-0.0" else text


def escaped(text):
    out = ""
    for ch in text:
        if ord(ch) < 0x20:
            out += "\\ "
        elif ch == "\\":
            out += "/"
        elif ch in ",= ":
            out += "\\" + ch
        else:
            out += ch
    return out


def quoted(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


KNOWN = {"DoubleUp", "SingleUp", "FortyFiveUp", "Flat", "FortyFiveDown", "SingleDown", "DoubleDown"}


def direction(trend):
    return trend if trend in KNOWN else "NONE"


def time_millis(seconds):
    return int(swift_round(seconds * 1000))


def glucose_line(mgdl, seconds, trend, slope, raw_scaled):
    if not math.isfinite(mgdl) or mgdl <= 0:
        return None
    mmol = flt(mgdl * MGDL_TO_MMOLL, 3)
    value = flt(mgdl, 2)
    fields = ["value_mmol=" + mmol, "value_mgdl=" + value, "direction=" + quoted(direction(trend))]
    if raw_scaled is not None:
        text = flt(raw_scaled, 1)
        fields += ["filtered=" + text, "unfiltered=" + text]
    fields += ["rssi=100i", "noise=1i"]
    if slope is not None:
        fields.append("delta=" + flt(slope * 5, 3))
    return "glucose " + ",".join(fields) + " " + str(time_millis(seconds))


def device_tag(name):
    name = name.strip()
    return "xDrip-" + (name if name else "iOS")


def meter_line(bg, seconds, device):
    if bg <= 0:
        return None
    return "meter,device=" + escaped(device_tag(device)) + ",type=mbg mbg=" + flt(bg, 2) + " " + str(time_millis(seconds))


def calibration_line(slope, intercept, seconds, device):
    if slope == 0:
        return None
    s = flt(1000 / slope, 6)
    i = flt(-(intercept * 1000) / slope, 6)
    return ("calibration,device=" + escaped(device_tag(device)) + ",type=cal slope=" + s + ",intercept=" + i
            + ",scale=1i " + str(time_millis(seconds)))


def write_url(base, database, policy):
    parts = urllib.parse.urlsplit(base.strip())
    path = parts.path
    while path.endswith("/"):
        path = path[:-1]
    if path.endswith("/write"):
        path = path[: -len("/write")]
    query = "db=" + urllib.parse.quote(database.strip(), safe="-._~")
    if policy.strip():
        query += "&rp=" + urllib.parse.quote(policy.strip(), safe="-._~")
    query += "&precision=ms"
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path + "/write", query, ""))


def basic(user, password):
    user = user.strip()
    if not user:
        return None
    return "Basic " + base64.b64encode((user + ":" + password).encode()).decode()


def select(newest, earlier, mode, low, high, interval, cursor, now, throttle=False):
    """newest/earlier items are (seconds, mgdl); returns the seconds of the readings written, oldest first."""
    out = []
    if cursor is not None:
        start = max(cursor, now - 24 * 3600)
        minutes = max(max(interval, 0), 5) if throttle else max(interval, 0)
        spacing = minutes * 60 - SLACK
        last = cursor
        seen = {time_millis(newest[0])}
        for sec, mgdl in sorted(earlier):
            rounded = int(swift_round(mgdl))
            if not (sec > start and sec < newest[0] and rounded > 0):
                continue
            if time_millis(sec) in seen:
                continue
            seen.add(time_millis(sec))
            lo, hi = min(max(low, 1), 600), min(max(high, 1), 600)
            ok = {"always": True, "at_or_below": rounded <= lo, "at_or_above": rounded >= hi,
                  "outside_range": rounded <= lo or rounded >= hi}[mode]
            if not ok:
                continue
            if minutes > 0 and sec - last < spacing:
                continue
            out.append(sec)
            last = sec
    out.append(newest[0])
    return out[-1500:]


if __name__ == "__main__":
    t0 = 1_800_000_000
    print("float", flt(123.4, 2), flt(5.0, 3), flt(-0.0004, 3), flt(0.0, 1), flt(6.85287, 3), flt(100000.0, 1))
    print("glucose full ", glucose_line(123.4, t0, "FortyFiveDown", -1.2345, 123000.0))
    print("glucose bare ", glucose_line(100.0, t0 + 60, "", None, None))
    print("glucose rising", glucose_line(180.55, t0 + 120.4, "SingleUp", 0.0, 181000.0))
    print("glucose zero ", glucose_line(0, t0, "Flat", 0.1, None))
    print("meter ", meter_line(105.0, t0 + 30, "xDrip4iOS"))
    print("meter spaces", meter_line(98.46, t0 + 30, "My phone,1=x"))
    print("meter none  ", meter_line(0, t0, ""))
    print("cal ", calibration_line(0.5, 12.0, t0 + 31, "xDrip4iOS"))
    print("cal neg ", calibration_line(0.8, -35.5, t0 + 31, ""))
    print("cal none ", calibration_line(0, 0, t0, "x"))
    print("url1", write_url("http://192.168.1.20:8086", "xdrip", ""))
    print("url2", write_url("https://example.com/influx/", " my db ", "autogen"))
    print("url3", write_url("https://example.com/influx/write", "x", "a b"))
    print("basic", basic("user", "p:ss"), basic("  ", "x"))
    newest = (t0 + 600, 120.0)
    earlier = [(t0 + 60 * k, 100.0 + k) for k in range(0, 11)]  # includes the cursor reading and the newest time
    print("select no cursor", select(newest, earlier, "always", 70, 180, 0, None, t0 + 610))
    print("select every   ", select(newest, earlier, "always", 70, 180, 0, t0 + 120, t0 + 610))
    print("select 5 min   ", select(newest, earlier, "always", 70, 180, 5, t0 + 120, t0 + 610))
    print("select throttle", select(newest, earlier, "always", 70, 180, 0, t0 + 120, t0 + 610, throttle=True))
    print("select high only", select(newest, [(t0 + 60 * k, 170.0 + k * 2) for k in range(0, 10)], "at_or_above", 70, 180, 0, t0 + 60, t0 + 610))
    print("select old cursor", select((t0 + 90000, 120.0), [(t0 + 3600, 110.0), (t0 + 4000, 111.0), (t0 + 80000, 112.0)], "always", 70, 180, 0, t0, t0 + 90010))
