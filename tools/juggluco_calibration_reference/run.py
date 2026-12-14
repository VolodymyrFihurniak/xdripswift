#!/usr/bin/env python3
"""Runs JugglucoNG's unchanged `CalibrationMath.kt` on the JVM, prints the vectors used by
`xDrip Tests/Sibionics2ProtocolTests.swift`, and checks the Python port of the Swift code (port.py) against it.

    git clone --filter=blob:none https://github.com/ctqvva/JugglucoNG.git /tmp/refs/JugglucoNG
    python3 tools/juggluco_calibration_reference/run.py /tmp/refs/JugglucoNG > /tmp/calibration-vectors.txt

The Kotlin files are read with `git show` from the clone (default ref: origin/HEAD) and copied byte for byte into
a scratch Gradle project (JDK 21, Kotlin 2.4.10, needs Maven Central). The "before" copy gets only a different
package line, so the old (pre 24 November 2026, commit 2accdacd1^) and the new maths run side by side. The
unchanged JugglucoNG `AdaptiveEnsembleUnitTests` run first. `Harness.kt` then prints, for every scenario,
algorithm and weighting: `VEC|scenario|algorithm|mode|unit|new=<mg/dL>|old=<mg/dL>|anchor=|conf=` (evaluated in
mg/dL and in mmol/L, converted back), `SCN|...` lines with the inputs, and `CONT|...` continuity margins. The same
harness with the argument `random` runs 200 seeded random scenarios. Finally every `new=` value is recomputed by
port.py (which mirrors `Sibionics2JugglucoCalibrationMath`) and must agree to 1e-9 mg/dL in both units.
"""
import pathlib
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import port  # noqa: E402

BASE = "Common/src/main/java/tk/glucodata/data/calibration/CalibrationMath.kt"
TEST = "Common/src/test/java/tk/glucodata/data/calibration/AdaptiveEnsembleUnitTests.kt"
NOW = 1_700_000_000.0
TOLERANCE = 1e-9


def git_show(clone, ref, path):
    return subprocess.run(["git", "-C", clone, "show", f"{ref}:{path}"], check=True, capture_output=True,
                          text=True, timeout=300).stdout


def gradle(project, *args):
    return subprocess.run(["gradle", "-q", *args], cwd=project, check=True, capture_output=True, text=True,
                          timeout=900).stdout


def main():
    clone = sys.argv[1]
    ref = sys.argv[2] if len(sys.argv) > 2 else "origin/HEAD"
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="juggluco-calibration-"))
    (scratch / "src/main/kotlin/ref").mkdir(parents=True)
    (scratch / "src/main/kotlin/before").mkdir(parents=True)
    (scratch / "src/test/kotlin/tk/glucodata/data/calibration").mkdir(parents=True)
    (scratch / "settings.gradle.kts").write_text(
        'pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }\n'
        'dependencyResolutionManagement { repositories { mavenCentral() } }\nrootProject.name = "kref"\n')
    (scratch / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\nrepositories { mavenCentral() }\n'
        'kotlin { jvmToolchain(21) }\ndependencies { testImplementation(kotlin("test-junit")) }\n'
        'application { mainClass.set("ref.HarnessKt") }\n')
    (scratch / "src/main/kotlin/ref/CalibrationMath.kt").write_text(git_show(clone, ref, BASE))
    old = git_show(clone, "2accdacd1^", BASE).replace(
        "package tk.glucodata.data.calibration\n", "package tk.glucodata.data.calibration.before\n", 1)
    (scratch / "src/main/kotlin/before/CalibrationMath.kt").write_text(old)
    (scratch / "src/test/kotlin/tk/glucodata/data/calibration/AdaptiveEnsembleUnitTests.kt").write_text(
        git_show(clone, ref, TEST))
    shutil.copy(pathlib.Path(__file__).parent / "Harness.kt", scratch / "src/main/kotlin/ref/Harness.kt")

    gradle(scratch, "test")  # JugglucoNG's own tests, unchanged: a failure raises here
    fixed = gradle(scratch, "run")
    random = gradle(scratch, "run", "--args=random")

    scenarios, failures, checked = {}, 0, 0
    for line in (fixed + random).splitlines():
        parts = line.split("|")
        if parts[0] == "SCN":
            anchors = [tuple(float(v) for v in a.split(":")) for a in parts[3].split(",")]
            scenarios[parts[1]] = (float(parts[2]), anchors)
    for line in (fixed + random).splitlines():
        parts = line.split("|")
        if parts[0] != "VEC":
            continue
        _, name, algorithm, mode, unit, new = parts[:6]
        target, anchors = scenarios[name]
        pts = [(x, y, NOW - h * 3600.0) for h, x, y in anchors]
        got = port.calibrated_value(target, NOW, pts, algorithm, mode,
                                    1.0 if unit == "mgdl" else port.MMOL_TO_MGDL)
        want = float(new.split("=")[1])
        checked += 1
        if abs(got - want) > TOLERANCE:
            failures += 1
            print(f"MISMATCH {name} {algorithm} {mode} {unit}: port {got!r} kotlin {want!r}", file=sys.stderr)
    print(fixed, end="")
    print(f"CHECK|{checked} vectors compared with port.py, {failures} mismatches")
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
