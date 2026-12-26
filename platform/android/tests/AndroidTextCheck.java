package dev.nativebit.android;

/** Runs once on the sample's Android worker, with its own shape cache. */
public final class AndroidTextCheck {
    private static final int HEADER = 5;
    private static final int LINE = 12;
    private static final float DENSITY = 2;
    private static final float WIDE = 512;
    private static final String PLAIN = "NativeBit 中文";

    private AndroidTextCheck() {}

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static float[] shape(AndroidText text, String value, float width) {
        float[] data = text.shape(value, 24, width, new int[0]);
        check(data != null && data.length >= HEADER && data[0] > 0 && data[1] == text.epoch()
                && data[2] > 0 && data[3] > 0, "Invalid shape header");
        int lines = (int) data[4];
        check(lines > 0 && data[4] == lines && data.length == HEADER + LINE * lines,
                "Invalid line count");
        int offset = 0;
        float baseline = 0;
        for (int i = HEADER; i < data.length; i += LINE) {
            int length = (int) data[i + 1];
            check(data[i] == offset && length > 0 && data[i + 1] == length && data[i + 2] == 0,
                    "Invalid UTF-16 line range");
            check(data[i + 3] > 0 && data[i + 7] > baseline, "Invalid line geometry");
            baseline = data[i + 7];
            offset += length;
        }
        check(offset == value.length(), "Incomplete paragraph");
        if (width == WIDE) check(lines == 1, "Unexpected line break");
        return data;
    }

    private static void pixels(AndroidText text, int id, boolean emoji) {
        int[] data = text.raster(id, 0, DENSITY);
        check(data != null && data.length >= 5 && data[2] > 0 && data[3] > 0,
                "Missing line bitmap");
        int count = data[2] * data[3];
        int color = 5 + (count + 3) / 4;
        check((data[4] == 0 || data[4] == 1) && data.length == color + data[4] * count,
                "Invalid raster planes");
        boolean coverage = false;
        boolean chromatic = false;
        for (int i = 0; i < count; i++) {
            int mask = (data[5 + i / 4] >>> (8 * (i % 4))) & 255;
            coverage |= mask != 0;
            if (data[4] == 0) continue;
            int pixel = data[color + i];
            int a = pixel >>> 24;
            int r = (pixel >>> 16) & 255;
            int g = (pixel >>> 8) & 255;
            int b = pixel & 255;
            check(emoji || a == 0, "Tintable text leaked into the color plane");
            check(r <= a && g <= a && b <= a, "Unpremultiplied color pixel");
            chromatic |= a > 0 && (r != g || g != b);
        }
        check(coverage, "Missing tintable coverage");
        check(!emoji || chromatic, "Missing colored emoji");
    }

    private static void cluster(AndroidText text, int id, int start, int end, boolean rtl) {
        float left = text.caret(id, 0, start);
        float right = text.caret(id, 0, end);
        check(rtl ? left > right : left < right, "Wrong caret direction");
        // Near the trailing edge, the nearest caret and the glyph under it differ.
        float x = left + (right - left) * 0.75f;
        check(text.hit(id, 0, x, false) == end, "Wrong nearest UTF-16 caret");
        check(text.hit(id, 0, x, true) == start, "Wrong UTF-16 grapheme start");
        float[] spans = text.spans(id, 0, start, end);
        check(spans != null && spans.length == 2 && spans[0] <= x && x < spans[1],
                "Grapheme missing from selection");
    }

