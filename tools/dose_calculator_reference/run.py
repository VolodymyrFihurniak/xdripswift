#!/usr/bin/env python3
"""Runs Glucy's unchanged `JournalDoseCalculator.kt`, `JournalFoodMath.kt` and `IobCobRisk.java` on the JVM with
Glucy's own tests, checks the Python port of the Swift code (port.py) against them, and prints the numbers used by
the dose calculator tests in `xDrip Tests/ExperimentalFeaturesTests.swift`.

    git clone --depth 1 https://github.com/ctqvva/Glucy.git /tmp/refs/Glucy
    python3 tools/dose_calculator_reference/run.py /tmp/refs/Glucy > /tmp/dose-vectors.txt

The files are read with `git show` from the clone (default ref: HEAD) and copied byte for byte into a scratch Gradle
project (JDK 21, needs Maven Central). Only `GlucoseRangeColors` is replaced by a stand-in with its two constants,
read from the real file. The Swift code differs from Glucy on purpose (see its comment): it rounds the total down to
the pen step instead of to the nearest half unit (with at least half a unit), and has gates of its own. So the food,
correction and credit parts and the risk levels are compared with Kotlin, and the totals and gates come from port.py.
"""
import pathlib
import random
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import port  # noqa: E402

JOURNAL = "Common/src/mobile/java/tk/glucodata/data/journal/"
SOURCES = {JOURNAL + "JournalDoseCalculator.kt": "src/main/kotlin/JournalDoseCalculator.kt",
           JOURNAL + "JournalFoodMath.kt": "src/main/kotlin/JournalFoodMath.kt",
           "Common/src/main/java/tk/glucodata/IobCobRisk.java": "src/main/java/tk/glucodata/IobCobRisk.java"}
TESTS = {"Common/src/testMobile/java/tk/glucodata/data/journal/JournalDoseCalculatorTests.kt":
             "src/test/kotlin/JournalDoseCalculatorTests.kt",
         "Common/src/test/java/tk/glucodata/IobCobRiskTests.kt": "src/test/kotlin/IobCobRiskTests.kt"}
COLORS = "Common/src/main/java/tk/glucodata/GlucoseRangeColors.java"

# name, carbs, protein, fat, macros, glucose, ratio, sensitivity, target, on board
DOSE = [
    ("glucy43", 43, None, None, False, None, 10, 50, 120, 0),
    ("glucyCredit", 40, None, None, False, 220, 10, 50, 120, 1.25),
    ("meal45", 45, None, None, False, 180, 10, 54, 90, 0.5),
    ("snack2", 2, None, None, False, None, 10, 54, 90, 0),
    ("belowTarget", 30, None, None, False, 75, 10, 54, 90, 2),
    ("bigIob", 30, None, None, False, 200, 12, 50, 100, 5),
    ("macros", 40, 30, 20, True, 140, 10, 54, 90, 0),
    ("macrosOff", 40, 30, 20, False, 140, 10, 54, 90, 0),
    ("noCarbs", None, None, None, False, 140, 10, 54, 90, 0),
    ("badRatio", 30, None, None, False, None, 0, 50, 120, 0),
]

# name, iob, cob, ratio, sensitivity, glucose, low, very low
RISK = [
    ("covered", 2, 30, 10, 50, 110, 80, 54),
    ("correction", 3, 0, 10, 50, 250, 80, 54),
    ("borderline", 1.6, 0, 10, 50, 150, 80, 54),
    ("veryLow", 2, 0, 10, 50, 120, 80, 54),
    ("onLine", 3, 20, 10, 50, 130, 80, 54),
    ("justBelow", 3.5, 20, 10, 50, 130, 80, 54),
    ("surplus", 1, 80, 10, 50, 90, 80, 54),
    ("badIsf", 1, 0, 10, 0, 100, 80, 0),
    ("badRatio", 3, 30, 0, 50, 100, 80, 54),
]


def git_show(clone, ref, path):
    return subprocess.run(["git", "-C", clone, "show", f"{ref}:{path}"], check=True, capture_output=True,
                          text=True, timeout=300).stdout


def gradle(project, *args):
    return subprocess.run(["gradle", "-q", *args], cwd=project, check=True, capture_output=True, text=True,
                          timeout=900).stdout


def text(value):
    return "-" if value is None else repr(float(value))


def random_scenarios(count=300):
    rng = random.Random(20261229)
    dose, risk = [], []
    for index in range(count):
        macros = rng.random() < 0.3
        dose.append((f"r{index}", round(rng.uniform(1, 150), 1), round(rng.uniform(0, 60), 1) if macros else None,
                     round(rng.uniform(0, 40), 1) if macros else None, macros,
                     None if rng.random() < 0.2 else rng.randint(40, 400), rng.randint(3, 30), rng.randint(10, 180),
                     rng.randint(70, 180), round(rng.uniform(0, 10), 2)))
        risk.append((f"r{index}", round(rng.uniform(0, 6), 3), round(rng.uniform(0, 80), 2), rng.randint(3, 30),
                     rng.randint(10, 180), rng.randint(40, 400), rng.randint(60, 90), rng.randint(40, 70)))
    return dose, risk


