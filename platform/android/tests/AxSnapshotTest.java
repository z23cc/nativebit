package dev.nativebit.android;

import dev.nativebit.android.AxSnapshot.Node;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

public final class AxSnapshotTest {
    private static final int REV = 17;
    private static final int HEADER = 32;
    private static final int RECORD = 72;
    private static final int FIELD = HEADER + 2 * RECORD;
    private static final int BUTTON = HEADER + 3 * RECORD;
    private static final int POOL = HEADER + 5 * RECORD;
    private static final int FIELD_FLAGS = 1 | 2 | 8 | 16; // Enabled, focused, settable, inline.
    private static final long FIELD_ID = 0x12345678_abcdef01L;

    private static ByteBuffer packet(int count, int focus, int poolBytes) {
        int pool = HEADER + count * RECORD;
        ByteBuffer b = ByteBuffer.allocate(pool + poolBytes).order(ByteOrder.LITTLE_ENDIAN);
        return b.putInt(0x5841424e).putShort((short) 7).putShort((short) HEADER)
                .putInt(93).putInt(focus).putInt(count).putInt(pool).putInt(b.capacity()).putInt(REV);
    }

    private static ByteBuffer profile() {
        // Signal writes labels first, then values. Offsets are bytes and lengths are UTF-16 units.
        byte[] pool = "Profile昵称SavePublicA🚀山".getBytes(StandardCharsets.UTF_16LE);
        ByteBuffer b = packet(5, 2, pool.length);
        b.putLong(1).putInt(-1).putInt(1).putFloat(0).putFloat(-4).putFloat(320).putFloat(240);
        b.putInt(HEADER + 56, 1).putInt(HEADER + 60, -1);
        b.position(HEADER + RECORD);
        b.putLong(2).putInt(0).putInt(34).putFloat(10).putFloat(8).putFloat(300).putFloat(32);
        b.putInt(0).putInt(7);
        b.putInt(HEADER + RECORD + 56, 1).putInt(HEADER + RECORD + 60, 2);
        b.position(FIELD);
        b.putLong(FIELD_ID).putInt(0).putInt(3).putFloat(10.5f).putFloat(50).putFloat(200).putFloat(40);
        b.putInt(14).putInt(2).putInt(38).putInt(4).putInt(1).putInt(2);
        b.putInt(FIELD_FLAGS).putInt(-1).putInt(0).putInt(4);
        b.putLong(4).putInt(0).putInt(2).putFloat(220).putFloat(50).putFloat(90).putFloat(40);
        b.putInt(18).putInt(4);
        b.putInt(BUTTON + 56, 5).putInt(BUTTON + 60, -1);
        b.position(BUTTON + RECORD);
        b.putLong(5).putInt(0).putInt(5).putFloat(10).putFloat(100).putFloat(200).putFloat(24);
        b.putInt(26).putInt(6);
        b.putInt(BUTTON + RECORD + 56, 1).putInt(BUTTON + RECORD + 60, -1);
        return b.position(POOL).put(pool);
    }

    private static void validSnapshot() {
        AxSnapshot empty = AxSnapshot.decode(packet(0, -1, 0).array(), REV);
        if (empty.focus() != -1 || !empty.nodes().isEmpty()) throw new AssertionError(empty);
        byte[] bytes = profile().array();
        AxSnapshot snapshot = AxSnapshot.decode(bytes, REV);
        Arrays.fill(bytes, (byte) 0);
        List<Node> expected = List.of(
                new Node(1, -1, 1, 0, -4, 320, 240, "", "", 0, 0, 1),
                new Node(2, 0, 34, 10, 8, 300, 32, "Profile", "", 0, 0, 1),
                new Node(FIELD_ID, 0, 3, 10.5f, 50, 200, 40, "昵称", "A🚀山", 1, 2, FIELD_FLAGS),
                new Node(4, 0, 2, 220, 50, 90, 40, "Save", "", 0, 0, 5),
                new Node(5, 0, 5, 10, 100, 200, 24, "Public", "", 0, 0, 1));
        if (snapshot.rev() != REV || snapshot.frame() != 93 || snapshot.focus() != 2
                || !snapshot.nodes().equals(expected)) throw new AssertionError(snapshot);
        ArrayList<Node> source = new ArrayList<>(expected);
        AxSnapshot copy = new AxSnapshot(REV, 93, 2, source);
        source.clear();
        if (!copy.equals(snapshot)) throw new AssertionError("Retained caller list");
        try {
            snapshot.nodes().clear();
            throw new AssertionError("Mutable nodes");
        } catch (UnsupportedOperationException expectedFailure) {
            // Read-only snapshot.
        }
    }

