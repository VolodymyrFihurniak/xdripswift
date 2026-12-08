#!/usr/bin/env python3
"""Runs the unchanged xDrip+ GlucoMen block parsers on the JVM and prints the vectors used by
`xDrip Tests/GlucoMenTests.swift`.

    git clone --filter=blob:none https://github.com/NightscoutFoundation/xDrip.git /tmp/xDrip
    python3 tools/glucomen_reference/run.py /tmp/xDrip > /tmp/glucomen-vectors.txt

The sources are read with `git show origin/HEAD:...` from the clone, copied to a scratch directory and
changed only as far as the JVM needs: the lombok annotations are removed (`val` becomes `var`, the
generated constructors are written out) and `JoH` / `Unitized` are replaced by stubs that carry
`reverseBytes`, `roundDouble` and `mgdlConvert` unchanged. Needs `javac` 11 or later.

Output: the harness lines (`RECORD|...`, `INDEX|...`, `SERIAL|...`, `READ|...`) followed by `MGDL|d6|value`
lines: the fork converts with 18.0182 (xDrip+ uses 18.01559), so the mg/dL column is recomputed here with
the same BigDecimal HALF_UP rounding xDrip+ applies, and checked equal to the `%.2f` the Swift code uses.
"""
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
from decimal import Decimal, ROUND_HALF_UP

BASE = "app/src/main/java/com/eveningoutpost/dexdrip"
FILES = [
    "buffer/MyBitSet.java", "buffer/MyByteBuffer.java",
    "glucosemeter/glucomen/blocks/IndexBlock.java", "glucosemeter/glucomen/blocks/RecordBlock.java",
    "glucosemeter/glucomen/blocks/SerialBlock.java", "glucosemeter/glucomen/st/BaseMessage.java",
    "glucosemeter/glucomen/st/T5StRead.java",
]
STUBS = {
    "models/JoH.java": """package com.eveningoutpost.dexdrip.models;

import java.math.BigDecimal;
import java.math.RoundingMode;

public class JoH {
    public static byte[] reverseBytes(byte[] source) {
        byte[] dest = new byte[source.length];
        for (int i = 0; i < source.length; i++) {
            dest[(source.length - i) - 1] = source[i];
        }
        return dest;
    }

    public static double roundDouble(final double value, int places) {
        if (places < 0) throw new IllegalArgumentException("Invalid decimal places");
        BigDecimal bd = new BigDecimal(value);
        bd = bd.setScale(places, RoundingMode.HALF_UP);
        return bd.doubleValue();
    }
}
""",
    "utilitymodels/Unitized.java": """package com.eveningoutpost.dexdrip.utilitymodels;

public class Unitized {
    public static double mgdlConvert(double mmol) {
        return mmol * 18.01559;
    }
}
""",
}


def main() -> None:
    clone = pathlib.Path(sys.argv[1])
    here = pathlib.Path(__file__).resolve().parent
    work = pathlib.Path(tempfile.mkdtemp(prefix="glucomen-ref-"))
    src = work / "src"
    for name in FILES:
        text = subprocess.run(["git", "show", f"origin/HEAD:{BASE}/{name}"], cwd=clone, check=True,
                              capture_output=True, text=True).stdout
        text = re.sub(r"import lombok\.[^;]*;\n", "", text)
        text = re.sub(r"@(Data|EqualsAndHashCode\([^)]*\)|AllArgsConstructor|Getter|Builder)\n", "", text)
        text = re.sub(r"\bval\b", "var", text)
        if name.endswith("SerialBlock.java"):
            text = text.replace("public String serial;", "public String serial;\n    public SerialBlock(String serial) { this.serial = serial; }")
        if name.endswith("T5StRead.java"):
            text = text.replace("int length;", "int length;\n    public T5StRead(int offset, int length) { this.offset = offset; this.length = length; }")
        target = src / "com/eveningoutpost/dexdrip" / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)
    for name, text in STUBS.items():
        target = src / "com/eveningoutpost/dexdrip" / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)
    out = work / "out"
    out.mkdir()
    sources = [str(p) for p in src.rglob("*.java")] + [str(here / "Harness.java")]
    subprocess.run(["javac", "-nowarn", "-d", str(out)] + sources, check=True)
    print(subprocess.run(["java", "-cp", str(out), "Harness"], check=True, capture_output=True, text=True).stdout, end="")

    for d6 in (0, 9, 10, 11, 24, 55, 101, 255):
        value = (d6 / 10) * 18.0182
        java = float(Decimal(value).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        assert java == float("%.2f" % value), d6
        print(f"MGDL|{d6}|{java}")
    for d6 in range(256):
        value = (d6 / 10) * 18.0182
        assert float(Decimal(value).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)) == float("%.2f" % value), d6
    shutil.rmtree(work)


if __name__ == "__main__":
    main()
