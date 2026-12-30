"""Expected texts of AppExitDiagnosticsTests: a Python port of TroubleshootingRunText and TroubleshootingExitCounts."""
import math


def duration(seconds):
    if seconds < 60:
        return "less than a minute"
    minutes = math.floor(seconds / 60 + 0.5)  # Swift rounds halves away from zero
    if minutes < 60:
        return f"about {minutes} min"
    hours, rest = divmod(minutes, 60)
    return f"about {hours} h" if rest == 0 else f"about {hours} h {rest} min"


REASONS = [("memoryLimit", "over the app memory limit"), ("memoryPressure", "iOS freeing memory"),
           ("watchdog", "not responding"), ("cpuLimit", "too much CPU in the background"),
           ("lockedFile", "holding a file lock while suspended"), ("backgroundTaskTimeout", "a background task ran too long"),
           ("crash", "crash"), ("abnormal", "another abnormal exit")]


def summary(counts):
    return ", ".join(f"{counts[key]} × {label}" for key, label in REASONS if counts.get(key))


def times(count):
    return "1 time" if count == 1 else f"{count} times"


def previous_run(cause, since, gap):
    ago = f"{since}, {duration(gap)} before this start."
    if cause == "phoneRestarted":
        return f"The phone restarted. Last activity: {ago}"
    if cause == "appUpdated":
        return f"The app was updated. Last activity: {ago}"
    return ("The app ended without being closed: iOS may have stopped it (for example to free memory), it may have "
            f"crashed, or it was swiped away. Last activity: {ago}")


def exits(counts, start, end):
    total = sum(counts.get(key, 0) for key, _ in REASONS)
    return f"iOS report, {start} to {end}: the app was ended {times(total)}: {summary(counts)}."


def hangs(count, longest, start, end):
    what = f"for {longest:.1f} s" if count == 1 else f"the longest for {longest:.1f} s"
    return f"iOS report, {start} to {end}: the app froze {times(count)}, {what}."


if __name__ == "__main__":
    for seconds in [59.9, 60, 90, 3570, 3630, 16020]:
        print(seconds, "->", duration(seconds))
    counts = {"memoryLimit": 1, "memoryPressure": 2, "watchdog": 1, "crash": 1}
    print(sum(counts.values()), summary(counts))
    print(previous_run("unexplained", "02:13:05", 16020))
    print(previous_run("phoneRestarted", "02:13:05", 90))
    print(previous_run("appUpdated", "02:13:05", 30))
    print(exits({"memoryPressure": 1}, "A", "B"))
    print(exits({"memoryPressure": 2, "watchdog": 1}, "A", "B"))
    print(hangs(1, 2.96, "A", "B"))
    print(hangs(2, 4.24, "A", "B"))