    private static void reject(String name, byte[] bytes, int rev) {
        try {
            AxSnapshot.decode(bytes, rev);
            throw new AssertionError("Accepted " + name);
        } catch (IllegalArgumentException expected) {
            // Other exceptions must fail the test.
        }
    }

    private static void reject(String name, ByteBuffer b) {
        reject(name, b.array(), REV);
    }

    private static void headers() {
        byte[] bytes = profile().array();
        reject("null packet", null, REV);
        reject("wrong revision", bytes, REV + 1);
        reject("zero revision", profile().putInt(28, 0).array(), 0);
        reject("truncated tree", profile().putInt(28, REV | 0x80000000));
        reject("truncated strings", profile().putInt(28, REV | 0x40000000));
        int flaggedRev = REV | 0x40000000;
        reject("matching truncated revision", profile().putInt(28, flaggedRev).array(), flaggedRev);
        reject("short header", new byte[HEADER - 1], REV);
        reject("magic", profile().putInt(0, 0));
        reject("version", profile().putShort(4, (short) 5));
        reject("header size", profile().putShort(6, (short) 31));
        reject("short records", profile().putInt(16, 6).putInt(20, POOL + RECORD));
        reject("overflowing record size", profile().putInt(16, 0x20000005));
        reject("pool in records", profile().putInt(20, POOL - 2));
        reject("unexpected extension bytes", packet(0, -1, 8).putInt(20, HEADER + 8));
        reject("wrong total", profile().putInt(24, bytes.length - 2));
        reject("odd pool", packet(0, -1, 1));
        reject("oversize pool", packet(0, -1, 4_194_306));
        reject("focus outside tree", profile().putInt(12, 5));
        reject("missing focus index", profile().putInt(12, -1));
        reject("wrong focus index", profile().putInt(12, 3));
        reject("two focused nodes", profile().putInt(BUTTON + 56, 7));
    }

