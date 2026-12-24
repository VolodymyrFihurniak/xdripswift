#!/usr/bin/env python3
"""Runs the unchanged JugglucoNG `StatsAnalytics.kt` / `StatsModels.kt` on the JVM over the series of
`datasets.py` and prints the vectors used by `AdvancedGlucoseMetricsTests` (end of `xDrip Tests/GMIStatisticsTests.swift`).

    git clone --filter=blob:none --no-checkout https://github.com/ctqvva/JugglucoNG.git /tmp/JugglucoNG
    python3 tools/advanced_metrics_reference/run.py /tmp/JugglucoNG > /tmp/advanced-metrics-vectors.txt
    python3 tools/advanced_metrics_reference/run.py /tmp/JugglucoNG Europe/Kyiv > /tmp/advanced-metrics-vectors-kyiv.txt

The two Kotlin files are read with `git show origin/HEAD:...` and copied unchanged. Only the Android
types they import are stubbed: `tk.glucodata.R` (string ids numbered in order), `StringRes`, and a
`GlucosePoint` with the four fields the analytics read. Time zone UTC, or the one given as second argument
(the day and hour rules read the zone: the Swift tests also check UTC+2). Needs Gradle and a JDK 21; the
Kotlin plugin comes from the plugin portal (Maven Central may answer 429 at first: run it again).
"""
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
SOURCES = {
    "StatsAnalytics.kt": "Common/src/mobile/java/tk/glucodata/ui/stats/StatsAnalytics.kt",
    "StatsModels.kt": "Common/src/mobile/java/tk/glucodata/ui/stats/StatsModels.kt",
}


def git_show(clone, path):
    return subprocess.run(["git", "-C", clone, "show", f"origin/HEAD:{path}"], check=True,
                          capture_output=True, text=True).stdout


def main():
    clone = sys.argv[1]
    zone = sys.argv[2] if len(sys.argv) > 2 else "UTC"
    work = pathlib.Path(tempfile.mkdtemp(prefix="advanced-metrics-"))
    kotlin = work / "src/main/kotlin"
    stats = kotlin / "tk/glucodata/ui/stats"
    stats.mkdir(parents=True)
    texts = {}
    for name, path in SOURCES.items():
        texts[name] = git_show(clone, path)
        (stats / name).write_text(texts[name])
    ids = sorted(set(re.findall(r"R\.string\.(\w+)", "".join(texts.values()))))
    (kotlin / "tk/glucodata/R.kt").write_text(
        "package tk.glucodata\n\nobject R {\n    object string {\n"
        + "".join(f"        const val {name} = {index + 1}\n" for index, name in enumerate(ids))
        + "    }\n}\n")
    (kotlin / "androidx/annotation").mkdir(parents=True)
    (kotlin / "androidx/annotation/StringRes.kt").write_text(
        "package androidx.annotation\n\n@Target(AnnotationTarget.VALUE_PARAMETER, AnnotationTarget.PROPERTY, AnnotationTarget.FUNCTION)\n"
        "annotation class StringRes\n")
    (kotlin / "tk/glucodata/ui").mkdir(parents=True, exist_ok=True)
    (kotlin / "tk/glucodata/ui/GlucosePoint.kt").write_text(
        "package tk.glucodata.ui\n\ndata class GlucosePoint(\n    val value: Float,\n    val time: String,\n"
        "    val timestamp: Long = 0L,\n    val rawValue: Float = 0f\n)\n")
    shutil.copy(HERE / "Harness.kt", kotlin / "Harness.kt")
    (work / "settings.gradle.kts").write_text(
        'pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }\n'
        'dependencyResolutionManagement { repositories { mavenCentral() } }\nrootProject.name = "advanced-metrics"\n')
    (work / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\nrepositories { mavenCentral() }\n'
        'kotlin { jvmToolchain(21) }\n'
        'application { mainClass.set("harness.HarnessKt"); applicationDefaultJvmArgs = listOf("-Duser.timezone=' + zone + '") }\n')
    data = work / "data"
    subprocess.run([sys.executable, str(HERE / "datasets.py"), str(data)], check=True, stdout=subprocess.DEVNULL)
    result = subprocess.run(["gradle", "-q", "run", f"--args={data}"], cwd=work, capture_output=True, text=True)
    sys.stdout.write("\n".join(l for l in result.stdout.splitlines() if l.startswith("VEC|")) + "\n")
    if result.returncode != 0:
        sys.stderr.write(result.stderr[-3000:])
        sys.exit(result.returncode)


if __name__ == "__main__":
    main()
