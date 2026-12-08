#!/usr/bin/env python3
"""Reference numbers for the Bluetooth pen tests (InPen and Pendiq).

Independent Python port of xDrip+'s `insulin/inpen` and `insulin/pendiq` packages
(NightscoutFoundation/xDrip, GPL-3.0, see THIRD_PARTY_NOTICES.md), written from the Java
sources, not from the Swift code. The expected values in `BluetoothPenTests` (in
`xDrip Tests/ExperimentalFeaturesTests.swift`) were printed by this script:

    python3 tools/ble_pen_reference.py

Needs the `cryptography` package (AES). Every input below is a made-up value, every output is
computed. Java quirks that are kept on purpose are marked "(Java)".
"""

import struct
import sys

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

# ---------------------------------------------------------------------------------------------
# InPen
# ---------------------------------------------------------------------------------------------

HEADER_MAGIC = 2299122346905637072  # BaseTx.HEADER_MAGIC
COUNTER_START = 0
COUNTER_ID = 195850905
MULTIPLIER = 2.0


def s8(value):
    value &= 0xFF
    return value - 256 if value >= 128 else value


def crc16_msb(data, crc=0xFFFF, polynomial=0x8005, length=None):
    """SkeletonCRC16.crc16Msb."""
    length = len(data) if length is None else length
    for p in range(length):
        crc ^= data[p] << 8
        for _ in range(8):
            crc = (((crc << 1) & 0xFFFF) ^ polynomial) if crc & 0x8000 else ((crc << 1) & 0xFFFF)
    return crc


def inpen_challenge(flag_bytes):
    """ChalTx: 16 bytes, little endian buffer. `flag_bytes` are the four scan record bytes 10..13."""
    opcode = 0x99
    param = [opcode, 0, 0, opcode]
    param[0:3] = flag_bytes[1:4]  # System.arraycopy(param, 1, bytes, 0, 3)
    # ByteBuffer.wrap(bytes).getInt() is big endian, then put into the little endian buffer.
    big = struct.unpack(">i", bytes(param))[0]
    out = struct.pack("<q", HEADER_MAGIC)
    out += struct.pack("<i", COUNTER_START + (-COUNTER_ID))
    out += struct.pack("<i", big)
    return out


def inpen_format(data):
    """BaseTx.format: the first 0x0D bytes are xored with ~position."""
    return bytes(((b ^ (~p)) & 0xFF) if p < 0x0D else b for p, b in enumerate(data))


def inpen_prepare(data, key_bytes):
    """BaseTx.prepare: xor with the repeated bytes."""
    return bytes(b ^ key_bytes[p % len(key_bytes)] for p, b in enumerate(data))


def inpen_bond(units, flag_bytes, random16):
    """BondTx: AES/CBC/NoPadding, key = format(ChalTx), IV = the 16 random bytes, plaintext = random xor units."""
    key = inpen_format(inpen_challenge(flag_bytes))
    parameter = bytes([int(units * MULTIPLIER) & 0xFF])
    plain = inpen_prepare(random16, parameter)
    encryptor = Cipher(algorithms.AES(key), modes.CBC(random16)).encryptor()
    return encryptor.update(plain) + encryptor.finalize()


def inpen_record(index, flags, seconds, half_units, temperature, battery, twentieths, duration_units):
    """Builds a 16 byte record, big endian (RecordRx has no byte order set, so Java's default), CRC appended."""
    body = struct.pack(">HBihbbBH", index, flags, seconds, half_units, temperature, battery, twentieths, duration_units)
    return body + struct.pack(">H", crc16_msb(body + b"\x00\x00", length=14))


def inpen_parse_record(raw):
    index, flags, seconds, half_units, temperature, battery, twentieths, duration, checksum = struct.unpack(">HBihbbBHH", raw)
    return {
        "index": index,
        "flags": flags,
        "timestamp_ms": seconds * 1000 + twentieths * 50,
        "units": half_units / 2,
        "temperature": temperature,
        "battery": battery,
        "duration_ms": duration * 50,
        "checksum": checksum,
        "checksum_valid": crc16_msb(raw, length=14) == checksum,
    }


