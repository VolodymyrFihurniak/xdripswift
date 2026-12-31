#!/usr/bin/env python3
"""Reference values for the placeholders a message can add to the reading (docs/outbound-api.md).

A Python port of the rules in `OutboundApi.swift`: the per-insulin placeholder names and figures of
JugglucoNG `OutboundApiInsulinTokens.kt`, and the formatting of `{raw*}`, `{temp}`, `{battery}`,
`{iob}` and `{cob}`. `OutboundApiExtraTokenTests` asserts what this prints.

    python3 tools/outbound_tokens_reference.py
"""

import math

MGDL_TO_MMOLL = 0.0555  # ConstantsBloodGlucose.mgDlToMmoll

# `InsulinProfile.allCases` in order, with the preset names JugglucoNG slugs.
PRESETS = [
    ("rapidGeneric", "Rapid acting (generic)"),
    ("longBasalGeneric", "Long acting (generic)"),
    ("humanRegular", "Humulin R / Novolin R"),
    ("aspart", "NovoRapid / NovoLog"),
    ("lispro", "Humalog"),
    ("glulisine", "Apidra"),
    ("fiasp", "Fiasp"),
    ("urli", "Lyumjev"),
    ("afrezza", "Afrezza"),
    ("nph", "Humulin N / Novolin N"),
    ("ultraLongBasal", "Ultra-long basal (generic)"),
    ("glargineU100", "Lantus / Basaglar / Semglee"),
    ("glargineU300", "Toujeo"),
    ("detemir", "Levemir"),
    ("degludec", "Tresiba"),
    ("icodec", "Awiqli"),
    ("humanRegularU500", "Humulin R U-500"),
    ("ryzodeg7030", "Ryzodeg"),
    ("aspartMix7030", "NovoLog Mix 70/30 / NovoMix 30"),
    ("lisproMix5050", "Humalog Mix 50/50"),
    ("lisproMix7525", "Humalog Mix 75/25"),
    ("humanMix7030", "Humulin 70/30 / Novolin 70/30"),
]


def slug(name):
    """JugglucoNG `slugFor`: letters and digits lowercased, every other run one underscore."""
    out, separator = [], False
    for character in name.lower():
        if character.isalpha() or character.isdigit():
            if separator and out:
                out.append("_")
            separator = False
            out.append(character)
        else:
            separator = True
    return "".join(out)


def fixed(value, decimals):
    text = "%.*f" % (decimals, value)
    if text.startswith("-") and float(text) == 0:
        return text[1:]
    return text


def format_units(units):
    """Whole units stay whole, others keep at most two decimals (Java `Math.round` for positives)."""
    if not math.isfinite(units):
        return "0"
    text = "%.2f" % (math.floor(units * 100 + 0.5) / 100)
    text = text.rstrip("0").rstrip(".")
    return "0" if text == "-0" else text


def figures(doses, on_board, now, day_start):
    """doses: (time, units, profile) of boluses and basal injections, oldest first."""
    last, today = {}, {}
    for time, units, profile in doses:
        if time > now or not units > 0:
            continue
        if profile not in last or time > last[profile][0]:
            last[profile] = (time, units)
        if time >= day_start:
            today[profile] = today.get(profile, 0) + units
    return {profile: (last.get(profile), on_board.get(profile, 0), today.get(profile, 0)) for profile, _ in PRESETS}


def placeholder_names(template):
    """The `{name}` placeholders `OutboundApiTemplate.render` reads: no brace or whitespace in a name."""
    names, index = set(), 0
    while index < len(template):
        if template[index] == "{":
            end = index + 1
            while end < len(template) and template[end] != "}" and template[end] != "{" and not template[end].isspace():
                end += 1
            if end < len(template) and template[end] == "}" and end > index + 1:
                names.add(template[index + 1:end])
                index = end + 1
                continue
        index += 1
    return names


def main():
    slugs = {profile: slug(name) for profile, name in PRESETS}
    print("slugs (allCases order):")
    print([slugs[profile] for profile, _ in PRESETS])
    print("distinct:", len(set(slugs.values())) == len(slugs))
    print("slug of odd names:", [slug(n) for n in ["  Fast  Insulin ", "Інсулін 2", "---"]])

    print("format_units:", [format_units(v) for v in [12, 0.5, 10, 2.25, 3.456, 0.004, 0.0004, 1.005]])

    now = 1_800_000_000
    day_start = now - (now % 86_400)
    doses = [
        (now - 9 * 3600, 1.0, "aspart"),        # yesterday 23:00
        (now - 30_000, 0.5, "fiasp"),           # yesterday 23:40
        (now - 3 * 3600, 4.0, "aspart"),
        (now - 2 * 3600, 14.0, "degludec"),
        (now - 1800, 2.5, "aspart"),
        (now, 0.0, "degludec"),                 # ignored
        (now + 600, 3.0, "aspart"),             # in the future
    ]
    on_board = {"aspart": 3.456, "degludec": 12.0, "fiasp": 0.0004}
    result = figures(doses, on_board, now, day_start)
    for profile in ["aspart", "degludec", "fiasp", "lispro"]:
        dose, iob, today = result[profile]
        ago = None if dose is None else max(int((now - dose[0]) // 60), 0)
        print(slugs[profile], "units", "" if dose is None else format_units(dose[1]),
              "ago", "" if ago is None else ago, "iob", format_units(iob), "today", format_units(today),
              "date", None if dose is None else dose[0])
    print("day start", day_start)

    raw = 131.2
    print("raw mg/dL unit:", str(int(round(raw))), "raw_mgdl", str(int(round(raw))), "raw_mmol", fixed(raw * MGDL_TO_MMOLL, 2))
    print("raw mmol unit:", fixed(raw * MGDL_TO_MMOLL, 1))
    print("temp", fixed(33.44, 1))
    print("battery dexcom", fixed(316 / 100, 3) + " V")
    print("iob", fixed(1.234, 2), "cob", fixed(12.34, 1), "zero", fixed(0, 2), fixed(0, 1))
    print("placeholders", sorted(placeholder_names('{value} {fiasp_iob} {{x}} {bad name} {} {"a": {iob}}')))


if __name__ == "__main__":
    main()
