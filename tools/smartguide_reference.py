#!/usr/bin/env python3
"""Reference port of the Accu-Chek SmartGuide ("GluPro") protocol maths, used to make the expected values of
`xDrip Tests/SmartGuideProtocolTests.swift` and `SmartGuideSessionTests.swift`.

Sources (GPL-3.0): xDrip+ `libglupro` (`CRC.java`, `Packet.java`, `Status.java`, `GluProBle.java`) and
`cgm/glupro` (`GluProBackFill.java`), and the Nordic Android-BLE-Library 2.6.1 `ble-common` parsers that
xDrip+ uses (`ContinuousGlucoseMeasurementDataCallback`, `CGMStatusDataCallback`, `CGMSessionStartTimeDataCallback`,
`CGMSessionRunTimeDataCallback`, `CGMSpecificOpsControlPointData(Callback)`, `RecordAccessControlPoint*`, `Data` SFLOAT).

Run `python3 -I tools/smartguide_reference.py` to print every vector that the Swift tests pin; the script also
asserts the published CRC check value, so a wrong port stops here.
"""
import math
import struct


# --- CRC-16/MCRF4XX (poly 0x1021 reflected = 0x8408, init 0xFFFF, no final xor) ---------------------------------
def crc16_mcrf4xx(data):
    crc = 0xFFFF
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0x8408 if crc & 1 else crc >> 1
    return crc & 0xFFFF


def append_crc(data):
    crc = crc16_mcrf4xx(data)
    return list(data) + [crc & 0xFF, (crc >> 8) & 0xFF]


assert crc16_mcrf4xx(b"123456789") == 0x6F91  # catalogued check value of CRC-16/MCRF4XX


# --- SFLOAT (IEEE 11073 16 bit) as Nordic Data.getFloatValue reads it, and the integer case of the writer -----------
def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def sfloat_decode(b0, b1):
    if b1 == 0x07 and b0 == 0xFE:
        return math.inf
    if (b1 == 0x07 and b0 == 0xFF) or (b1 == 0x08 and b0 == 0x00) or (b1 == 0x08 and b0 == 0x01):
        return math.nan
    if b1 == 0x08 and b0 == 0x02:
        return -math.inf
    mantissa = b0 + ((b1 & 0x0F) << 8)
    if mantissa & 0x800:
        mantissa -= 0x1000
    exponent = b1 >> 4
    if exponent & 0x8:
        exponent -= 0x10
    return f32(mantissa * math.pow(10, exponent))


def sfloat_encode_integer(v):
    assert 0 <= v <= 0x07FD
    return [v & 0xFF, (v >> 8) & 0x0F]


# --- CGM Measurement (one notification may hold several records) -----------------------------------------------------
def parse_measurement(raw):
    """Returns (records, problem) where problem is None, 'invalid' or 'crc'. A record is a dict."""
    records = []
    if len(raw) < 1:
        return records, "invalid"
    offset = 0
    while offset < len(raw):
        size = raw[offset]
        if size < 6 or offset + size > len(raw):
            return records, "invalid"
        flags = raw[offset + 1]
        trend_present = flags & 0x01 != 0
        quality_present = flags & 0x02 != 0
        first_present = flags & 0x20 != 0   # Nordic's "warning" octet
        second_present = flags & 0x40 != 0  # "cal/temp" octet
        third_present = flags & 0x80 != 0   # "status" octet
        data_size = 6 + (2 if trend_present else 0) + (2 if quality_present else 0) + sum(1 for p in (first_present, second_present, third_present) if p)
        if size != data_size and size != data_size + 2:
            return records, "invalid"
        crc_present = size == data_size + 2
        if crc_present:
            expected = raw[offset + data_size] | (raw[offset + data_size + 1] << 8)
            if expected != crc16_mcrf4xx(bytes(raw[offset:offset + data_size])):
                return records, "crc"
        p = offset + 2
        glucose = sfloat_decode(raw[p], raw[p + 1])
        p += 2
        time_offset = raw[p] | (raw[p + 1] << 8)
        p += 2
        first = second = third = 0
        if first_present:
            first = raw[p]; p += 1
        if second_present:
            second = raw[p]; p += 1
        if third_present:
            third = raw[p]; p += 1
        trend = quality = None
        if trend_present:
            trend = sfloat_decode(raw[p], raw[p + 1]); p += 2
        if quality_present:
            quality = sfloat_decode(raw[p], raw[p + 1]); p += 2
        records.append(dict(glucose=glucose, time_offset=time_offset, trend=trend, quality=quality,
                            octets=(first, second, third) if (first_present or second_present or third_present) else None,
                            secured=crc_present))
        offset += size
    return records, None