    private static void records() {
        reject("zero id", profile().putLong(FIELD, 0));
        reject("duplicate id", profile().putLong(BUTTON, FIELD_ID));
        reject("negative parent", profile().putInt(FIELD + 8, -2));
        reject("self parent", profile().putInt(FIELD + 8, 2));
        reject("forward parent", profile().putInt(FIELD + 8, 3));
        reject("unsupported TextArea", profile().putInt(FIELD + 12, 4));
        reject("unknown role", profile().putInt(BUTTON + 12, 99));
        int headingLevel = HEADER + RECORD + 60;
        for (int level : new int[] {1, 2}) {
            AxSnapshot snapshot = AxSnapshot.decode(profile().putInt(headingLevel, level).array(), REV);
            if (snapshot.nodes().get(1).role() != 34) throw new AssertionError("Heading level " + level);
        }
        reject("negative heading level", profile().putInt(headingLevel, -1));
        reject("zero heading level", profile().putInt(headingLevel, 0));
        reject("NaN x", profile().putFloat(FIELD + 16, Float.NaN));
        reject("infinite y", profile().putFloat(FIELD + 20, Float.NEGATIVE_INFINITY));
        reject("negative width", profile().putFloat(FIELD + 24, -1));
        reject("negative height", profile().putFloat(FIELD + 28, -1));
        reject("unknown flag", profile().putInt(BUTTON + 56, 0x80000005));
        reject("checked button", profile().putInt(BUTTON + 56, 5 | 64));
        reject("invalid current state", profile().putInt(BUTTON + 56, 5 | 0x1c000));
        reject("placeholder flag", profile().putInt(FIELD + 56, FIELD_FLAGS | 0x80000));
        reject("shortcut flag", profile().putInt(BUTTON + 56, 5 | 0x100000));
        ByteBuffer extended = packet(1, -1, 10).putInt(20, HEADER + RECORD + 8);
        extended.putLong(1).putInt(-1).putInt(3).putInt(HEADER + 56, 1 | 0x80000)
                .putInt(HEADER + 60, -1).position(HEADER + RECORD);
        reject("placeholder extension", extended.putInt(0).putInt(1).putChar('?'));
        reject("negative selection", profile().putInt(FIELD + 48, -1));
        reject("negative length", profile().putInt(FIELD + 52, -1));
        reject("selection past end", profile().putInt(FIELD + 52, 4));
        reject("selection overflow", profile().putInt(FIELD + 52, Integer.MAX_VALUE));
        reject("start inside surrogate pair", profile().putInt(FIELD + 48, 2));
        reject("end inside surrogate pair", profile().putInt(FIELD + 52, 1));
    }

    private static void strings() {
        reject("unaligned label", profile().putInt(FIELD + 32, 13));
        reject("negative label offset", profile().putInt(FIELD + 32, -2));
        reject("label past end", profile().putInt(FIELD + 32, 44));
        reject("label length overflow", profile().putInt(FIELD + 36, 0x80000002));
        reject("unaligned value", profile().putInt(FIELD + 40, 37));
        reject("value past end", profile().putInt(FIELD + 40, 40));
        reject("wrong total units", profile().putInt(FIELD + 68, 5));
        reject("empty mode with value", profile().putInt(FIELD + 56, FIELD_FLAGS & ~16));
        reject("nonzero empty value offset", profile().putInt(BUTTON + 40, 2));
        for (int mode : new int[] {32, 48}) {
            reject("non-inline mode " + mode, profile().putInt(FIELD + 40, 0).putInt(FIELD + 44, 0)
                    .putInt(FIELD + 56, (FIELD_FLAGS & ~16) | mode));
        }
        reject("unpaired low surrogate in label", profile().putChar(POOL, '\udc00'));
        reject("unpaired high surrogate in value", profile().putChar(POOL + 44, '\ud800'));
    }

    private static ByteBuffer fields(int count, int units) {
        ByteBuffer b = packet(count, -1, units * 2);
        for (int i = 0; i < count; i++) {
            b.position(HEADER + i * RECORD);
            b.putLong(i + 1).putInt(i == 0 ? -1 : 0).putInt(3);
            b.position(HEADER + i * RECORD + 44);
            b.putInt(units).putInt(0).putInt(0).putInt(1 | 8 | 16).putInt(-1).putInt(0).putInt(units);
        }
        while (b.hasRemaining()) b.putChar('界');
        return b;
    }

    private static void limits() {
        AxSnapshot full = AxSnapshot.decode(fields(1, 32_768).array(), REV);
        if (full.focus() != -1 || full.nodes().get(0).value().length() != 32_768) {
            throw new AssertionError("Maximum inline value");
        }
        reject("oversize inline value", fields(1, 32_769));
        reject("oversize label", packet(1, -1, 514).putLong(1).putInt(-1).putInt(5)
                .putInt(HEADER + 36, 257).putInt(HEADER + 60, -1));
        // Individually valid spans sharing just 64 KiB would expand past the 4 MiB budget.
        reject("repeated value spans", fields(65, 32_768));
    }

    public static void main(String[] args) {
        validSnapshot();
        headers();
        records();
        strings();
        limits();
        System.out.println("AxSnapshotTest passed");
    }
}
