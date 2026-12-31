#!/usr/bin/env python3
"""Runs the response parsing of Glucy's (JugglucoNG) "API source" follower on the JVM and prints the vectors used by
`JsonFollowerTests` at the end of `xDrip Tests/FollowerSettingsTests.swift`, as Swift literals.

    git clone --filter=blob:none https://github.com/ctqvva/Glucy.git /tmp/refs/Glucy
    python3 -I tools/json_follower_reference/run.py /tmp/refs/Glucy > /tmp/json-follower-vectors.txt

The parsing functions of `ApiGlucoseSourceManager.kt`, its `Reading` class, `ApiIobSnapshot.kt` and
`normalizeUrl` are read with `git show` (default ref: origin/HEAD) and copied unchanged into a scratch Gradle
project (JDK 21, Kotlin 2.4.10, org.json 20260814 like Glucy's own unit tests, needs Maven Central). The only
edit is `System.currentTimeMillis()` -> a fixed `nowMillis`, so the future-timestamp limit does not move.

The app itself runs on Android's org.json, which differs from the Maven library for some malformed input (it
trims spaces around numbers in strings, for one), so the cases avoid that input.
"""
import json
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

SOURCES = "Common/src/main/java/tk/glucodata/drivers/"
MANAGER = SOURCES + "api/ApiGlucoseSourceManager.kt"
IOB = SOURCES + "api/ApiIobSnapshot.kt"
REGISTRY = SOURCES + "api/ApiGlucoseSourceRegistry.kt"
BRIDGE = SOURCES + "VirtualGlucoseSensorBridge.kt"
FUNCTIONS = [
    "parseOutboundJson", "parseMessageText", "jsonArrayObjects", "parseJsonReading", "parseGlucoWatchText",
    "extractMessageTexts", "collectJsonMessages", "parseGlucoWatchMessage", "parseJsonRawMgdl",
    "inferCompactGlucoseMgdl", "noteIobSnapshot", "firstFinite", "firstFiniteAny", "firstFiniteField", "firstLong",
    "normalizeTimestamp", "isPlausibleTimestamp", "logRejectedTimestamp",
]
NOW = 1_796_731_200_000
T = 1_796_727_600_000  # NOW - 1 h
S = T // 1000


def j(value):
    return json.dumps(value, separators=(",", ":"))


