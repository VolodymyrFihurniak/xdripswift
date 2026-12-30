package tk.glucodata.drivers.anytime

/** The wizard's `validateAnytimeSetupQr` without the Android strings: blank, not a code, not a factory code, accepted. */
private fun verdict(raw: String): String {
    val normalized = normalizeAnytimeQrCode(raw)
    if (normalized.isBlank()) return "blank"
    val parsed = AnytimeQr.parse(normalized) ?: return "unknown"
    if (!parsed.isFactoryCalibration) return "noCalibration"
    return "accepted k=${parsed.k} r=${parsed.r} voltageFlag=${parsed.voltageFlag} raw=${parsed.rawQr} format=${parsed.format}"
}

fun main() {
    listOf(
        "  a6-4521 0531368109100a4 \n",
        "a6-4521 0531368109100a4",
        "(01)16975124206236(11)260219(17)280219(10)CQ6212",
        "0116975124206236112602191728021910CQ6212",
        "111061B",
        " - - ",
        " - ",
        "hello world",
        "AB00000",
        "",
    ).forEach { raw ->
        println("\"${raw.replace("\n", "\\n")}\" -> \"${normalizeAnytimeQrCode(raw)}\": ${verdict(raw)}")
    }
}
