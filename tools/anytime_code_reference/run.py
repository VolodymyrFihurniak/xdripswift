#!/usr/bin/env python3
"""Runs Glucy's unchanged Anytime sensor code parser on the JVM: its own `AnytimeQrTests`, then `Harness.kt`, which prints the
vectors of `AnytimeSensorCodeTests` in `xDrip Tests/AnytimeProtocolTests.swift`.

    git clone --filter=blob:none https://github.com/ctqvva/Glucy.git /tmp/refs/Glucy
    python3 tools/anytime_code_reference/run.py /tmp/refs/Glucy

`AnytimeQr.kt`, `AnytimeConstants.kt`, `AnytimeFrames.kt` and the test file are read with `git show` (default ref: HEAD, 777bbc43a when the
vectors were made). The setup wizard's `normalizeAnytimeQrCode` is cut out of `AnytimeSetupWizard.kt` (a Compose file that
does not build here) and compiled as it is; the wizard's three verdicts are written out in `Harness.kt`.
"""
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

# Maven Central answers 429 to busy shared addresses; Google's copy of it is tried first
CENTRAL_MIRROR = "https://maven-central.storage-download.googleapis.com/maven2/"
PACKAGE = "tk/glucodata/drivers/anytime"
MAIN = ["AnytimeQr", "AnytimeConstants", "AnytimeFrames"]  # the tests also use the frames
TESTS = ["AnytimeQrTests"]
WIZARD = "Common/src/mobile/java/tk/glucodata/ui/setup/AnytimeSetupWizard.kt"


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


def wizard_normalize(clone, ref):
    source = git_show(clone, ref, WIZARD)
    match = re.search(r"^private fun (normalizeAnytimeQrCode\(raw: String\): String =\n[^\n]+\n)", source, re.M)
    if match is None:
        raise SystemExit("normalizeAnytimeQrCode was not found in the wizard")
    return "package tk.glucodata.drivers.anytime\n\nfun " + match.group(1)


def main():
    clone = sys.argv[1]
    ref = sys.argv[2] if len(sys.argv) > 2 else "HEAD"
    scratch = pathlib.Path(tempfile.mkdtemp(prefix="anytime-code-"))
    main_dir = scratch / "src/main/kotlin" / PACKAGE
    test_dir = scratch / "src/test/kotlin" / PACKAGE
    main_dir.mkdir(parents=True)
    test_dir.mkdir(parents=True)
    (scratch / "settings.gradle.kts").write_text(
        f'pluginManagement {{ repositories {{ maven("{CENTRAL_MIRROR}"); gradlePluginPortal() }} }}\n'
        f'dependencyResolutionManagement {{ repositories {{ maven("{CENTRAL_MIRROR}"); mavenCentral() }} }}\n'
        'rootProject.name = "anytimecoderef"\n')
    (scratch / "build.gradle.kts").write_text(
        'plugins { kotlin("jvm") version "2.4.10"; application }\n'
        'kotlin { jvmToolchain(21) }\ndependencies { testImplementation("junit:junit:4.13.2") }\n'
        'application { mainClass.set("tk.glucodata.drivers.anytime.HarnessKt") }\n')
    for name in MAIN:
        (main_dir / f"{name}.kt").write_text(git_show(clone, ref, f"Common/src/main/java/{PACKAGE}/{name}.kt"))
    for name in TESTS:
        (test_dir / f"{name}.kt").write_text(git_show(clone, ref, f"Common/src/test/java/{PACKAGE}/{name}.kt"))
    (main_dir / "Normalize.kt").write_text(wizard_normalize(clone, ref))
    shutil.copy(pathlib.Path(__file__).parent / "Harness.kt", main_dir / "Harness.kt")

    gradle(scratch, "test")  # Glucy's own tests, unchanged: a failure raises here
    sys.stderr.write("Glucy's Anytime sensor code tests passed\n")
    sys.stdout.write(gradle(scratch, "run"))


if __name__ == "__main__":
    main()
