#!/usr/bin/env python3
"""Reference for `Libre2SensorIdentity.storedPeripheralBelongsToAnotherSensor` (CGMLibre2Transmitter.swift).

Python port of the Swift rule, used to get the expected values of `Libre2SensorIdentityTests` from a real computation instead of guessing them.
The names are the ones in the owner's trace of 10 Dec 2026: the sensor that ended on 9 Dec advertised `E0315D31863B`, its replacement `E0315D7E3586`.

Run: python3 tools/libre2_sensor_identity_reference.py
"""


def belongs_to_another_sensor(stored, scanned, uses_mac_as_name):
    """Swift: caseInsensitiveCompare for a MAC-named (7F) sensor, last nine characters upper-cased for "ABBOTT" + serial."""
    if not stored or not scanned:
        return False
    if uses_mac_as_name:
        return stored.casefold() != scanned.casefold()
    return stored[-9:].upper() != scanned[-9:].upper()


CASES = [
    # (name of the test, stored, scanned, uses_mac_as_name)
    ("replaced 7F sensor", "E0315D31863B", "E0315D7E3586", True),
    ("same 7F sensor", "E0315D7E3586", "E0315D7E3586", True),
    ("same 7F sensor, other case", "e0315d7e3586", "E0315D7E3586", True),
    ("legacy first serial character differs", "ABBOTT3AB1234567", "ABBOTT0AB1234567", False),
    ("legacy serial differs", "ABBOTT3AB1234567", "ABBOTT3AB7654321", False),
    ("legacy other case", "abbott3ab1234567", "ABBOTT3AB1234567", False),
    ("legacy entry, 7F sensor scanned", "ABBOTT3AB1234567", "E0315D7E3586", True),
    ("7F entry, legacy sensor scanned", "E0315D7E3586", "ABBOTT3AB1234567", False),
    ("no stored name", None, "E0315D7E3586", True),
    ("empty stored name", "", "E0315D7E3586", True),
    ("no scanned name", "E0315D7E3586", None, True),
    ("empty scanned name", "E0315D7E3586", "", False),
]

if __name__ == "__main__":
    for title, stored, scanned, mac in CASES:
        print(f"{title:42s} stored={stored!r:20} scanned={scanned!r:20} mac={mac!s:5} -> {belongs_to_another_sensor(stored, scanned, mac)}")
