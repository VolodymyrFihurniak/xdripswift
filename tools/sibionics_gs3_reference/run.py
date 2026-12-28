#!/usr/bin/env python3
"""Runs Glucy's unchanged GS3 China sources on the JVM: its own unit tests for them, then `Harness.kt`, which prints the
vectors used by `xDrip Tests/SibionicsGs3ProtocolTests.swift` and `SibionicsGs3SessionTests.swift`.

    git clone --filter=blob:none https://github.com/ctqvva/Glucy.git /tmp/refs/Glucy
    python3 tools/sibionics_gs3_reference/run.py /tmp/refs/Glucy > /tmp/sibionics-gs3-vectors.txt

The Kotlin files are read with `git show` from the clone (default ref: HEAD, 689735cd0 when the vectors were made) and
copied byte for byte into a scratch Gradle project (JDK 21, Kotlin 2.4.10, needs Maven Central or its Google copy). `SibionicsSessionRestartPersistenceTest` needs Android classes, so `Harness.kt` repeats its
timing steps with the reference's own functions. The page scenarios repeat the steps of
`SibionicsGs3BleManager.processPage` with the reference's parser, storage policy and timing functions.
"""
import pathlib
import shutil
import subprocess
import sys
import tempfile

# Maven Central answers 429 to busy shared addresses; Google's copy of it is tried first
CENTRAL_MIRROR = "https://maven-central.storage-download.googleapis.com/maven2/"
PACKAGE = "tk/glucodata/drivers/sibionics"
MAIN = ["SibionicsGs3Protocol", "SibionicsGs3Session", "SibionicsGs3ReadingTime", "SibionicsGs3Identity",
        "SibionicsGs1ProStoragePolicy", "SibionicsProtocol", "SibionicsConstants", "SibionicsV3Protocol",
        "SibionicsProbeSensitivity"]
TESTS = ["SibionicsGs3ProtocolTest", "SibionicsGs3SessionTest", "SibionicsGs3IdentityTest",
         "SibionicsGs1ProStoragePolicyTest"]


def git_show(clone, ref, path):
    return subprocess.run(["git", "-C", clone, "show", f"{ref}:{path}"], check=True, capture_output=True,
                          text=True, timeout=300).stdout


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
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="sibionics-gs3-"))
    main_dir = scratch / "src/main/kotlin" / PACKAGE
    test_dir = scratch / "src/test/kotlin" / PACKAGE
    main_dir.mkdir(parents=True)
    test_dir.mkdir(parents=True)
    (scratch / "settings.gradle.kts").write_text(
        'pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }\n'
        f'dependencyResolutionManagement {{ repositories {{ maven("{CENTRAL_MIRROR}"); mavenCentral() }} }}\n'
        'rootProject.name = "gs3ref"\n')
    (scratch / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\n'
        'kotlin { jvmToolchain(21) }\ndependencies { testImplementation("junit:junit:4.13.2") }\n'
        'application { mainClass.set("tk.glucodata.drivers.sibionics.HarnessKt") }\n')
    for name in MAIN:
        (main_dir / f"{name}.kt").write_text(
            git_show(clone, ref, f"Common/src/main/java/{PACKAGE}/{name}.kt"))
    for name in TESTS:
        (test_dir / f"{name}.kt").write_text(
            git_show(clone, ref, f"Common/src/test/java/{PACKAGE}/{name}.kt"))
    shutil.copy(pathlib.Path(__file__).parent / "Harness.kt", main_dir / "Harness.kt")

    gradle(scratch, "test")  # Glucy's own tests, unchanged: a failure raises here
    sys.stderr.write("Glucy's GS3 tests passed\n")
    sys.stdout.write(gradle(scratch, "run"))


if __name__ == "__main__":
    main()
