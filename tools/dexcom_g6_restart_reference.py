#!/usr/bin/env python3
"""Python port of the Dexcom G6 preemptive session restart arithmetic.

The numbers in DexcomG6PreemptiveRestartTests (xDrip Tests/CGMG5SensorSessionDetectionTests.swift) come from here:
the frame layout of DexcomSessionStartTxMessage / DexcomSessionStopTxMessage, the CRC-16/XMODEM of NSData+CRC.swift,
the clock fields of DexcomTransmitterTimeRxMessage and the constants of DexcomG6PreemptiveRestart. The constants and the
command order are xDrip+'s (Ob1G5StateMachine.restartSensorWithTimeTravel, TransmitterTimeRxMessage, FirmwareCapability).
Run it to print every expected value.
"""
import struct

DAY = 86400
STANDARD_REWIND = 2 * 3600 - 10 * 60        # xDrip+: HOUR_IN_MS * 2 - MINUTE_IN_MS * 10
EXTENDED_REWIND = 3 * DAY + 2 * 3600        # xDrip+: DAY_IN_MS * 3 + HOUR_IN_MS * 2
RESTART_AFTER = 9 * DAY                     # xDrip+: restartDaysThreshold for a G6
IGNORE_FROM = 30 * DAY                      # xDrip+: Constants.MONTH_IN_MS


def crc16_xmodem(data: bytes) -> int:
    crc = 0
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def with_crc(data: bytes) -> bytes:
    return data + struct.pack('<H', crc16_xmodem(data))


def u32(value: int) -> bytes:
    return struct.pack('<I', value & 0xFFFFFFFF)


def start_message(start_unix: int, transmitter_time: int) -> bytes:
    return with_crc(bytes([0x26]) + u32(transmitter_time) + u32(start_unix))


def stop_message(stop_unix: int, transmitter_start_unix: int) -> bytes:
    return with_crc(bytes([0x28]) + u32(stop_unix - transmitter_start_unix))


def is_due(duration: int) -> bool:
    return RESTART_AFTER < duration < IGNORE_FROM


if __name__ == '__main__':
    assert with_crc(bytes([0x24])).hex() == '24e664'   # the well known Dexcom transmitter time request
    now = 1_800_000_000
    transmitter_start = now - 40 * DAY
    transmitter_time = now - transmitter_start
    when = now - STANDARD_REWIND
    start_tt = when + 1 - transmitter_start
    print('standard rewind', STANDARD_REWIND, 'extended rewind', EXTENDED_REWIND)
    print('requested start standard', when, 'extended', now - EXTENDED_REWIND)
    print('transmitter time at now', transmitter_time, 'start transmitter time', start_tt)
    print('start message', start_message(when, start_tt).hex())
    print('stop message', stop_message(when, transmitter_start).hex())
    for duration in (RESTART_AFTER - 1, RESTART_AFTER, RESTART_AFTER + 1, IGNORE_FROM - 1, IGNORE_FROM):
        print('duration', duration, 'counter', transmitter_time - duration, 'due', is_due(duration))
    print('duration after the restart', transmitter_time - start_tt)
