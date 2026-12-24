#!/usr/bin/env python3
"""Python port of the pure parts of the alarms that ring through Silent mode (AlertKind.swift `SystemAlarmPolicy`),
used to produce the expected values of `SystemAlarmPolicyTests` in `xDrip Tests/MissedReadingSnoozeTests.swift`.

Run it to print every value the tests pin:  python3 tools/system_alarm_reference.py
"""

DEFAULT_SNOOZE = 60  # ConstantsDefaultAlertTypeSettings.snoozePeriod


def sound_file_name(name):
    """AlarmKit is asked for the app's .caf files only, else the system alarm sound."""
    return name if name is not None and name.endswith(".caf") else None


def keeps_planned_alarm(planned, wanted):
    difference = wanted - planned
    return 0 <= difference < 60


def snooze_minutes_after_stop(urgent_low, type_snooze):
    if urgent_low:
        return min(type_snooze, 15) if type_snooze > 0 else 15
    return max(type_snooze, 5)


if __name__ == "__main__":
    for name in [None, "", "xdripalert.aif", "Alarm_Buzzer.caf"]:
        print("sound", repr(name), "->", repr(sound_file_name(name)))
    for difference in [-1, 0, 59, 60, 61]:
        print("keeps a planned alarm when wanted", difference, "s later ->", keeps_planned_alarm(1000, 1000 + difference))
    for urgent_low in [True, False]:
        for type_snooze in [0, 3, 10, DEFAULT_SNOOZE]:
            print("urgent low" if urgent_low else "missed readings", "type snooze", type_snooze,
                  "-> minutes", snooze_minutes_after_stop(urgent_low, type_snooze))