def build_measurement(glucose_bytes, time_offset, first=None, second=None, third=None, trend=None, quality=None, crc=False):
    flags = 0
    body = list(glucose_bytes) + [time_offset & 0xFF, time_offset >> 8]
    if trend is not None:
        flags |= 0x01
    if quality is not None:
        flags |= 0x02
    if first is not None:
        flags |= 0x20
        body.append(first)
    if second is not None:
        flags |= 0x40
        body.append(second)
    if third is not None:
        flags |= 0x80
        body.append(third)
    if trend is not None:
        body += list(trend)
    if quality is not None:
        body += list(quality)
    size = 2 + len(body) + (2 if crc else 0)
    packet = [size, flags] + body
    return append_crc(packet) if crc else packet


# --- CGM Status read (2AA9), session start time (2AAA), run time (2AAB) -----------------------------------------------
def parse_status(raw):
    if len(raw) not in (5, 7):
        return None
    if len(raw) == 7 and (raw[5] | (raw[6] << 8)) != crc16_mcrf4xx(bytes(raw[:5])):
        return None
    return dict(time_offset=raw[0] | (raw[1] << 8), octets=(raw[2], raw[3], raw[4]), secured=len(raw) == 7)


def days_from_civil(y, m, d):
    y -= m <= 2
    era = (y if y >= 0 else y - 399) // 400
    yoe = y - era * 400
    doy = (153 * (m + (-3 if m > 2 else 9)) + 2) // 5 + d - 1
    doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def civil_from_days(z):
    z += 719468
    era = (z if z >= 0 else z - 146096) // 146097
    doe = z - era * 146097
    yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    mp = (5 * doy + 2) // 153
    d = doy - (153 * mp + 2) // 5 + 1
    m = mp + (3 if mp < 10 else -9)
    return y + (m <= 2), m, d


def parse_session_start(raw):
    """Unix seconds of the session start, or None. The zone is applied correctly (15 minute units + DST code)."""
    if len(raw) not in (9, 11):
        return None
    if len(raw) == 11 and (raw[9] | (raw[10] << 8)) != crc16_mcrf4xx(bytes(raw[:9])):
        return None
    year = raw[0] | (raw[1] << 8)
    month, day, hour, minute, second = raw[2:7]
    tz = raw[7] - 256 if raw[7] > 127 else raw[7]
    dst = raw[8]
    if year == 0 or not 1 <= month <= 12 or not 1 <= day <= 31 or hour > 23 or minute > 59 or second > 59:
        return None
    if dst not in (0, 2, 4, 8, 255):
        return None
    if tz < -48 or tz > 56:
        return None
    dst_minutes = 0 if dst == 255 else dst * 15
    local = days_from_civil(year, month, day) * 86400 + hour * 3600 + minute * 60 + second
    return local - (tz * 15 + dst_minutes) * 60


