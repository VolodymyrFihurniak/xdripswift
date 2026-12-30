#!/usr/bin/env python3
"""Runs Glucy's unchanged GS1 Pro sources on the JVM: its own unit tests for them, then `Harness.kt`, which prints the
vectors used by `xDrip Tests/SibionicsGs1ProTests.swift`.

    git clone --filter=blob:none https://github.com/ctqvva/Glucy.git /tmp/refs/Glucy
    python3 tools/sibionics_gs1pro_reference/run.py /tmp/refs/Glucy > /tmp/sibionics-gs1pro-vectors.txt

The Kotlin files are read with `git show` from the clone (default ref: HEAD, 777bbc43a when the vectors were made) and
copied byte for byte into a scratch Gradle project (JDK 21, Kotlin 2.4.10, needs Maven Central or its Google copy). The
label parser lives in `SibionicsRegistry.kt`, which needs Android, so its declarations are cut out of that file unchanged
into one object.
"""
import pathlib
import shutil
import subprocess
import sys
import tempfile

# Maven Central answers 429 to busy shared addresses; Google's copy of it is tried first
CENTRAL_MIRROR = "https://maven-central.storage-download.googleapis.com/maven2/"
PACKAGE = "tk/glucodata/drivers/sibionics"
MAIN = ["SibionicsGs1ProSession", "SibionicsGs1ProStoragePolicy", "SibionicsProtocol", "SibionicsConstants",
        "SibionicsV3Protocol", "SibionicsProbeSensitivity", "SibionicsGs3Protocol"]
TESTS = ["SibionicsGs1ProSessionTest", "SibionicsGs1ProStoragePolicyTest", "SibionicsV3ProtocolTest"]
LABEL_DECLARATIONS = ["internal data class Gs1ProUdi(", "internal fun parseGs1ProUdi(",
                      "private val GS1PRO_UDI_PATTERN = Regex(", "private fun cleanQrPayload(",
                      "internal fun gs1ProSerialMatches("]


def git_show(clone, ref, path):
    return subprocess.run(["git", "-C", clone, "show", f"{ref}:{path}"], check=True, capture_output=True,
                          text=True, timeout=300).stdout


def declaration(source, start):
    """The declaration that begins with `start`: up to the closing bracket that matches its first one, plus the class
    body or the `.` chain that follows."""
    lines = source.splitlines()
    first = next(i for i, line in enumerate(lines) if line.strip().startswith(start))
    indent = len(lines[first]) - len(lines[first].lstrip())
    block = [lines[first]]
    for line in lines[first + 1:]:
        stripped = line.strip()
        width = len(line) - len(line.lstrip())
        inside = not stripped or width > indent or (width == indent and stripped.startswith((")", "}")))
        if not inside:
            break
        block.append(line)
        if stripped in ("}", ")") and len(line) - len(line.lstrip()) == indent:
            break
    return "\n".join(block).rstrip()


def label_reference(registry):
    body = "\n\n".join(declaration(registry, start) for start in LABEL_DECLARATIONS)
    return ("package tk.glucodata.drivers.sibionics\n\nobject LabelReference {\n" + body +
            "\n\n    internal fun parse(source: String?) = parseGs1ProUdi(source)\n\n"
            "    fun serialMatches(expected: String?, read: String?) = gs1ProSerialMatches(expected, read)\n}\n")


def gradle(project, *args):
    result = subprocess.run(["gradle", "-q", "--console=plain", *args], cwd=project, capture_output=True, text=True,
                            timeout=900)
    if result.returncode != 0:
        sys.stderr.write(result.stdout + result.stderr)
        raise SystemExit(result.returncode)
    return result.stdout


def main():
    clone = sys.argv[1]
    ref = sys.argv[2] if len(sys.argv) > 2 else "HEAD"
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="sibionics-gs1pro-"))
    main_dir = scratch / "src/main/kotlin" / PACKAGE
    test_dir = scratch / "src/test/kotlin" / PACKAGE
    main_dir.mkdir(parents=True)
    test_dir.mkdir(parents=True)
    (scratch / "settings.gradle.kts").write_text(
        f'pluginManagement {{ repositories {{ maven("{CENTRAL_MIRROR}"); gradlePluginPortal(); mavenCentral() }} }}\n'
        f'dependencyResolutionManagement {{ repositories {{ maven("{CENTRAL_MIRROR}"); mavenCentral() }} }}\n'
        'rootProject.name = "gs1proref"\n')
    (scratch / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\n'
        'kotlin { jvmToolchain(21) }\ndependencies { testImplementation("junit:junit:4.13.2") }\n'
        'application { mainClass.set("tk.glucodata.drivers.sibionics.HarnessKt") }\n')
    for name in MAIN:
        (main_dir / f"{name}.kt").write_text(
            git_show(clone, ref, f"Common/src/main/java/{PACKAGE}/{name}.kt"))
    registry = git_show(clone, ref, f"Common/src/main/java/{PACKAGE}/SibionicsRegistry.kt")
    (main_dir / "LabelReference.kt").write_text(label_reference(registry))
    for name in TESTS:
        (test_dir / f"{name}.kt").write_text(
            git_show(clone, ref, f"Common/src/test/java/{PACKAGE}/{name}.kt"))
    shutil.copy(pathlib.Path(__file__).parent / "Harness.kt", main_dir / "Harness.kt")

    gradle(scratch, "test")  # Glucy's own tests, unchanged: a failure raises here
    sys.stderr.write("Glucy's GS1 Pro tests passed\n")
    sys.stdout.write(gradle(scratch, "run"))


if __name__ == "__main__":
    main()