    public static String run() {
        AndroidText text = new AndroidText();
        try {
            int epoch = text.configure(DENSITY, 1);
            check(epoch > 0 && text.configure(DENSITY, 1) == epoch, "Unstable font epoch");
            float[] plain = shape(text, PLAIN, WIDE);
            int id = (int) plain[0];
            pixels(text, id, false);

            String[] clusters = {"A", "e\u0301", "中", "😀", "👩‍💻", "Z"};
            int mixed = (int) shape(text, String.join("", clusters), WIDE)[0];
            pixels(text, mixed, true);
            int start = 0;
            for (String value : clusters) {
                cluster(text, mixed, start, start + value.length(), false);
                start += value.length();
            }
            int rtl = (int) shape(text, "שלום", WIDE)[0];
            cluster(text, rtl, 0, 1, true);
            pixels(text, rtl, false);

            String paragraph = "中文换行测试中文换行测试";
            float width = shape(text, paragraph, WIDE)[2];
            float[] wrapped = shape(text, paragraph, width / 3);
            check(wrapped[4] > 1, "Narrow paragraph did not wrap");
            float solid = shape(text, "A", WIDE)[2];
            for (String suffix : new String[]{"   ", "\u3000", "\u2003 "}) {
                float[] padded = shape(text, "A" + suffix, WIDE);
                check(Math.abs(padded[2] - solid) < .01f, "Wrapped width includes hanging spaces");
                check(text.caret((int) padded[0], 0, 1 + suffix.length()) > solid,
                        "Trailing space caret was lost");
            }
            check(text.shape("A   ", 24, WIDE, new int[]{16, 0})[2] > solid,
                    "No-wrap width lost trailing spaces");
            check(shape(text, "A\u2007", WIDE)[2] > solid, "Figure space should not hang");
            float rtlWidth = shape(text, "אב", WIDE)[2];
            float[] rtlPadded = shape(text, "אב   ", WIDE);
            check(Math.abs(rtlPadded[2] - rtlWidth) < .01f
                    && text.caret((int) rtlPadded[0], 0, 5) < 0, "RTL trailing spaces");

            int styled = (int) text.shape("A\n🌿\nB", 24, WIDE, new int[]{3, 0})[0];
            int[] top = text.raster(styled, 0, DENSITY);
            int[] middle = text.raster(styled, 1, DENSITY);
            int[] bottom = text.raster(styled, 2, DENSITY);
            check(top[4] == 0 && middle[4] == 1 && bottom[4] == 0
                    && top[1] < middle[1] && middle[1] < bottom[1], "Line raster isolation");
            check(text.raster(styled, 0, DENSITY * 2)[2] > top[2], "Raster ignored zoom");
            check(text.raster(styled, 0, DENSITY)[2] == top[2], "Zoom corrupted raster cache");
            float[] limited = text.shape("A\nB", 24, WIDE, new int[]{0, 1});
            check(limited[4] == 1 && limited[7] == 1, "Hidden line cut");
            try {
                text.shape(PLAIN, 24, WIDE, new int[]{32, 1});
                throw new AssertionError("Ignored unsupported ellipsis");
            } catch (IllegalArgumentException expected) {
                check(text.epoch() == epoch, "Style rejection changed the epoch");
            }

            text.accepted();
            int scaled = text.configure(DENSITY, 1.5f);
            check(scaled > epoch && scaled == text.epoch(), "Font scale did not advance epoch");
            float[] larger = shape(text, PLAIN, WIDE);
            check(larger[0] != id && larger[2] > plain[2], "Scaled shape reused old metrics");
            text.release(id, scaled);
            check(text.raster(id, 0, DENSITY) != null, "Wrong epoch released a live shape");
            text.release(id, epoch);
            check(text.raster(id, 0, DENSITY) == null, "Released shape still rasterizes");
            pixels(text, (int) larger[0], false);
            check(text.configure(3, 1.5f) > scaled, "Density did not advance epoch");
            check(text.raster((int) larger[0], 0, DENSITY) == null
                    && text.raster(mixed, 0, DENSITY) != null, "Superseded epoch lifetime");
            int current = (int) shape(text, PLAIN, WIDE)[0];
            text.accepted();
            check(text.raster(mixed, 0, DENSITY) == null && text.raster(current, 0, 3) != null,
                    "Old shapes survived an accepted epoch");
            return "AndroidText OK lines=" + (int) wrapped[4] + " clusters=" + clusters.length;
        } finally {
            text.clear();
        }
    }
}