def inpen_range(cursor, last_index, max_backlog=80):
    """InPenService.getRecords(): the first index to ask for and the last (inclusive), or None.

    A cursor past the pen's own counter means the pen was reset (a fork addition: xDrip+ would stop with
    "first index is greater than last index" for ever), so the read starts again from the first record.
    Returns (range or None, counter_reset)."""
    reset = cursor > last_index
    start = 0 if reset else cursor
    first = start + 1 if start > 0 else 1
    if first > last_index:
        return None, reset
    if last_index - first > max_backlog:
        first = last_index - max_backlog
    return (first, last_index), reset


# ---------------------------------------------------------------------------------------------
# Pendiq
# ---------------------------------------------------------------------------------------------

START, END, LAST, MORE, ESCAPE = 0x02, 0x03, 0x04, 0x05, 0x06
CONTROL_SHIFT = 5
COMMAND_PACKET, PROGRESS_PACKET, REPORT_PACKET, RESULT_PACKET = 1, 2, 3, 4
REQUEST_RESULT, DONT_REQUEST_RESULT = 1, 2
OPCODE_SET_INJECT, OPCODE_GET_STATUS, OPCODE_GET_INJECTION_STATUS = 5, 12, 13
OPCODE_GET_INSULIN_LOG, OPCODE_SET_TIME_ALT = 15, 14
MTU = 20
SEGMENT = MTU - 3


def crc16_ccitt(data, skip_last, skip_first):
    """CRC16ccitt.crc16ccitt(bytes, skip_last_bytes, skip_first, 0): polynomial 0x1021, initial 0, bit by bit,
    returned little endian."""
    crc = 0
    processed = 0
    to_process = len(data) - skip_last
    for byte in data:
        processed += 1
        if processed > to_process:
            break
        if skip_first:
            skip_first = False
            continue
        for i in range(8):
            bit = ((byte >> (7 - i)) & 1) == 1
            c15 = ((crc >> 15) & 1) == 1
            crc <<= 1
            if c15 ^ bit:
                crc ^= 0x1021
    crc &= 0xFFFF
    return bytes([crc & 0xFF, (crc >> 8) & 0xFF])


def pendiq_message(counter, payload):
    """BaseMessage.init + payload + appendFooter: START, int32 length-2, int16 counter, command packet, payload, crc, END."""
    total = len(payload) + 8 + 3
    data = bytearray()
    data.append(START)
    data += struct.pack("<i", total - 2)
    data += struct.pack("<h", counter)
    data.append(COMMAND_PACKET)
    data += payload
    data += b"\x00\x00\x00"  # footer, filled below
    data[-3:-1] = crc16_ccitt(bytes(data), 3, True)
    data[-1] = END
    return bytes(data)


def escape(source):
    out = bytearray([source[0]])
    for b in source[1:-1]:
        if 1 < b < 7:
            out += bytes([ESCAPE, b + CONTROL_SHIFT])
        else:
            out.append(b)
    out.append(source[-1])
    return bytes(out)


def unescape(source):
    out = bytearray()
    i = 0
    while i < len(source):
        if source[i] == ESCAPE:
            i += 1
            out.append((source[i] - CONTROL_SHIFT) & 0xFF)
        else:
            out.append(source[i])
        i += 1
    return bytes(out)


def fragments(escaped):
    whole = (len(escaped) - 2) // SEGMENT
    last_bytes = (len(escaped) - 2) % SEGMENT
    out = []
    idx = 1
    for n in range(1, whole + 1):
        packet = bytearray([START]) + escaped[idx:idx + SEGMENT]
        packet.append(LAST if last_bytes == 0 and n == whole else MORE)
        packet.append(END)
        out.append(bytes(packet))
        idx += SEGMENT
    if last_bytes != 0:
        packet = bytearray([START]) + escaped[idx:idx + last_bytes]
        packet.append(LAST)
        packet.append(END)
        out.append(bytes(packet))
    return out


def pendiq_status_request(counter):
    return pendiq_message(counter, bytes([REQUEST_RESULT, OPCODE_GET_STATUS]))


def pendiq_log_request(counter):
    return pendiq_message(counter, bytes([REQUEST_RESULT, OPCODE_GET_INSULIN_LOG]) + struct.pack("<i", 0))


