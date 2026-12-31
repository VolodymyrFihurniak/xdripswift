package ref

import java.io.File
import tk.glucodata.IobCobRisk
import tk.glucodata.data.journal.JournalDoseCalculator

private fun opt(text: String): Float? = if (text == "-") null else text.toFloat()

/** Reads the scenarios of run.py (tab separated) and prints what Glucy's unchanged code answers. */
fun main(args: Array<String>) {
    File(args[0]).readLines().filter { it.isNotBlank() }.forEach { line ->
        val f = line.split("\t")
        when (f[0]) {
            "DOSE" -> {
                val result = JournalDoseCalculator.insulinForCarbs(
                    carbsGrams = opt(f[2]), proteinGrams = opt(f[3]), fatGrams = opt(f[4]), macrosEnabled = f[5] == "1",
                    glucoseMgDl = opt(f[6]), carbRatioGramsPerUnit = f[7].toFloat(), insulinSensitivityMgDlPerUnit = f[8].toFloat(),
                    targetMgDl = f[9].toFloat(), activeInsulinUnits = f[10].toFloat()
                )
                if (result == null) println("DOSE|${f[1]}|null")
                else println("DOSE|${f[1]}|${result.foodInsulinUnits}|${result.correctionInsulinUnits}|" +
                    "${result.activeInsulinCreditUnits}|${result.totalInsulinUnits}")
            }
            "RISK" -> println("RISK|${f[1]}|" + IobCobRisk.classify(f[2].toFloat(), f[3].toFloat(), f[4].toFloat(), f[5].toFloat(),
                f[6].toFloat(), f[7].toFloat(), f[8].toFloat()))
        }
    }
}
