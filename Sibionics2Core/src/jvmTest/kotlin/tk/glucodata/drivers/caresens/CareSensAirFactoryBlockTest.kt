package tk.glucodata.drivers.caresens

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * Vectors in `caresens/factory-block-vectors.txt` come from an independent Python port of JugglucoNG's native
 * `buildManagedAirFactory` (default `DeviceInfo2Obj` values, header copy for library version >= 2, continuation
 * limits, the three tail fields written first and possibly overwritten) — see tools/caresens_factory_reference.py.
 */
class CareSensAirFactoryBlockTest {
    private fun resourceLines(name: String): List<String> =
        CareSensAirFactoryBlockTest::class.java.getResourceAsStream("/caresens/$name")!!
            .bufferedReader().readLines().filter { it.isNotBlank() && !it.startsWith("#") }

    @Test
    fun matchesTheNativeBuilderForEveryVector() {
        val facade = CareSensAirFacade()
        var checked = 0
        for (line in resourceLines("factory-block-vectors.txt")) {
            val part = line.split("|")
            assertEquals(7, part.size, line)
            val built = facade.buildFactoryBlock(part[1].toLong(), part[2].toFloat(), part[3].toFloat(), part[4], part[5])
            assertEquals(part[6], built, part[0])
            checked++
        }
        assertEquals(5, checked)
    }

    @Test
    fun theUntouchedDefaultsAreTheNativeDefaultStruct() {
        val facade = CareSensAirFacade()
        // 72 header bytes with library version 0 are ignored, and an empty continuation changes nothing.
        val wire = "00".repeat(72)
        val built = facade.buildFactoryBlock(0x01020304L, 0f, 0f, wire, "72")
        val defaults = resourceLines("factory-block-defaults.txt").single()
        // start, eapp = 0 and vref = 0 are written; everything else is the default block.
        assertEquals(defaults.substring(0, 434 * 2) + "00000000" + "00000000" + "04030201", built)
    }

    @Test
    fun theEngineAcceptsABlockBuiltFromARealisticTransfer() {
        val facade = CareSensAirFacade()
        val line = resourceLines("factory-block-vectors.txt").first().split("|")
        val built = facade.buildFactoryBlock(line[1].toLong(), line[2].toFloat(), line[3].toFloat(), line[4], line[5])
        assertEquals(446 * 2, built.length)
        assertTrue(facade.begin(built))
        assertTrue(facade.parametersValid())
    }

    @Test
    fun refusesWhatTheNativeEntryPointRefuses() {
        val facade = CareSensAirFacade()
        val header = "00".repeat(72)
        assertEquals("", facade.buildFactoryBlock(0L, 0.1f, 1.5f, header, "72"))
        assertEquals("", facade.buildFactoryBlock(0x100000000L, 0.1f, 1.5f, header, "72"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, "00".repeat(71), "71"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, "00".repeat(727), "727"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, header, "71"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, header, "73"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, header, ""))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, header, "72,1"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, header, "72,-1"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, header, "72,x"))
        assertEquals("", facade.buildFactoryBlock(1L, 0.1f, 1.5f, "zz" + "00".repeat(71), "72"))
    }
}