def pendiq_set_inject(counter, units):
    return pendiq_message(counter, bytes([DONT_REQUEST_RESULT, OPCODE_SET_INJECT, 0]) + struct.pack("<h", int(units * 100)))


def pendiq_set_time(counter, now_seconds, tz_raw_offset_seconds, tz_byte):
    return pendiq_message(counter, bytes([DONT_REQUEST_RESULT, OPCODE_SET_TIME_ALT])
                          + struct.pack("<i", now_seconds + tz_raw_offset_seconds) + bytes([tz_byte]))


def pendiq_reply(body_without_length_and_crc):
    """A device reply: int32 length (including the crc), the body, crc16 (init 0, over everything before it)."""
    length = 4 + len(body_without_length_and_crc) + 2
    packet = struct.pack("<i", length) + body_without_length_and_crc
    return packet + crc16_ccitt(packet + b"\x00\x00", 2, False)


def pendiq_wire(reply):
    """The reply as the pen sends it: escaped between START and END, cut into 20 byte notifications."""
    framed = bytes([START]) + reply + bytes([END])
    return fragments(escape(framed))


def pendiq_status_reply(counter, pin, last_date, last_amount, remaining):
    body = struct.pack("<h", counter) + bytes([RESULT_PACKET, 1, 1])  # sequence, result packet, OK, status classifier
    body += bytes([1, 0]) + pin.encode("ascii") + bytes([1, 1, 3, 1]) + b"en"
    body += struct.pack("<i", last_date) + struct.pack("<h", int(last_amount * 100)) + struct.pack("<h", 0)
    body += bytes([2]) + struct.pack("<h", int(remaining * 100)) + bytes([1, 0, 0]) + struct.pack("<hhh", 0, 0, 0)
    return pendiq_reply(body)


def pendiq_log_reply(counter, pen_local_seconds, insulin, adjustment, kind):
    body = struct.pack("<h", counter) + bytes([RESULT_PACKET, 1, 4])  # sequence, result packet, OK, insulin classifier
    body += struct.pack("<i", pen_local_seconds) + bytes([0, 0])
    body += struct.pack("<h", int(round(insulin * 100))) + struct.pack("<h", int(round(adjustment * 100))) + bytes([kind])
    return pendiq_reply(body)


def hexs(data):
    return data.hex().upper()


