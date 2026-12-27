package dev.nativebit.android;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;

/** The inline, extension-free subset of Signal NBAX v7. */
record AxSnapshot(int rev, int frame, int focus, List<Node> nodes, float scrollY, float maxY) {
    AxSnapshot(int rev, int frame, int focus, List<Node> nodes) {
        this(rev, frame, focus, nodes, 0, 0);
    }

    record Node(long id, int parent, int role, float x, float y, float width, float height,
                String label, String value, int start, int length, int flags) {}

    AxSnapshot {
        if (!Float.isFinite(scrollY) || !Float.isFinite(maxY) || scrollY < 0 || scrollY > maxY)
            throw new IllegalArgumentException("Invalid scroll range");
        nodes = List.copyOf(nodes);
    }

    private static final int HEADER = 32;
    private static final int RECORD = 72;
    private static final int HEADING = 34;
    private static final int ENABLED = 1, FOCUSED = 2, PRESS = 4, SETTABLE = 8, INLINE = 16;
    private static final int INVALID = 2048, CURRENT = 0x1c000, SECURE = 0x40000, NAMED = 0x200000;

    static AxSnapshot decode(byte[] packet, int expectedRev) {
        return decode(packet, expectedRev, 0, 0);
    }

    static AxSnapshot decode(byte[] packet, int expectedRev, float scrollY, float maxY) {
        if (packet == null || packet.length < HEADER || packet.length > 16_777_216) {
            throw new IllegalArgumentException("Invalid NBAX size");
        }
        ByteBuffer data = ByteBuffer.wrap(packet).order(ByteOrder.LITTLE_ENDIAN);
        if (data.getInt(0) != 0x5841424e || data.getShort(4) != 7 || data.getShort(6) != HEADER) {
            throw new IllegalArgumentException("Expected NBAX v7");
        }
        int frame = data.getInt(8);
        int focus = data.getInt(12);
        int count = data.getInt(16);
        int pool = data.getInt(20);
        int rev = data.getInt(28);
        if (rev <= 0 || rev > 0x3fffffff || rev != expectedRev) {
            throw new IllegalArgumentException("Invalid or truncated NBAX revision");
        }
        if (count < 0 || count > 174_761 || focus < -1 || focus >= count
                || pool != HEADER + RECORD * count || pool > packet.length
                || data.getInt(24) != packet.length || (packet.length & 1) != 0
                || packet.length - pool > 4_194_304) {
            throw new IllegalArgumentException("Invalid NBAX layout or focus");
        }

        var nodes = new ArrayList<Node>(count);
        var ids = new HashSet<Long>();
        int remaining = (packet.length - pool) / 2;
        for (int i = 0; i < count; i++) {
            int base = HEADER + i * RECORD;
            long id = data.getLong(base);
            int parent = data.getInt(base + 8);
            int role = data.getInt(base + 12);
            if (role == HEADING && data.getInt(base + 60) < 1) {
                throw new IllegalArgumentException("Invalid NBAX heading level");
            }
            if (id == 0 || !ids.add(id) || parent < -1 || parent >= i) {
                throw new IllegalArgumentException("Invalid NBAX identity or parent");
            }
            float x = data.getFloat(base + 16);
            float y = data.getFloat(base + 20);
            float width = data.getFloat(base + 24);
            float height = data.getFloat(base + 28);
            if (!Float.isFinite(x) || !Float.isFinite(y) || !Float.isFinite(width)
                    || !Float.isFinite(height) || width < 0 || height < 0) {
                throw new IllegalArgumentException("Invalid NBAX rectangle");
            }

            int labelOffset = data.getInt(base + 32);
            int labelUnits = data.getInt(base + 36);
            int valueOffset = data.getInt(base + 40);
            int valueUnits = data.getInt(base + 44);
            int start = data.getInt(base + 48);
            int length = data.getInt(base + 52);
            int flags = data.getInt(base + 56);
            int total = data.getInt(base + 68);
            if ((flags & ~allowedFlags(role)) != 0 || (flags & CURRENT) > 0x10000
                    || ((flags & FOCUSED) != 0) != (i == focus)) {
                throw new IllegalArgumentException("Invalid NBAX flags");
            }
            // Signal appends each string once. Charge repeated references before allocating.
            if (labelUnits < 0 || labelUnits > 256 || valueUnits < 0 || valueUnits > 32_768
                    || labelUnits + valueUnits > remaining || total != valueUnits
                    || ((flags & INLINE) != 0) != (valueUnits > 0)
                    || (valueUnits == 0 && valueOffset != 0)) {
                throw new IllegalArgumentException("Invalid NBAX string sizes or mode");
            }
            remaining -= labelUnits + valueUnits;
            String label = readString(data, pool, labelOffset, labelUnits);
            String value = readString(data, pool, valueOffset, valueUnits);
            if (start < 0 || length < 0 || start > total - length
                    || splitsPair(value, start) || splitsPair(value, start + length)) {
                throw new IllegalArgumentException("Invalid NBAX selection");
            }
            nodes.add(new Node(id, parent, role, x, y, width, height,
                    label, value, start, length, flags));
        }
        return new AxSnapshot(rev, frame, focus, nodes, scrollY, maxY);
    }

    private static int allowedFlags(int role) {
        int common = ENABLED | FOCUSED | PRESS | SETTABLE | INLINE;
        return switch (role) {
            case 1 -> common; // Group
            case 2 -> common | CURRENT | NAMED; // Button
            case 3 -> common | INVALID | SECURE; // TextField
            case 5 -> common | CURRENT; // StaticText
            case HEADING -> ENABLED;
            default -> throw new IllegalArgumentException("Unsupported NBAX role");
        };
    }

    private static String readString(ByteBuffer data, int pool, int offset, int units) {
        if (offset < 0 || (offset & 1) != 0 || offset > data.limit() - pool - units * 2) {
            throw new IllegalArgumentException("Invalid NBAX string span");
        }
        if (units == 0) return "";
        try {
            return StandardCharsets.UTF_16LE.newDecoder()
                    .decode(ByteBuffer.wrap(data.array(), pool + offset, units * 2)).toString();
        } catch (CharacterCodingException e) {
            throw new IllegalArgumentException("Invalid NBAX UTF-16", e);
        }
    }

    static boolean splitsPair(String value, int index) {
        return index < value.length() && Character.isLowSurrogate(value.charAt(index));
    }
}