def build_session_start(unix_seconds):
    days, rem = divmod(unix_seconds, 86400)
    y, m, d = civil_from_days(days)
    packet = [y & 0xFF, (y >> 8) & 0xFF, m, d, rem // 3600, (rem % 3600) // 60, rem % 60, 0, 0]
    return append_crc(packet)


def parse_run_time(raw):
    if len(raw) not in (2, 4):
        return None
    if len(raw) == 4 and (raw[2] | (raw[3] << 8)) != crc16_mcrf4xx(bytes(raw[:2])):
        return None
    return raw[0] | (raw[1] << 8)


# --- record access control point ---------------------------------------------------------------------------------------
def racp_range(start, end):
    return [0x01, 0x04, 0x01, start & 0xFF, (start >> 8) & 0xFF, end & 0xFF, (end >> 8) & 0xFF]


def racp_from(position):
    return [0x01, 0x03, 0x01, position & 0xFF, (position >> 8) & 0xFF]


RACP_LAST = [0x01, 0x06]


def parse_racp(raw):
    if len(raw) < 3 or raw[0] not in (5, 6) or raw[1] != 0:
        return None
    if raw[0] == 5:
        if len(raw) - 2 == 1:
            return ("count", raw[2])
        if len(raw) - 2 == 2:
            return ("count", raw[2] | (raw[3] << 8))
        if len(raw) - 2 == 4:
            return ("count", raw[2] | (raw[3] << 8) | (raw[4] << 16) | (raw[5] << 24))
        return None
    if len(raw) != 4:
        return None
    return ("success" if raw[3] == 1 else "noRecords" if raw[3] == 6 else "error", raw[2], raw[3])


# --- CGM specific ops control point (always with the E2E CRC, as xDrip+ does) -------------------------------------------
def ops_get_interval():
    return append_crc([0x02])


def ops_set_interval(minutes):
    return append_crc([0x01, minutes])


def ops_calibration(glucose, calibration_time, next_time, type_and_location=0x11):
    body = [0x04] + sfloat_encode_integer(glucose) + [calibration_time & 0xFF, calibration_time >> 8, type_and_location,
                                                       next_time & 0xFF, next_time >> 8, 0, 0, 0]
    return append_crc(body)


def parse_ops(raw):
    if len(raw) < 2:
        return None
    sizes = {3: 1, 6: 10, 9: 2, 12: 2, 15: 2, 18: 2, 21: 2, 24: 2, 28: 2}
    if raw[0] not in sizes:
        return None
    operand = sizes[raw[0]]
    if len(raw) != 1 + operand and len(raw) != 1 + operand + 2:
        return None
    crc_present = len(raw) == 1 + operand + 2
    if crc_present and (raw[1 + operand] | (raw[2 + operand] << 8)) != crc16_mcrf4xx(bytes(raw[:1 + operand])):
        return None
    if raw[0] == 3:
        return ("interval", raw[1])
    if raw[0] == 28:
        return ("completed" if raw[2] == 1 else "error", raw[1], raw[2])
    return ("other", raw[0])


# --- backfill planner (xDrip+ GluProBackFill on a ledger of received offsets) ------------------------------------------
def backfill_plan(received, now_offset, period, window=480):
    """The newest reading may be up to two periods old before it counts as a gap (a reading is only pushed when the link is up);
    between two readings a gap is more than one period plus a minute."""
    tolerance = period + 1
    head_tolerance = 2 * period + 1
    window_start = max(0, now_offset - window)
    newer = now_offset
    allowed = head_tolerance
    for offset in sorted((o for o in set(received) if window_start <= o <= now_offset), reverse=True):
        if newer - offset > allowed:
            return max(0, offset - 5), now_offset_cap(newer + 5, now_offset)
        newer = offset
        allowed = tolerance
    if newer - window_start > allowed:
        return max(0, window_start - 5), now_offset_cap(newer + 5, now_offset)
    return None


def now_offset_cap(value, now_offset):
    return min(value, now_offset + 5)


def show(name, value):
    if isinstance(value, list):
        value = " ".join("%02X" % b for b in value)
    print("%-34s %s" % (name, value))


if __name__ == "__main__":
    show("crc of [02]", "%04X" % crc16_mcrf4xx(bytes([0x02])))
    show("get interval", ops_get_interval())
    show("set interval 5", ops_set_interval(5))
    show("calibration 120 @10 next 730", ops_calibration(120, 10, 730))
    show("calibration 120 xdrip+ byte", ops_calibration(120, 10, 730, 0x01))
    show("calibration 400 @65535 next 0", ops_calibration(400, 65535, 0))
    show("racp range 100..220", racp_range(100, 220))
    show("racp from 300", racp_from(300))
    show("racp last", RACP_LAST)
    show("session start 2026-12-08 11:02:19Z", build_session_start(days_from_civil(2026, 12, 8) * 86400 + 11 * 3600 + 2 * 60 + 19))
    sf = lambda v: sfloat_encode_integer(v)
    m1 = build_measurement(sf(120), 1000)
    show("measurement 120 @1000 plain", m1)
    show("  parsed", parse_measurement(m1))
    m2 = build_measurement(sf(95), 1005, first=0x02, second=0x04, third=0x40, trend=[0xFE, 0xF0], quality=[0x64, 0x00], crc=True)
    show("measurement full + crc", m2)
    show("  parsed", parse_measurement(m2))
    two = build_measurement(sf(100), 990) + build_measurement(sf(104), 995, third=0x01, crc=True)
    show("two records", two)
    show("  parsed", parse_measurement(two))
    bad_crc = list(m2); bad_crc[-1] ^= 0xFF
    show("crc error", parse_measurement(bad_crc))
    show("truncated", parse_measurement(m1[:-1]))
    show("low (-inf)", parse_measurement(build_measurement([0x02, 0x08], 12)))
    show("nan", parse_measurement(build_measurement([0xFF, 0x07], 12)))
    show("+inf", parse_measurement(build_measurement([0xFE, 0x07], 12)))
    show("sfloat F1 FF (-15 * 10^-1)", sfloat_decode(0xF1, 0xFF))
    show("sfloat 63 F4 (1123 * 10^-1)", sfloat_decode(0x63, 0xF4))
    show("status 5 bytes", parse_status([0xE8, 0x03, 0x00, 0x02, 0x00]))
    st7 = append_crc([0x2C, 0x01, 0x00, 0x00, 0x08])
    show("status 7 bytes", st7)
    show("  parsed", parse_status(st7))
    show("run time 336 h", append_crc([0x50, 0x01]))
    show("  parsed", parse_run_time(append_crc([0x50, 0x01])))
    ss = build_session_start(days_from_civil(2026, 12, 1) * 86400 + 8 * 3600)
    show("session start 2026-12-01 08:00Z", ss)
    show("  parsed", parse_session_start(ss))
    local = [0xEA, 0x07, 12, 1, 10, 0, 0, 8, 0]  # 2026-12-01 10:00, UTC+2 (8 * 15 min), no dst
    show("session start local +2h", parse_session_start(local))
    show("racp response success for range", parse_racp([0x06, 0x00, 0x01, 0x01]))
    show("racp no records", parse_racp([0x06, 0x00, 0x01, 0x06]))
    show("racp count 300", parse_racp([0x05, 0x00, 0x2C, 0x01]))
    show("ops interval response 5", parse_ops(append_crc([0x03, 0x05])))
    show("ops response completed", parse_ops(append_crc([0x1C, 0x04, 0x01])))
    show("ops response error", parse_ops(append_crc([0x1C, 0x04, 0x05])))
    # planner cases
    full = list(range(0, 1001, 5))
    show("plan: no gap", backfill_plan(full, 1000, 5))
    gap = [o for o in full if not 400 <= o <= 600]
    show("plan: gap 400..600 hole", backfill_plan(gap, 1000, 5))
    show("plan: newest 30 min old", backfill_plan([o for o in full if o <= 970] , 1000, 5))
    show("plan: empty ledger at 1000", backfill_plan([], 1000, 5))
    show("plan: empty ledger at 100", backfill_plan([], 100, 5))
    show("plan: leading gap only", backfill_plan([o for o in full if o >= 700], 1000, 5))
    show("plan: 1 minute period no gap", backfill_plan(list(range(500, 1001)), 1000, 1))
    show("plan: newest 10 min old (period 5)", backfill_plan([o for o in full if o <= 990], 1000, 5))
    show("plan: newest 15 min old (period 5)", backfill_plan([o for o in full if o <= 985], 1000, 5))
    show("plan: newest 15 min old, young sensor", backfill_plan([o for o in range(0, 90, 5)], 100, 5))
    show("plan: hole 700..800 between two readings", backfill_plan([o for o in full if not 700 <= o <= 800], 1000, 5))
    show("calibration 120 @590 next 1310", ops_calibration(120, 590, 1310))
    show("calibration 40 @1 next 721", ops_calibration(40, 1, 721))
    show("session start bad month", parse_session_start([0xEA, 0x07, 13, 1, 10, 0, 0, 0, 0]))
    show("session start bad hour", parse_session_start([0xEA, 0x07, 12, 1, 24, 0, 0, 0, 0]))
    show("session start bad dst", parse_session_start([0xEA, 0x07, 12, 1, 10, 0, 0, 0, 3]))
    show("session start tz -2h (-8)", parse_session_start([0xEA, 0x07, 12, 1, 6, 0, 0, 0xF8, 0]))
    show("session start dst +1h (code 4)", parse_session_start([0xEA, 0x07, 12, 1, 9, 0, 0, 0, 4]))
