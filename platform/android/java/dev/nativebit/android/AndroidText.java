package dev.nativebit.android;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.icu.text.BreakIterator;
import android.text.Layout;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.StaticLayout;
import android.text.TextDirectionHeuristics;
import android.text.TextPaint;
import android.text.style.TypefaceSpan;
import android.util.SparseArray;

import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Locale;

// Owned by the serial runtime worker. No Activity, display or Surface references.
final class AndroidText {
    // Keep Android's integer line metrics stable across display and frame scale changes.
    private static final float UNITS = 8;
    private static final int EXACT = 0xffffff;
    private static final int MAX_WIDTH = 1 << 22;
    private static final int MAX_PIXELS = 2 << 20;
    private static final int CACHE_WORDS = 4 << 20;
    private final SparseArray<Shape> shapes = new SparseArray<>();
    private final LinkedHashMap<Line, int[]> cache = new LinkedHashMap<>(64, .75f, true);
    private int cachedWords;
    private int liveUnits;
    private int nextId = 1;
    private int epoch = 1;
    private int acceptedEpoch;
    private float density = 1;
    private float fontScale = 1;

    private static void require(boolean ok, String message) {
        if (!ok) throw new IllegalArgumentException(message);
    }

    int configure(float density, float fontScale) {
        require(Float.isFinite(density) && density > 0 && Float.isFinite(fontScale)
                && fontScale > 0, "Invalid text configuration");
        if (density != this.density || fontScale != this.fontScale) {
            require(epoch < EXACT, "Font epoch exhausted");
            // A second change can supersede an epoch before any frame uses it.
            discardExcept(acceptedEpoch);
            this.density = density;
            this.fontScale = fontScale;
            epoch++;
        }
        return epoch;
    }

    int epoch() {
        return epoch;
    }

    void accepted() {
        if (acceptedEpoch == epoch) return;
        // NeedReshape forgets old IDs without sending release callbacks.
        acceptedEpoch = epoch;
        discardExcept(epoch);
    }

    private void discardExcept(int keep) {
        for (int i = shapes.size() - 1; i >= 0; --i) {
            int owner = shapes.valueAt(i).epoch;
            if (owner != keep) release(shapes.keyAt(i), owner);
        }
    }

    private static Typeface face(int bits) {
        require((bits & ~15) == 0, "Unsupported font family, color or inline box");
        return Typeface.create((bits & 8) == 0 ? Typeface.DEFAULT : Typeface.MONOSPACE,
                400 + (bits & 3) * 100, (bits & 4) != 0);
    }