def cases():
    reading = lambda **kw: j(dict(timestamp=T, **kw))
    outbound = [
        ("webhookBody", j({"schema": "xdrip.outbound.glucose.v1", "type": "glucose", "timestamp": T,
                           "glucose_mgdl": 142, "rate_mgdl_per_min": -0.5, "iob": 1.25, "cob": 12})),
        ("nightscoutEntries", j([{"sgv": 120, "date": T, "direction": "Flat"},
                                 {"sgv": 118, "date": T - 300000}])),
        ("readingsInMmol", j({"readings": [{"mmol": 6.1, "timestamp": S},
                                           {"glucose_mmol": 5.5, "mills": T - 300000}]})),
        ("calibratedWins", reading(glucose_mgdl=100, calibrated_glucose_mgdl=110)),
        ("autoValueKeepsThePrimary", reading(glucose_mgdl=100, auto_mgdl=95, calibrated_mgdl=110)),
        ("calibratedInMmol", reading(glucose_mgdl=100, calibrated_mmol=6)),
        ("numbersAsStrings", j({"timestamp": str(T), "sgv": "133"})),
        ("firstPositiveKey", reading(glucose_mgdl=0, sgv=115, mgdl=120)),
        ("zeroMgdlFallsToMmol", reading(mgdl=0, mmol=5)),
        ("unusableValues", j([{"timestamp": T, "sgv": 0}, {"timestamp": T - 1000, "sgv": -5},
                              {"timestamp": T - 2000}, {"timestamp": T - 3000, "sgv": True},
                              {"timestamp": T - 4000, "sgv": "high"}, {"sgv": 90}, 7, None])),
        ("timestampUnits", j([{"timestamp": S - 600, "sgv": 101}, {"timestamp": (T - 500000) * 10, "sgv": 102},
                              {"timestamp": (T - 400000) * 1000 + 999, "sgv": 103},
                              {"timestamp": (T - 300000) * 1000000 + 999999, "sgv": 104},
                              {"datetime": T - 200000, "sgv": 105},
                              {"timestamp": 0, "date": T - 100000, "sgv": 106},
                              {"timestamp": 1.0 * (T - 50000) + 0.9, "sgv": 107}])),
        ("rejectedTimestamps", j([{"timestamp": (T - 500000) * 10 + 3, "sgv": 1}, {"timestamp": 12345678901, "sgv": 2},
                                  {"timestamp": 900000000, "sgv": 3}, {"timestamp": NOW + 600001, "sgv": 4},
                                  {"timestamp": "2026-12-08T10:00:00Z", "sgv": 5},
                                  {"timestamp": NOW + 600000, "sgv": 6}])),
        ("duplicatesKeepTheFirst", j([{"timestamp": T, "sgv": 100}, {"timestamp": T, "sgv": 200},
                                      {"timestamp": T - 60000, "sgv": 90}])),
        ("entriesWithoutReadings", j({"entries": []})),
        ("entriesWrapper", j({"entries": [{"sgv": 111, "date": T}]})),
        ("readingsNotAnArray", j({"readings": 5, "timestamp": T, "sgv": 99})),
        ("journalSnapshot", j({"timestamp": T, "glucose_mgdl": 142, "iob": 9, "cob": 1,
                               "journal": {"timestamp": T, "journal_iob": 1.85, "iob": 1.1, "eiob": 1.2,
                                           "cob": "24"}})),
        ("newestSnapshotOfAnArray", j([{"timestamp": T - 300000, "sgv": 1, "iob": 3},
                                       {"timestamp": T, "sgv": 2, "iob": 2}, {"timestamp": T, "sgv": 3, "iob": 4}])),
        ("cobOnly", reading(sgv=100, journal_cob=8)),
        ("snapshotWithoutValues", reading(sgv=100, iob="x", cob=None)),
        ("journalWithoutValuesFallsBack", reading(sgv=100, iob=3, journal={"timestamp": T})),
        ("notJson", "not json"),
        ("emptyBody", "  "),
    ]
    text = [
        ("textLines", f"TS:{T}|GV:6.2|IOB:0.5|COB:10\nTS:{T - 300000}|MGDL:130|RT:0.1\nnothing here"),
        ("textSeconds", f"TS:{S}|glucose_mgdl:99|MGDL:99"),
        ("textKeyOrder", f"ts : {T} | mgdl : 131 | GV:5\nTIMESTAMP:{T - 60000}|GLUCOSE_MGDL:132|MGDL:1"),
        ("textUnusable", f"TS:{T}|GV:0|MMOL:6\nTS:{T}.0|MGDL:100\nMGDL:100\nTS:{T}|MGDL:high"),
        ("textInJson", j({"ok": True, "result": [{"message": {"text": f"TS:{T}|MGDL:99"}},
                                                 {"body": j({"timestamp": T - 300000, "sgv": 101})},
                                                 {"text": "hello"}]})),
        ("textObjectBody", j([{"body": {"timestamp": T - 300000, "sgv": 101, "iob": 4}},
                              {"message": {"timestamp": T - 300000, "sgv": 77}}])),
        ("textBrokenJson", "[1,\nTS:%d|MGDL:105" % T),
        ("textNone", "hello"),
    ]
    return ([(name, "outbound_json", body) for name, body in outbound]
            + [(name, "gluco_watch_text", body) for name, body in text])


URLS = ["", "   ", "example.com/api", " HTTP://x.local:8080/a?b=1 ", "https://x/y", "ftp://x", "192.168.1.2:1337"]


def git_show(clone, ref, path):
    return subprocess.run(["git", "-C", clone, "show", f"{ref}:{path}"], check=True, capture_output=True,
                          text=True, timeout=300).stdout


