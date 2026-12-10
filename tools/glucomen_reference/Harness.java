import com.eveningoutpost.dexdrip.glucosemeter.glucomen.blocks.IndexBlock;
import com.eveningoutpost.dexdrip.glucosemeter.glucomen.blocks.RecordBlock;
import com.eveningoutpost.dexdrip.glucosemeter.glucomen.blocks.SerialBlock;
import com.eveningoutpost.dexdrip.glucosemeter.glucomen.st.T5StRead;

import java.lang.reflect.Field;
import java.util.TimeZone;

/** Prints what the unchanged xDrip+ GlucoMen parsers make of fixed frames (lombok removed, JoH/Unitized stubbed). */
public class Harness {
    static String hex(byte[] b) {
        StringBuilder s = new StringBuilder();
        for (byte x : b) s.append(String.format("%02X", x & 0xff));
        return s.toString();
    }

    static byte[] fromHex(String h) {
        byte[] b = new byte[h.length() / 2];
        for (int i = 0; i < b.length; i++) b[i] = (byte) Integer.parseInt(h.substring(2 * i, 2 * i + 2), 16);
        return b;
    }

    static int f(Object o, String name) throws Exception {
        Field fld = o.getClass().getDeclaredField(name);
        fld.setAccessible(true);
        return fld.getInt(o);
    }

    static boolean fb(Object o, String name) throws Exception {
        Field fld = o.getClass().getDeclaredField(name);
        fld.setAccessible(true);
        return fld.getBoolean(o);
    }

    /** flag + 8 data bytes: d0 = mgdl<<7 | control<<6 | (year-2000), d1 = month<<4 | low, d2/d3 = LE (day | hour<<5 | min<<10), d4, d5, d6 = mmol*10. */
    static byte[] frame(boolean mgdl, boolean control, int year, int month, int low, int day, int hour, int min, int d4, int d5, int d6, Integer check) {
        int d0 = (mgdl ? 0x80 : 0) | (control ? 0x40 : 0) | ((year - 2000) & 0x3F);
        int d1 = ((month & 0x0F) << 4) | (low & 0x0F);
        int w = (day & 0x1F) | ((hour & 0x1F) << 5) | ((min & 0x3F) << 10);
        byte[] b = new byte[9];
        b[0] = 0;
        b[1] = (byte) d0;
        b[2] = (byte) d1;
        b[3] = (byte) (w & 0xFF);
        b[4] = (byte) ((w >> 8) & 0xFF);
        b[5] = (byte) d4;
        b[6] = (byte) d5;
        b[7] = (byte) d6;
        b[8] = (byte) (check == null ? 0 : check);
        return b;
    }

    static void record(String label, byte[] raw, boolean fixCheck) throws Exception {
        RecordBlock r = RecordBlock.parse(raw);
        if (fixCheck) {
            raw[8] = (byte) f(r, "computedCheckDigit");
            r = RecordBlock.parse(raw);
        }
        System.out.println("RECORD|" + label + "|" + hex(raw)
                + "|mgdl=" + fb(r, "mgdl") + "|control=" + fb(r, "control")
                + "|year=" + f(r, "year") + "|month=" + f(r, "month") + "|day=" + f(r, "day")
                + "|hour=" + f(r, "hour") + "|min=" + f(r, "min")
                + "|mmol=" + r.mmolValue + "|check=" + f(r, "checkDigit") + "|computed=" + f(r, "computedCheckDigit")
                + "|okay=" + r.isOkay() + "|usable=" + r.isUsable() + "|usableKetone=" + r.isUsableKetone()
                + "|mgdlValue=" + r.getMgDlValue() + "|ts=" + (r.getTimestamp() / 1000));
    }

    public static void main(String[] args) throws Exception {
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"));
        // a good record, then one field at a time
        record("good", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("good-low-nibble-flags", frame(false, false, 2025, 12, 0x5, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("good-zero-unknown", frame(false, false, 2024, 2, 0, 29, 23, 59, 0, 0, 101, null), true);
        record("good-max-mmol", frame(false, false, 2026, 7, 0, 31, 0, 0, 0xFF, 0xFF, 255, null), true);
        record("control", frame(false, true, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("mgdl", frame(true, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("bad-check", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 55, 0x00), false);
        record("month-0", frame(false, false, 2025, 0, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("month-13", frame(false, false, 2025, 13, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("day-0", frame(false, false, 2025, 12, 0, 0, 9, 41, 0x12, 0x34, 55, null), true);
        record("hour-24", frame(false, false, 2025, 12, 0, 8, 24, 41, 0x12, 0x34, 55, null), true);
        record("min-60", frame(false, false, 2025, 12, 0, 8, 9, 60, 0x12, 0x34, 55, null), true);
        record("mmol-0", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 0, null), true);
        record("mmol-0.9", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 9, null), true);
        record("mmol-1.0", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 10, null), true);
        record("mmol-1.1", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x12, 0x34, 11, null), true);
        record("year-2021", frame(false, false, 2021, 12, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("year-2022", frame(false, false, 2022, 1, 0, 8, 9, 41, 0x12, 0x34, 55, null), true);
        record("unknown-d4-weighted", frame(false, false, 2025, 12, 0, 8, 9, 41, 0x01, 0x00, 55, null), true);
        record("unknown-d4-high", frame(false, false, 2025, 12, 0, 8, 9, 41, 0xC8, 0x00, 55, null), true);
        record("ketone-2.4", frame(false, false, 2025, 11, 0, 30, 18, 5, 0x00, 0x00, 24, null), true);

        // index block: flag + 4 data bytes (records BE u16, ketone u8, memory state u8)
        String[] idx = {"012C0500", "00000000", "03E8000A", "00C810A0", "00C81002", "00C81008", "00C81020", "00C81080", "00C81000", "FFFFFFFF"};
        for (String d : idx) {
            byte[] raw = fromHex("00" + d);
            IndexBlock i = IndexBlock.parse(raw);
            System.out.println("INDEX|" + hex(raw) + "|status=" + f(i, "status") + "|glucose=" + i.glucoseRecords + "|ketone=" + i.ketoneRecords
                    + "|memoryState=" + f(i, "memoryState") + "|glucoseFull=" + i.glucoseMemoryFull() + "|ketoneFull=" + i.ketoneMemoryFull());
        }
        System.out.println("INDEX|short|" + IndexBlock.parse(null));

        // serial block: flag + 8 data bytes, reversed, NULs removed
        String[] ser = {"00" + hex("54321CBA".getBytes()), "00" + "0000" + hex("4321CBA".getBytes()).substring(0, 12), "00" + hex("ABCD".getBytes()) + "00000000",
                "00" + hex("AB".getBytes()) + "000000000000", "00" + "0000000000000000", "00" + hex("12345678".getBytes()), "0001020304"};
        for (String d : ser) {
            byte[] raw = fromHex(d);
            SerialBlock s = SerialBlock.parse(raw);
            System.out.println("SERIAL|" + hex(raw) + "|" + (s == null ? "null" : s.serial));
        }
        System.out.println("SERIAL|null|" + SerialBlock.parse(null));

        // read command
        int[][] cmds = {{6, 2}, {8, 1}, {209, 2}, {211, 2}, {9, 2}, {9 + 2 * 49, 2}, {209 + 2 * 999, 2}, {0x1234, 5}, {0, 0}, {65535, 65536}};
        for (int[] c : cmds) {
            System.out.println("READ|" + c[0] + "|" + c[1] + "|" + hex(new T5StRead(c[0], c[1]).encode()));
        }
    }
}