def main():
    print("== InPen ==")
    flag_bytes = bytes([0xA1, 0x7B, 0x3C, 0x5D])
    chal = inpen_challenge(flag_bytes)
    key = inpen_format(chal)
    random16 = bytes(range(0x10, 0x20))
    print("flag bytes      ", hexs(flag_bytes))
    print("challenge       ", hexs(chal))
    print("key             ", hexs(key))
    for units in (2.0, 1.5, 3.0):
        print("bond %.1f U      " % units, hexs(inpen_bond(units, flag_bytes, random16)))
    ecb = Cipher(algorithms.AES(key), modes.ECB()).encryptor()
    print("AES-ECB(key, 04*16) ", hexs(ecb.update(bytes([4] * 16)) + ecb.finalize()), "(equals the 2.0 U bond packet for any IV)")
    print("bond other IV   ", hexs(inpen_bond(2.0, flag_bytes, bytes(range(0xF0, 0x100)))))

    print("-- records (index, flags, seconds, half units, temperature, battery, twentieths, duration/50ms)")
    records = [
        (1201, 0, 3_990_000, 4, 21, 87, 0, 36),      # 2.0 U
        (1202, 0, 3_990_030, 5, 21, 87, 10, 40),     # 2.5 U, 500 ms into the second
        (1203, 0, 3_993_600, 60, -3, 86, 19, 12),    # 30 U, below zero degrees
        (1204, 2, 3_993_700, -6, 20, 86, 0, 0),      # rewind of 3 U
    ]
    for rec in records:
        raw = inpen_record(*rec)
        print(rec, hexs(raw))
        print("   ", inpen_parse_record(raw))
    bad = bytearray(inpen_record(*records[0]))
    bad[14] ^= 0x01
    print("corrupted checksum", hexs(bytes(bad)), inpen_parse_record(bytes(bad))["checksum_valid"])

    print("-- time: pen time 4_000_000 s at sample time 1_800_000_000_000 ms")
    pen_time = 4_000_000
    sample_ms = 1_800_000_000_000
    pen_epoch = sample_ms - pen_time * 1000
    print("pen time bytes  ", hexs(struct.pack("<I", pen_time)), "epoch ms", pen_epoch)
    for rec in records[:3]:
        print("  index", rec[0], "real ms", pen_epoch + inpen_parse_record(inpen_record(*rec))["timestamp_ms"])
    print("first valid sample time ms", 1462628838000)

    print("-- advertisement rebuilt from the dictionary CoreBluetooth gives (flags, short service list BFD0, name InPen)")
    advert = bytes([0x02, 0x01, 0x06]) + bytes([0x03, 0x03, 0xD0, 0xBF]) + bytes([1 + 5, 0x09]) + b"InPen"
    print("record           ", hexs(advert), "flag bytes", hexs(advert[10:14]))
    print("-- ranges (cursor, pen index) -> range")
    for cursor, last in ((0, 5), (5, 5), (4, 5), (0, 200), (1000, 1100), (1000, 1041), (120, 100)):
        print((cursor, last), inpen_range(cursor, last))

    print("\n== Pendiq ==")
    print("service id       0783B03E-8535-B5A0-7140-A304D2495CB7 (Java pads the 7 digit group with a zero)")
    status = pendiq_status_request(7)
    print("status request   ", hexs(status))
    print("  escaped        ", hexs(escape(status)))
    print("  fragments      ", [hexs(f) for f in fragments(escape(status))])
    log = pendiq_log_request(8)
    print("log request      ", hexs(log))
    print("  fragments      ", [hexs(f) for f in fragments(escape(log))])
    inject = pendiq_set_inject(9, 4.5)
    print("set inject 4.5 U ", hexs(inject))
    print("  fragments      ", [hexs(f) for f in fragments(escape(inject))])
    set_time = pendiq_set_time(10, 1_800_000_000, 7200, 1)
    print("set time         ", hexs(set_time))
    print("  fragments      ", [hexs(f) for f in fragments(escape(set_time))])
    for raw, dst in ((3600, 1), (14400, 0)):
        other = pendiq_set_time(10, 1_800_000_000, raw, dst)
        print("set time raw %5d dst %d" % (raw, dst), hexs(other), [hexs(f) for f in fragments(escape(other))])
    # A counter whose bytes need escaping (2..6).
    esc = pendiq_status_request(0x0302)
    print("status counter 0x0302", hexs(esc), "escaped", hexs(escape(esc)))
    print("  fragments      ", [hexs(f) for f in fragments(escape(esc))])

    print("-- replies")
    status_reply = pendiq_status_reply(7, "0000", 1_799_990_000, 4.5, 123.25)
    print("status reply     ", hexs(status_reply), len(status_reply))
    print("  wire           ", [hexs(f) for f in pendiq_wire(status_reply)])
    log_reply = pendiq_log_reply(8, 1_799_999_000 + 7200, 4.5, 0.5, 2)
    print("log reply        ", hexs(log_reply), len(log_reply))
    print("  wire           ", [hexs(f) for f in pendiq_wire(log_reply)])
    # a log reply with a time that needs escaping
    log_reply2 = pendiq_log_reply(0x0305, 0x03040506, 2.0, 0.0, 1)
    print("log reply (escape)", hexs(log_reply2))
    print("  wire           ", [hexs(f) for f in pendiq_wire(log_reply2)])
    bad_log = bytearray(log_reply)
    bad_log[-1] ^= 0x01
    print("log reply bad crc", hexs(bytes(bad_log)))
    print("  wire           ", [hexs(f) for f in pendiq_wire(bytes(bad_log))])
    err = pendiq_reply(struct.pack("<h", 9) + bytes([PROGRESS_PACKET, NOT_OK := 2, 3]))
    print("error reply (crc, code 3)", hexs(err))
    print("progress reply   ", hexs(pendiq_reply(struct.pack("<h", 9) + bytes([PROGRESS_PACKET, 1, 0]))))
    print("crc16ccitt('123456789', 0, False) =", hexs(crc16_ccitt(b"123456789", 0, False)), "(XMODEM check value 31C3 little endian = C331)")


if __name__ == "__main__":
    sys.exit(main())