def extract(source, header):
    """The member starting at the line matching `header`, to its closing brace or, for `= ...` bodies, the blank line."""
    lines = source.splitlines()
    start = next(i for i, line in enumerate(lines) if re.match(header, line))
    indent = len(lines[start]) - len(lines[start].lstrip())
    end = start
    while not (lines[end].rstrip().endswith("{") or lines[end].rstrip().endswith("=")):
        end += 1
    if lines[end].rstrip().endswith("{"):
        while lines[end] != " " * indent + "}":
            end += 1
    else:
        while end + 1 < len(lines) and lines[end + 1].strip():
            end += 1
    return "\n".join(lines[start:end + 1])


def main():
    clone = sys.argv[1]
    ref = sys.argv[2] if len(sys.argv) > 2 else "origin/HEAD"
    manager = git_show(clone, ref, MANAGER)
    functions = "\n\n".join(extract(manager, rf"    private fun {name}\(") for name in FUNCTIONS)
    functions = functions.replace("System.currentTimeMillis()", "nowMillis")
    reading = extract(git_show(clone, ref, BRIDGE), r"    data class Reading\(")
    normalize = extract(git_show(clone, ref, REGISTRY), r"    fun normalizeUrl\(")

    scratch = pathlib.Path(tempfile.mkdtemp(prefix="json-follower-"))
    (scratch / "src/main/kotlin/ref").mkdir(parents=True)
    (scratch / "settings.gradle.kts").write_text(
        'pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }\n'
        'dependencyResolutionManagement { repositories { mavenCentral() } }\nrootProject.name = "jref"\n')
    (scratch / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\n'
        'kotlin { jvmToolchain(21) }\ndependencies { implementation("org.json:json:20260814") }\n'
        'application { mainClass.set("ref.HarnessKt") }\n')
    harness = (pathlib.Path(__file__).parent / "Harness.kt").read_text()
    harness = harness.replace("//@@READING@@", reading).replace("//@@NORMALIZE_URL@@", normalize)
    (scratch / "src/main/kotlin/ref/Harness.kt").write_text(harness.replace("//@@FUNCTIONS@@", functions))
    (scratch / "src/main/kotlin/ref/ApiIobSnapshot.kt").write_text(
        git_show(clone, ref, IOB).replace("package tk.glucodata.drivers.api", "package ref", 1))
    data = {"now": NOW, "urls": URLS, "cases": [dict(name=n, format=f, body=b) for n, f, b in cases()]}
    (scratch / "cases.json").write_text(json.dumps(data))
    output = subprocess.run(["gradle", "-q", "run", f"--args={scratch / 'cases.json'}"], cwd=scratch, check=True,
                            capture_output=True, text=True, timeout=900).stdout
    shutil.rmtree(scratch)

    bodies = {name: (form, body) for name, form, body in cases()}
    print(f"// now = {NOW}")
    for line in output.splitlines():
        parts = line.split("|")
        if parts[0] == "URL":
            print(f'    ({json.dumps(URLS[int(parts[1])])}, {json.dumps("|".join(parts[2:]))}),')
            continue
        if parts[0] != "VEC":
            continue
        name, status, values, iob = parts[1], parts[2], parts[3], parts[4]
        form, body = bodies[name]
        kind = "outboundJson" if form == "outbound_json" else "glucoWatchText"
        readings = "nil" if status == "error" else "[" + ", ".join(
            f"({v.split(':')[0]}, {v.split(':')[1]})" for v in values.split(";") if v) + "]"
        snapshot = "nil"
        if iob != "nil":
            i, e, c, t = iob.split(",")
            snapshot = f"({i}, {e}, {c}, {t})"
        print(f'    Vector("{name}", .{kind}, {swift_string(body)}, {readings}, {snapshot}),')


def swift_string(text):
    return '#"' + text.replace("\n", "\\#n") + '"#'


if __name__ == "__main__":
    main()
