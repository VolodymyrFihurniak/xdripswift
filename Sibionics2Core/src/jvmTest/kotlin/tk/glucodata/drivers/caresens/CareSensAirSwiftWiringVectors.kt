package tk.glucodata.drivers.caresens

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * The raw records, factory transfer and expected outputs of the Swift test `CareSensAirEngineBridgeTests`. The
 * Swift side builds the identical records with the same integer arithmetic, goes through the XCFramework
 * (Kotlin/Native) and must get the values this JVM run gets. Integers match exactly, glucose to 1e-9.
 */
class CareSensAirSwiftWiringVectors {
    companion object {
        const val START = 1_700_000_000L

        /** 72-byte header (library 3, slope100 3.5226 = 0x40617247, ycept 1.0) + 157 + 205 filler bytes. */
        fun wireHex(): String {
            val header = ByteArray(72)
            header[0] = 1
            // ycept 1.0f
            header[3] = 0x80.toByte(); header[4] = 0x3f
            // slope100 3.5226f
            header[5] = 0x47; header[6] = 0x72; header[7] = 0x61; header[8] = 0x40
            header[71] = 3
            val filler = ByteArray(157 + 205) { ((it * 7 + 3) and 0xff).toByte() }
            return (header + filler).joinToString("") { "%02x".format(it.toInt() and 0xff) }
        }

        fun glucoseTenths(sequence: Int): Int {
            val phase = sequence % 96
            val triangle = if (phase < 48) phase else 96 - phase
            return 900 + triangle * 15
        }

        fun samples(sequence: Int): IntArray = IntArray(30) { j ->
            2800 + glucoseTenths(sequence) + ((j * 7 + sequence * 3) % 9) - 4
        }

        fun temperature(sequence: Int): Double = 36.0 + (sequence % 5) * 0.25

        fun samplesHex(sequence: Int): String =
            samples(sequence).joinToString("") { "%02x%02x".format(it and 0xff, (it shr 8) and 0xff) }

        val CHECKED = listOf(1, 2, 12, 50, 100, 144, 200, 288, 289, 400)

        /** sequence|final sequence|time|usable|glucose bits|trend bits|error|data type|exact|history count (JVM run). */
        val GOLDEN = listOf(
            "1|1|1700000300|true|4057685509e24dd1|4059000000000000|0|0|true|6",
            "2|2|1700000600|true|4057a9d71f0b1ca1|4059000000000000|0|0|true|6",
            "12|12|1700003600|true|405aea92880168dd|3fd137caabc50c66|0|0|true|6",
            "50|50|1700015000|true|4062feae4968a258|bfb0dc7204d60111|0|0|true|6",
            "100|100|1700030000|true|4058644f44d9f947|3fcce329bbbccc44|0|0|true|6",
            "144|144|1700043200|true|4063a491d20b2b93|3fcd062b97d02022|0|0|true|6",
            "200|200|1700060000|true|4059aa8bfceb92e1|3fd1b89e1e81af11|0|0|true|6",
            "288|288|1700086400|true|405612d8d62c54fd|bfcc81c442947344|0|0|true|6",
            "289|289|1700086700|true|40566c3a88d75dfb|bfc0e05125155fcd|0|0|true|6",
            "400|400|1700120000|true|405a55c2a4dee232|3fd0cab166009555|0|0|true|6",
        )
    }

    @Test
    fun jvmRunMatchesTheGoldenValuesTheSwiftTestUses() {
        val facade = CareSensAirFacade()
        val block = facade.buildFactoryBlock(START, 0.10067f, 1.49594f, wireHex(), "72,157,205")
        assertEquals(892, block.length)
        assertTrue(facade.begin(block))
        assertTrue(facade.parametersValid())
        val lines = mutableListOf<String>()
        var usable = 0
        for (sequence in 1..400) {
            assertTrue(facade.process(sequence, START + 300L * sequence, samplesHex(sequence), temperature(sequence)))
            if (facade.resultUsable()) usable++
            if (sequence in CHECKED) {
                lines += "$sequence|${facade.resultSequence()}|${facade.resultTimestamp()}|${facade.resultUsable()}|" +
                    "${facade.resultGlucose().toRawBits().toULong().toString(16)}|${facade.resultTrend().toRawBits().toULong().toString(16)}|" +
                    "${facade.resultErrorCode()}|${facade.resultDataType()}|${facade.resultExact()}|${facade.resultHistoryCount()}"
            }
        }
        assertEquals(GOLDEN, lines)
        assertEquals(400, usable)
    }
}