    private static CharSequence style(String text, int[] words) {
        if (words.length == 0) return text;
        require(words.length >= 2 && words.length <= 2 + 4096 * 5
                && (words.length - 2) % 5 == 0 && words[1] >= 0, "Invalid style header");
        require((words[0] & ~0x19f) == 0 && (words[0] & 0x180) != 0x180,
                "Unsupported ellipsis, letter spacing, direction or app font");
        if (words.length == 2) return text;
        SpannableString result = new SpannableString(text);
        int previous = 0;
        for (int i = 2; i < words.length; i += 5) {
            int start = words[i], end = words[i + 1];
            require(previous <= start && start < end && end <= text.length()
                    && !Character.isLowSurrogate(text.charAt(start))
                    && (end == text.length() || !Character.isLowSurrogate(text.charAt(end))),
                    "Invalid style range");
            require(Float.intBitsToFloat(words[i + 3]) == 1, "Unsupported run size");
            result.setSpan(new TypefaceSpan(face(words[i + 2])), start, end,
                    Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            previous = end;
        }
        return result;
    }

    private static final class Line {
        final int start, end;
        final float origin, width;
        float cachedScale;

        // Match nb_blank_hangs, including its non-breaking space exceptions.
        private static boolean hangs(char c) {
            return c == ' ' || (c >= 9 && c <= 13) || c == 0x1680
                    || (c >= 0x2000 && c <= 0x200b && c != 0x2007)
                    || c == 0x2028 || c == 0x2029 || c == 0x205f || c == 0x3000;
        }

        Line(StaticLayout layout, int index, boolean wrap, float[] bounds) {
            start = layout.getLineStart(index);
            int limit = layout.getLineEnd(index);
            CharSequence text = layout.getText();
            if (limit > start && text.charAt(limit - 1) == '\n') {
                limit--;
                if (limit > start && text.charAt(limit - 1) == '\r') limit--;
            }
            end = limit;
            float measured = layout.getLineWidth(index);
            if (wrap) {
                for (int i = end - 1; i >= start && hangs(text.charAt(i)); --i) {
                    measured -= bounds[i * 4 + 2] - bounds[i * 4];
                }
            }
            width = Math.max(0, measured);
            origin = layout.getParagraphDirection(index) < 0 ? layout.getWidth() - width : 0;
        }
    }

    private static final class Shape {
        final int epoch;
        final StaticLayout layout;
        final Line[] lines;
        final float[] bounds;
        final int[] breaks;
        final float pad;

        Shape(int epoch, StaticLayout layout, String text, boolean wrap, int count) {
            this.epoch = epoch;
            this.layout = layout;
            pad = layout.getPaint().getTextSize();
            lines = new Line[count];
            // Android supplies visual extents, including both sides of a bidi boundary.
            bounds = new float[4 * text.length()];
            if (!text.isEmpty()) layout.fillCharacterBounds(0, text.length(), bounds, 0);
            for (int i = 0; i < count; i++) lines[i] = new Line(layout, i, wrap, bounds);
            BreakIterator it = BreakIterator.getCharacterInstance(Locale.ROOT);
            it.setText(text);
            int[] offsets = new int[text.length() + 1];
            int n = 0;
            for (int i = it.first(); i != BreakIterator.DONE; i = it.next()) offsets[n++] = i;
            breaks = Arrays.copyOf(offsets, n);
        }

        int boundary(int offset) {
            int i = Arrays.binarySearch(breaks, offset);
            return i >= 0 ? i : -i - 2;
        }
    }

    float[] shape(String text, float fontSizePt, float maxWidthPt, int[] words) {
        require(text != null && text.length() <= 65536 && words != null
                && Float.isFinite(maxWidthPt), "Invalid text or width");
        require(nextId <= EXACT, "Shape IDs exhausted");
        require(shapes.size() < 8192 && liveUnits + text.length() <= 524288,
                "Too many live text shapes");
        float size = fontSizePt * fontScale * UNITS;
        require(size > 0 && size <= 4096, "Invalid scaled font size");
        CharSequence styled = style(text, words);
        int flags = words.length == 0 ? 0 : words[0];
        int limit = words.length == 0 ? 0 : words[1];
        TextPaint paint = new TextPaint(Paint.ANTI_ALIAS_FLAG | Paint.SUBPIXEL_TEXT_FLAG
                | Paint.LINEAR_TEXT_FLAG);
        paint.setTextSize(size);
        paint.setTypeface(face(flags & 15));
        boolean wrap = (flags & 16) == 0 && maxWidthPt >= 0;
        int width = wrap ? Math.max(1, (int) Math.floor(maxWidthPt * UNITS))
                : (int) Math.ceil(Layout.getDesiredWidth(styled, paint) + 1);
        require(width <= MAX_WIDTH, "Paragraph too wide");
        StaticLayout layout = StaticLayout.Builder.obtain(styled, 0, text.length(), paint, width)
                .setTextDirection((flags & 128) != 0 ? TextDirectionHeuristics.LTR
                        : (flags & 256) != 0 ? TextDirectionHeuristics.RTL
                        : TextDirectionHeuristics.FIRSTSTRONG_LTR)
                .setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
                .setIncludePad(false).setUseLineSpacingFromFallbacks(true).build();
        int count = limit == 0 ? layout.getLineCount() : Math.min(limit, layout.getLineCount());
        require(count <= 8192 && layout.getLineBottom(count - 1) <= EXACT, "Paragraph too tall");
        Shape s = new Shape(epoch, layout, text, wrap, count);
        float[] out = new float[5 + 12 * count];
        out[0] = nextId;
        out[1] = epoch;
        out[3] = layout.getLineBottom(count - 1) / UNITS;
        out[4] = count;
        for (int i = 0; i < count; i++) {
            Line line = s.lines[i];
            require(wrap || line.end == text.length() || text.charAt(line.end) == '\n'
                    || text.charAt(line.end) == '\r', "Unexpected break in unwrapped text");
            int p = 5 + 12 * i;
            out[p] = line.start;
            out[p + 1] = line.end - line.start;
            out[p + 2] = i + 1 == count && count < layout.getLineCount() ? 1 : 0;
            out[p + 3] = line.width / UNITS;
            out[2] = Math.max(out[2], out[p + 3]);
            out[p + 4] = -layout.getLineAscent(i) / UNITS;
            out[p + 5] = layout.getLineDescent(i) / UNITS;
            out[p + 7] = layout.getLineBaseline(i) / UNITS;
            out[p + 8] = -s.pad / UNITS;
            out[p + 9] = -out[p + 4] - s.pad / UNITS;
            out[p + 10] = out[p + 3] + s.pad / UNITS;
            out[p + 11] = out[p + 5] + s.pad / UNITS;
        }
        shapes.put(nextId++, s);
        liveUnits += text.length();
        return out;
    }

    float caret(int id, int index, int offset) {
        Shape s = shapes.get(id);
        if (s == null) return Float.NaN;
        Line line = s.lines[index];
        offset = Math.max(line.start, Math.min(line.end, offset));
        if (line.start == line.end) return 0;
        if (offset == line.end && s.layout.getLineStart(index + 1) == offset) {
            // PrimaryHorizontal would resolve a soft break on the following line.
            return s.layout.getParagraphDirection(index) < 0
                    ? (line.width - s.layout.getLineWidth(index)) / UNITS
                    : s.layout.getLineWidth(index) / UNITS;
        }
        return (s.layout.getPrimaryHorizontal(s.breaks[s.boundary(offset)]) - line.origin) / UNITS;
    }

    int hit(int id, int index, float xPt, boolean glyph) {
        Shape s = shapes.get(id);
        if (s == null) return -1;
        require(Float.isFinite(xPt), "Invalid hit position");
        Line line = s.lines[index];
        float x = xPt * UNITS + line.origin;
        float best = Float.POSITIVE_INFINITY;
        int result = line.start;
        for (int i = s.boundary(line.start); s.breaks[i] < line.end; i++) {
            int start = Math.max(line.start, s.breaks[i]);
            int end = Math.min(line.end, s.breaks[i + 1]);
            float left = Float.POSITIVE_INFINITY, right = Float.NEGATIVE_INFINITY;
            for (int j = start; j < end; j++) {
                left = Math.min(left, s.bounds[4 * j]);
                right = Math.max(right, s.bounds[4 * j + 2]);
            }
            if (left >= right) continue;
            float distance = Math.max(left - x, x - right);
            if (distance < best || x == left) {
                best = distance;
                boolean after = (x > (left + right) / 2) != s.layout.isRtlCharAt(start);
                result = glyph || !after ? start : end;
            }
            if (x >= left && x < right) break;
        }
        return result;
    }

    float[] spans(int id, int index, int start, int end) {
        Shape s = shapes.get(id);
        if (s == null) return null;
        Line line = s.lines[index];
        start = Math.max(start, line.start);
        end = Math.min(end, line.end);
        if (end <= start) return new float[0];
        // Sort by signed float left edge without allocating an object per character.
        long[] order = new long[end - start];
        for (int i = start; i < end; i++) {
            int bits = Float.floatToIntBits(s.bounds[4 * i]);
            int key = bits ^ ((bits >> 31) & 0x7fffffff);
            order[i - start] = ((long) key << 32) | i;
        }
        Arrays.sort(order);
        float[] pairs = new float[2 * order.length];
        int n = 0;
        for (long item : order) {
            int p = (int) item * 4;
            float left = (s.bounds[p] - line.origin) / UNITS;
            float right = (s.bounds[p + 2] - line.origin) / UNITS;
            if (right <= left) continue;
            if (n > 0 && left <= pairs[n - 1]) {
                pairs[n - 1] = Math.max(right, pairs[n - 1]);
            } else {
                pairs[n++] = left;
                pairs[n++] = right;
            }
        }
        return Arrays.copyOf(pairs, n);
    }

    // Layout selects lines from the reported clip. Keep the actual canvas padded
    // for glyph overhangs without including the neighboring baselines.
    private static final class LineCanvas extends Canvas {
        final int top, bottom;

        LineCanvas(Bitmap bitmap, int top, int bottom) {
            super(bitmap);
            this.top = top;
            this.bottom = bottom;
        }

        @Override public boolean getClipBounds(Rect bounds) {
            if (!super.getClipBounds(bounds)) return false;
            bounds.top = top;
            bounds.bottom = bottom - 1;
            return true;
        }
    }

    int[] raster(int id, int index, float scale) {
        Shape s = shapes.get(id);
        if (s == null) return null;
        require(Float.isFinite(scale) && scale > 0, "Invalid raster scale");
        Line line = s.lines[index];
        if (line.start == line.end) return new int[5];
        int[] old = cache.get(line);
        if (old != null && line.cachedScale == scale) return old;
        int[] pixels = render(s, index, scale / UNITS);
        if (old != null) cachedWords -= cache.remove(line).length;
        while (cachedWords + pixels.length > CACHE_WORDS) {
            cachedWords -= cache.remove(cache.keySet().iterator().next()).length;
        }
        cache.put(line, pixels);
        line.cachedScale = scale;
        cachedWords += pixels.length;
        return pixels;
    }

    private static int[] render(Shape s, int index, float factor) {
        Line line = s.lines[index];
        StaticLayout layout = s.layout;
        int top = layout.getLineTop(index), bottom = layout.getLineBottom(index);
        float pad = s.pad * factor + 2;
        require(factor > 0 && bottom * factor + pad <= EXACT && line.width * factor + pad <= EXACT,
                "Raster coordinates out of range");
        int x = (int) Math.floor(-pad), y = (int) Math.floor(top * factor - pad);
        int w = (int) Math.ceil(line.width * factor + pad) - x;
        int h = (int) Math.ceil(bottom * factor + pad) - y;
        require(w <= 32767 && h <= 32767 && (long) w * h <= MAX_PIXELS, "Line bitmap too large");
        Bitmap bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        int[] black = new int[w * h], white = new int[w * h];
        TextPaint paint = layout.getPaint();
        int saved = paint.getColor();
        try {
            Canvas canvas = new LineCanvas(bitmap, top, bottom);
            canvas.translate(-x, -y);
            canvas.scale(factor, factor);
            canvas.translate(-line.origin, 0);
            paint.setColor(Color.BLACK);
            layout.drawText(canvas);
            bitmap.getPixels(black, 0, w, 0, 0, w, h);
            bitmap.eraseColor(Color.TRANSPARENT);
            paint.setColor(Color.WHITE);
            layout.drawText(canvas);
            bitmap.getPixels(white, 0, w, 0, 0, w, h);
        } finally {
            paint.setColor(saved);
            bitmap.recycle();
        }
        return pack(black, white, x, y, w, h);
    }

    private static int premultiply(int channel, int alpha) {
        return (channel * alpha + 127) / 255;
    }

    private static int[] pack(int[] black, int[] white, int x, int y, int w, int h) {
        int left = w, right = 0, top = h, bottom = 0;
        boolean color = false;
        for (int i = 0; i < black.length; i++) {
            int b = black[i], a = b >>> 24;
            if (a == 0 && white[i] == 0) continue;
            left = Math.min(left, i % w);
            right = Math.max(right, i % w + 1);
            top = Math.min(top, i / w);
            bottom = Math.max(bottom, i / w + 1);
            // Paint-dependent antialiasing can change alpha between passes.
            // Only pixels invariant under recoloring belong in the intrinsic plane.
            if (a != 0 && b == white[i]) {
                color = true;
                black[i] = (a << 24) | (premultiply(Color.red(b), a) << 16)
                        | (premultiply(Color.green(b), a) << 8) | premultiply(Color.blue(b), a);
                white[i] = 0;
            } else {
                black[i] = 0;
                white[i] = white[i] >>> 24;
            }
        }
        if (right == 0) return new int[5];
        int count = (right - left) * (bottom - top);
        int colors = 5 + (count + 3) / 4;
        int[] out = new int[colors + (color ? count : 0)];
        out[0] = x + left;
        out[1] = y + top;
        out[2] = right - left;
        out[3] = bottom - top;
        out[4] = color ? 1 : 0;
        int k = 0;
        for (int row = top; row < bottom; row++) {
            for (int i = row * w + left; i < row * w + right; i++, k++) {
                out[5 + k / 4] |= white[i] << ((k % 4) * 8);
                if (color) out[colors + k] = black[i];
            }
        }
        return out;
    }

    void release(int id, int ownerEpoch) {
        Shape s = shapes.get(id);
        if (s == null || s.epoch != ownerEpoch) return;
        shapes.remove(id);
        liveUnits -= s.layout.getText().length();
        for (Line line : s.lines) {
            int[] pixels = cache.remove(line);
            if (pixels != null) cachedWords -= pixels.length;
        }
    }

    void clear() {
        shapes.clear();
        liveUnits = 0;
        cache.clear();
        cachedWords = 0;
    }
}
