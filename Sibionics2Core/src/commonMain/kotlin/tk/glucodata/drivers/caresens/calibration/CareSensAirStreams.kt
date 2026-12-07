/*
 * This file is part of the xDripSwift Sibionics fork.
 *
 * Big-endian stand-ins for the java.io data streams that JugglucoNG's CareSens Air state
 * serialisation (CareSensAirCalibrationState.toBytes, format 11) is written against, so the
 * vendored engine compiles in Kotlin common code for the iOS targets. The byte layout is the one
 * DataOutputStream / DataInputStream produce.
 */

package tk.glucodata.drivers.caresens.calibration

class CareSensAirDataOutput {
    private val bytes = ArrayList<Byte>()

    fun writeInt(value: Int) {
        for (shift in 24 downTo 0 step 8) bytes.add((value ushr shift).toByte())
    }

    fun writeLong(value: Long) {
        for (shift in 56 downTo 0 step 8) bytes.add((value ushr shift).toByte())
    }

    // DataOutputStream.writeDouble canonicalises NaN, as Double.toBits does.
    fun writeDouble(value: Double) = writeLong(value.toBits())

    fun writeByte(value: Int) {
        bytes.add(value.toByte())
    }

    fun writeBoolean(value: Boolean) {
        bytes.add(if (value) 1 else 0)
    }

    fun write(value: ByteArray) {
        for (byte in value) bytes.add(byte)
    }

    fun toByteArray(): ByteArray = bytes.toByteArray()
}

class CareSensAirDataInput(private val bytes: ByteArray) {
    private var offset = 0

    fun available(): Int = bytes.size - offset

    /** One byte (0..255), or -1 at the end of the data, like InputStream.read. */
    fun read(): Int = if (offset < bytes.size) bytes[offset++].toInt() and 0xff else -1

    private fun readByte(): Int {
        val value = read()
        check(value >= 0) { "Truncated CareSens Air state" }
        return value
    }

    fun readUnsignedByte(): Int = readByte()

    fun readBoolean(): Boolean = readByte() != 0

    fun readInt(): Int = (readByte() shl 24) or (readByte() shl 16) or (readByte() shl 8) or readByte()

    fun readLong(): Long = (readInt().toLong() shl 32) or (readInt().toLong() and 0xffffffffL)

    fun readDouble(): Double = Double.fromBits(readLong())

    fun readFully(destination: ByteArray) {
        check(destination.size <= available()) { "Truncated CareSens Air state" }
        bytes.copyInto(destination, 0, offset, offset + destination.size)
        offset += destination.size
    }
}