def main():
    clone = sys.argv[1]
    ref = sys.argv[2] if len(sys.argv) > 2 else "HEAD"
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="dose-calculator-"))
    for source, target in {**SOURCES, **TESTS}.items():
        (scratch / target).parent.mkdir(parents=True, exist_ok=True)
        (scratch / target).write_text(git_show(clone, ref, source))
    colors = git_show(clone, ref, COLORS)
    constants = {name: re.search(name + r"\s*=\s*([0-9.]+)f;", colors).group(1)
                 for name in ("DEFAULT_LOW_MGDL", "DEFAULT_VERY_LOW_MGDL")}
    (scratch / "src/main/java/tk/glucodata/GlucoseRangeColors.java").write_text(
        "package tk.glucodata;\npublic final class GlucoseRangeColors {\n"
        + "".join(f"    public static final float {name} = {value}f;\n" for name, value in constants.items()) + "}\n")
    # Google's copy of Maven Central first: Maven Central itself often answers 429 to cloud machines.
    mirror = 'maven("https://maven-central.storage-download.googleapis.com/maven2/"); '
    (scratch / "settings.gradle.kts").write_text(
        'pluginManagement { repositories { ' + mirror + 'gradlePluginPortal(); mavenCentral() } }\n'
        'dependencyResolutionManagement { repositories { ' + mirror + 'mavenCentral() } }\nrootProject.name = "dose"\n')
    (scratch / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\nrepositories { ' + mirror + 'mavenCentral() }\n'
        'kotlin { jvmToolchain(21) }\ndependencies { testImplementation(kotlin("test-junit")) }\n'
        'application { mainClass.set("ref.HarnessKt") }\n')
    shutil.copy(pathlib.Path(__file__).parent / "Harness.kt", scratch / "src/main/kotlin/Harness.kt")

    gradle(scratch, "test")  # Glucy's own tests, unchanged: a failure raises here
    random_dose, random_risk = random_scenarios()
    dose, risk = DOSE + random_dose, RISK + random_risk
    rows = ["\t".join(["DOSE", d[0], text(d[1]), text(d[2]), text(d[3]), "1" if d[4] else "0", text(d[5]), text(d[6]),
                       text(d[7]), text(d[8]), text(d[9])]) for d in dose]
    rows += ["\t".join(["RISK", r[0]] + [text(v) for v in r[1:]]) for r in risk]
    (scratch / "scenarios.tsv").write_text("\n".join(rows) + "\n")
    output = gradle(scratch, "run", f"--args={scratch / 'scenarios.tsv'}")

    kotlin_dose = {line.split("|")[1]: line.split("|")[2:] for line in output.splitlines() if line.startswith("DOSE|")}
    kotlin_risk = {line.split("|")[1]: int(line.split("|")[2]) for line in output.splitlines() if line.startswith("RISK|")}
    failures, edges = [], 0
    for d in dose:
        name, carbs, protein, fat, macros, glucose, ratio, sensitivity, target, on_board = d
        answer = kotlin_dose[name]
        tail = port.tail_equivalent_carbs(protein or 0, fat or 0) if macros else 0
        parts = None if carbs is None else port.units(carbs + tail, glucose, ratio, sensitivity, target, on_board)
        if answer == ["null"]:
            if parts is not None:
                failures.append((name, "Kotlin null", parts))
            continue
        if parts is None or any(abs(float(a) - b) > 1e-3 * max(1, abs(b)) for a, b in zip(answer[:3], parts)):
            failures.append((name, answer, parts))
    for r in risk:
        expected = port.classify(*r[1:])
        if kotlin_risk[r[0]] != expected:
            _, iob, cob, ratio, sensitivity, glucose, low, very_low = r
            projected = glucose - max(0, iob - (cob / ratio if ratio > 0 else cob / 10)) * (sensitivity if sensitivity > 0 else 54)
            if min(abs(projected - (low or 70)), abs(projected - (very_low or 54))) < 1e-2:
                edges += 1  # Float against Double exactly on a limit
            else:
                failures.append((r[0], kotlin_risk[r[0]], expected))
    if failures:
        sys.exit(f"{len(failures)} mismatches: {failures[:10]}")
    print(f"# {len(dose)} dose and {len(risk)} risk scenarios agree with Glucy ({edges} exactly on a limit)")
    for d in DOSE:
        name, carbs, protein, fat, macros, glucose, ratio, sensitivity, target, on_board = d
        tail = port.tail_equivalent_carbs(protein or 0, fat or 0) if macros else 0
        parts = None if carbs is None else port.units(carbs + tail, glucose, ratio, sensitivity, target, on_board)
        rounded = None if parts is None else {step: round(port.rounded_down(parts[0] + parts[1], step), 4) for step in (0.1, 0.25, 0.5, 1)}
        print(f"DOSE|{name}|glucy={kotlin_dose[name]}|fork={None if parts is None else [round(v, 6) for v in parts]}|down={rounded}")
    for r in RISK:
        print(f"RISK|{r[0]}|{kotlin_risk[r[0]]}")


if __name__ == "__main__":
    main()
