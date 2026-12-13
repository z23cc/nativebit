package dev.nativebit.textspike;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.fonts.Font;
import android.graphics.text.PositionedGlyphs;
import android.graphics.text.TextRunShaper;
import android.icu.lang.UCharacter;
import android.icu.lang.UProperty;
import android.icu.text.BreakIterator;
import android.os.Build;
import android.os.LocaleList;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextDirectionHeuristics;
import android.text.TextPaint;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** One visual line split into tintable R8 runs and color-glyph BGRA8 runs, drawn with whole-line context. */
final class SegmentProbe {
    static final String TEXT = "work 编辑 👩🏽‍💻 done 🚀🇨🇳 ok ❤️ 骨 fin";
    static final String EXPECTED_KINDS = "TCTCTCT";
    private static final int TEXT_SIZE = 22;
    private static final int LAYOUT_WIDTH = 1024;
    private static final int GUTTER = 16;
    private static final int INSIDE_MARGIN = 2;
    private static final int OUTSIDE_MARGIN = TEXT_SIZE / 2;
    private static final int REFERENCE_ALPHA_TOLERANCE = 32;
    private static final int REPEATS = 64;
    private static final int WARMUP = 12;
    private static final int RECORD_BYTES = 32;
    private static final float EPSILON_PX = 0.5f;

    private static final class Segment {
        final boolean color;
        final int start;
        int end;
        int graphemes;
        float x0;
        float x1;
        int[] ink;

        Segment(boolean color, int start) {
            this.color = color;
            this.start = start;
        }
    }

    private final JSONArray failures = new JSONArray();
    private final String text = TEXT;
    private final TextPaint paint = new TextPaint(Paint.ANTI_ALIAS_FLAG | Paint.SUBPIXEL_TEXT_FLAG);
    private StaticLayout layout;
    private int width;
    private int height;
    private float baseline;

    private void check(boolean condition, String failure) {
        if (!condition) {
            failures.put(failure);
        }
    }

    JSONObject run() throws JSONException {
        paint.setColor(Color.BLACK);
        paint.setTypeface(Typeface.DEFAULT);
        paint.setTextSize(TEXT_SIZE);
        paint.setTextLocales(LocaleList.forLanguageTags("zh-Hans,en-US"));
        StaticLayout.Builder builder = StaticLayout.Builder
            .obtain(text, 0, text.length(), paint, LAYOUT_WIDTH)
            .setTextDirection(TextDirectionHeuristics.LTR)
            .setIncludePad(false)
            .setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
            .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE);
        if (Build.VERSION.SDK_INT >= 28) {
            builder.setUseLineSpacingFromFallbacks(true);
        }
        layout = builder.build();
        JSONObject result = new JSONObject().put("source", text).put("utf16_length", text.length())
            .put("text_size_px", TEXT_SIZE).put("line_count", layout.getLineCount())
            .put("classifier", Build.VERSION.SDK_INT >= 28 ? "icu_emoji_properties" : "code_point_ranges");
        if (layout.getLineCount() != 1 || layout.getLineEnd(0) != text.length()
            || layout.getParagraphDirection(0) != Layout.DIR_LEFT_TO_RIGHT) {
            check(false, "sample is not one LTR line: lines=" + layout.getLineCount());
            return finish(result);
        }
        float lineLeft = layout.getLineLeft(0);
        float lineRight = lineLeft + layout.getLineWidth(0);
        width = (int) Math.ceil(lineRight) + 2 * GUTTER;
        height = layout.getHeight() + 2 * GUTTER;
        baseline = layout.getLineBaseline(0);

        List<int[]> graphemes = graphemes();
        Segment[] segments = segment(graphemes);
        StringBuilder kinds = new StringBuilder();
        for (Segment segment : segments) {
            kinds.append(segment.color ? 'C' : 'T');
        }
        result.put("kinds", kinds.toString()).put("graphemes", graphemes.size());
        check(EXPECTED_KINDS.contentEquals(kinds), "segment kinds " + kinds + " != " + EXPECTED_KINDS);
        result.put("geometry", geometry(segments, lineLeft, lineRight));
        result.put("tint_classification", classify(graphemes));
        result.put("hit", hits(graphemes, segments));

        Bitmap r8 = Bitmap.createBitmap(width, height, Bitmap.Config.ALPHA_8);
        Bitmap color = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        Bitmap reference = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        try {
            measureInk(segments, r8.getConfig(), color.getConfig());
            JSONObject draw = new JSONObject().put("single_layout", timeDraw(null, null, reference, segments))
                .put("split_planes", timeDraw(r8, color, null, segments));
            int[] r8Pixels = pixels(r8);
            int[] colorPixels = pixels(color);
            result.put("draw", draw).put("planes", planes(segments, r8Pixels, colorPixels))
                .put("reference", reference(pixels(reference), r8Pixels, colorPixels))
                .put("batch", batch(segments, r8, color, inkPixels(r8Pixels), inkPixels(colorPixels)));
        } finally {
            r8.recycle();
            color.recycle();
            reference.recycle();
        }
        JSONArray records = new JSONArray();
        for (Segment segment : segments) {
            records.put(new JSONObject().put("kind", segment.color ? "color" : "tintable")
                .put("atlas", segment.color ? "BGRA8_PREMULTIPLIED" : "R8")
                .put("utf16_start", segment.start).put("utf16_end_exclusive", segment.end)
                .put("graphemes", segment.graphemes).put("x0_px", segment.x0).put("x1_px", segment.x1)
                .put("ink_rect", segment.ink == null ? JSONObject.NULL : new JSONArray(segment.ink))
                .put("ink_overflow_px", overflow(segment)));
        }
        result.put("segments", records);
        result.put("fonts", Build.VERSION.SDK_INT >= 31 ? fonts(graphemes) : JSONObject.NULL);
        return finish(result);
    }

    private JSONObject finish(JSONObject result) throws JSONException {
        return result.put("failures", failures).put("status", failures.length() == 0 ? "ok" : "error");
    }

    private List<int[]> graphemes() {
        BreakIterator iterator = BreakIterator.getCharacterInstance(Locale.ROOT);
        iterator.setText(text);
        List<int[]> clusters = new ArrayList<>();
        for (int start = iterator.first(), end = iterator.next(); end != BreakIterator.DONE;
                start = end, end = iterator.next()) {
            clusters.add(new int[] {start, end, isColor(start, end) ? 1 : 0});
        }
        return clusters;
    }

    private boolean isColor(int start, int end) {
        for (int i = start; i < end; i += Character.charCount(text.codePointAt(i))) {
            int cp = text.codePointAt(i);
            if (cp == 0xFE0F || (cp >= 0x1F1E6 && cp <= 0x1F1FF)) {
                return true;
            }
            if (Build.VERSION.SDK_INT >= 28) {
                if (UCharacter.hasBinaryProperty(cp, UProperty.EMOJI_PRESENTATION)
                    || UCharacter.hasBinaryProperty(cp, UProperty.EMOJI_MODIFIER)) {
                    return true;
                }
            } else if (cp >= 0x1F300 && cp <= 0x1FAFF) {
                return true;
            }
        }
        return false;
    }

    private Segment[] segment(List<int[]> graphemes) {
        List<Segment> segments = new ArrayList<>();
        Segment current = null;
        for (int[] cluster : graphemes) {
            boolean color = cluster[2] == 1;
            if (current == null || current.color != color) {
                current = new Segment(color, cluster[0]);
                segments.add(current);
            }
            current.end = cluster[1];
            current.graphemes++;
        }
        for (Segment segment : segments) {
            segment.x0 = layout.getPrimaryHorizontal(segment.start);
            segment.x1 = segment.end == text.length()
                ? layout.getLineRight(0) : layout.getPrimaryHorizontal(segment.end);
        }
        return segments.toArray(new Segment[0]);
    }

    private JSONObject geometry(Segment[] segments, float lineLeft, float lineRight) throws JSONException {
        int coverageGaps = 0;
        int advanceMismatches = 0;
        int nonIncreasing = 0;
        int expected = 0;
        for (Segment segment : segments) {
            coverageGaps += segment.start == expected && segment.end > segment.start ? 0 : 1;
            coverageGaps += splitsSurrogate(segment.start) || splitsSurrogate(segment.end) ? 1 : 0;
            expected = segment.end;
            nonIncreasing += segment.x1 > segment.x0 ? 0 : 1;
            float advance = paint.getRunAdvance(text, segment.start, segment.end, 0, text.length(), false, segment.end);
            advanceMismatches += Math.abs(advance - (segment.x1 - segment.x0)) <= EPSILON_PX ? 0 : 1;
        }
        coverageGaps += expected == text.length() ? 0 : 1;
        boolean edges = Math.abs(segments[0].x0 - lineLeft) <= EPSILON_PX
            && Math.abs(segments[segments.length - 1].x1 - lineRight) <= EPSILON_PX;
        check(coverageGaps == 0, "segments do not tile the line: " + coverageGaps);
        check(nonIncreasing == 0, "segment x ranges are not increasing: " + nonIncreasing);
        check(advanceMismatches == 0, "run advance differs from layout x range: " + advanceMismatches);
        check(edges, "segment x ranges do not span the line");
        return new JSONObject().put("line_left_px", lineLeft).put("line_right_px", lineRight)
            .put("coverage_gaps", coverageGaps).put("non_increasing_ranges", nonIncreasing)
            .put("advance_mismatches", advanceMismatches).put("spans_line", edges);
    }

    private boolean splitsSurrogate(int offset) {
        return offset > 0 && offset < text.length()
            && Character.isHighSurrogate(text.charAt(offset - 1)) && Character.isLowSurrogate(text.charAt(offset));
    }

    private void drawRun(Canvas canvas, int start, int end, TextPaint runPaint) {
        canvas.drawTextRun(text, start, end, 0, text.length(), layout.getPrimaryHorizontal(start), baseline,
            false, runPaint);
    }

    private Canvas canvas(Bitmap bitmap) {
        Canvas canvas = new Canvas(bitmap);
        canvas.translate(GUTTER, GUTTER);
        return canvas;
    }

    private TextPaint tinted(int argb) {
        TextPaint copy = new TextPaint(paint);
        copy.setColor(argb);
        return copy;
    }

    // Ground truth: a tintable glyph changes with the paint color, a color glyph keeps its own colors.
    private JSONObject classify(List<int[]> graphemes) throws JSONException {
        Bitmap scratch = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        Canvas canvas = canvas(scratch);
        TextPaint red = tinted(Color.RED);
        TextPaint blue = tinted(Color.BLUE);
        int inked = 0;
        int rasterColor = 0;
        int mismatches = 0;
        int missingInk = 0;
        JSONArray examples = new JSONArray();
        try {
            for (int[] cluster : graphemes) {
                scratch.eraseColor(Color.TRANSPARENT);
                drawRun(canvas, cluster[0], cluster[1], red);
                int[] first = pixels(scratch);
                scratch.eraseColor(Color.TRANSPARENT);
                drawRun(canvas, cluster[0], cluster[1], blue);
                int[] second = pixels(scratch);
                if (inkPixels(first) == 0) {
                    missingInk += text.substring(cluster[0], cluster[1]).trim().isEmpty() ? 0 : 1;
                    continue;
                }
                inked++;
                boolean color = Arrays.equals(first, second);
                rasterColor += color ? 1 : 0;
                if (color != (cluster[2] == 1)) {
                    mismatches++;
                    examples.put(text.substring(cluster[0], cluster[1]));
                }
            }
        } finally {
            scratch.recycle();
        }
        check(missingInk == 0, "visible graphemes without ink: " + missingInk);
        check(mismatches == 0, "classifier disagrees with tint raster: " + examples);
        return new JSONObject().put("inked_graphemes", inked).put("raster_color", rasterColor)
            .put("raster_tintable", inked - rasterColor).put("missing_ink", missingInk)
            .put("classifier_mismatches", mismatches).put("mismatch_examples", examples);
    }

    private JSONObject hits(List<int[]> graphemes, Segment[] segments) throws JSONException {
        int segmentMismatches = 0;
        int offsetMismatches = 0;
        for (int[] cluster : graphemes) {
            float center = (layout.getPrimaryHorizontal(cluster[0]) + (cluster[1] == text.length()
                ? layout.getLineRight(0) : layout.getPrimaryHorizontal(cluster[1]))) / 2;
            Segment covering = null;
            for (Segment segment : segments) {
                if (center >= segment.x0 && center < segment.x1) {
                    covering = segment;
                }
            }
            if (covering == null || cluster[0] < covering.start || cluster[1] > covering.end) {
                segmentMismatches++;
            }
            int hit = layout.getOffsetForHorizontal(0, center);
            offsetMismatches += hit == cluster[0] || hit == cluster[1] ? 0 : 1;
        }
        int boundaryFailures = 0;
        for (Segment segment : segments) {
            boundaryFailures += layout.getOffsetForHorizontal(0, segment.x0) == segment.start ? 0 : 1;
        }
        boundaryFailures += layout.getOffsetForHorizontal(0, segments[segments.length - 1].x1) == text.length() ? 0 : 1;
        check(segmentMismatches == 0, "grapheme centers outside their covering segment: " + segmentMismatches);
        check(offsetMismatches == 0, "grapheme center hits outside the grapheme: " + offsetMismatches);
        check(boundaryFailures == 0, "segment boundary x does not round-trip: " + boundaryFailures);
        return new JSONObject().put("grapheme_centers", graphemes.size())
            .put("segment_mismatches", segmentMismatches).put("offset_mismatches", offsetMismatches)
            .put("boundary_roundtrip_failures", boundaryFailures);
    }

    private void measureInk(Segment[] segments, Bitmap.Config grayConfig, Bitmap.Config colorConfig) {
        Bitmap gray = Bitmap.createBitmap(width, height, grayConfig);
        Bitmap color = Bitmap.createBitmap(width, height, colorConfig);
        try {
            for (Segment segment : segments) {
                Bitmap target = segment.color ? color : gray;
                target.eraseColor(Color.TRANSPARENT);
                drawRun(canvas(target), segment.start, segment.end, paint);
                segment.ink = inkRect(pixels(target));
                check(segment.ink != null, "segment without ink at " + segment.start);
            }
        } finally {
            gray.recycle();
            color.recycle();
        }
    }

    private Object overflow(Segment segment) throws JSONException {
        if (segment.ink == null) {
            return JSONObject.NULL;
        }
        return new JSONObject().put("left", GUTTER + segment.x0 - segment.ink[0])
            .put("right", segment.ink[2] - (GUTTER + segment.x1))
            .put("top", GUTTER + layout.getLineTop(0) - segment.ink[1])
            .put("bottom", segment.ink[3] - (GUTTER + layout.getLineBottom(0)));
    }

    private JSONObject timeDraw(Bitmap r8, Bitmap color, Bitmap reference, Segment[] segments) throws JSONException {
        long[] times = new long[REPEATS];
        Canvas grayCanvas = r8 == null ? null : canvas(r8);
        Canvas colorCanvas = color == null ? null : canvas(color);
        Canvas referenceCanvas = reference == null ? null : canvas(reference);
        for (int i = -WARMUP; i < REPEATS; i++) {
            long start = System.nanoTime();
            if (referenceCanvas != null) {
                reference.eraseColor(Color.TRANSPARENT);
                layout.draw(referenceCanvas);
            } else {
                r8.eraseColor(Color.TRANSPARENT);
                color.eraseColor(Color.TRANSPARENT);
                for (Segment segment : segments) {
                    drawRun(segment.color ? colorCanvas : grayCanvas, segment.start, segment.end, paint);
                }
            }
            if (i >= 0) {
                times[i] = System.nanoTime() - start;
            }
        }
        return LayoutBench.timing(times);
    }

    private JSONObject planes(Segment[] segments, int[] r8, int[] color) throws JSONException {
        boolean[] colorColumns = new boolean[width];
        boolean[] nearColor = new boolean[width];
        for (Segment segment : segments) {
            if (!segment.color) {
                continue;
            }
            int left = (int) Math.floor(segment.x0) + GUTTER;
            int right = (int) Math.ceil(segment.x1) + GUTTER;
            for (int x = Math.max(0, left + INSIDE_MARGIN); x < Math.min(width, right - INSIDE_MARGIN); x++) {
                colorColumns[x] = true;
            }
            for (int x = Math.max(0, left - OUTSIDE_MARGIN); x < Math.min(width, right + OUTSIDE_MARGIN); x++) {
                nearColor[x] = true;
            }
        }
        int r8InColor = 0;
        int colorOutside = 0;
        int edgeInk = 0;
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                int i = y * width + x;
                boolean edge = x == 0 || y == 0 || x == width - 1 || y == height - 1;
                boolean grayInk = Color.alpha(r8[i]) != 0;
                boolean colorInk = Color.alpha(color[i]) != 0;
                r8InColor += grayInk && colorColumns[x] ? 1 : 0;
                colorOutside += colorInk && !nearColor[x] ? 1 : 0;
                edgeInk += edge && (grayInk || colorInk) ? 1 : 0;
            }
        }
        JSONArray chromatic = new JSONArray();
        int colorSegmentsWithoutChroma = 0;
        for (Segment segment : segments) {
            if (!segment.color) {
                continue;
            }
            int count = 0;
            int left = Math.max(0, (int) Math.floor(segment.x0) + GUTTER);
            int right = Math.min(width, (int) Math.ceil(segment.x1) + GUTTER);
            for (int y = 0; y < height; y++) {
                for (int x = left; x < right; x++) {
                    int pixel = color[y * width + x];
                    int r = Color.red(pixel);
                    int g = Color.green(pixel);
                    int b = Color.blue(pixel);
                    count += Color.alpha(pixel) != 0 && (r != g || g != b) ? 1 : 0;
                }
            }
            chromatic.put(count);
            colorSegmentsWithoutChroma += count == 0 ? 1 : 0;
        }
        check(r8InColor == 0, "R8 ink inside color segment columns: " + r8InColor);
        check(colorOutside == 0, "BGRA ink outside color segment columns: " + colorOutside);
        check(edgeInk == 0, "ink reaches the bitmap edge: " + edgeInk);
        check(colorSegmentsWithoutChroma == 0, "color segments without chromatic pixels: " + colorSegmentsWithoutChroma);
        return new JSONObject().put("width_px", width).put("height_px", height).put("gutter_px", GUTTER)
            .put("r8_ink_pixels", inkPixels(r8)).put("bgra_ink_pixels", inkPixels(color))
            .put("r8_ink_in_color_columns", r8InColor).put("bgra_ink_outside_color_columns", colorOutside)
            .put("edge_ink_pixels", edgeInk).put("chromatic_pixels_by_color_segment", chromatic);
    }

    // Recorded only: the split must look like the whole-line draw, but no device has fixed a threshold yet.
    private static JSONObject reference(int[] reference, int[] r8, int[] color) throws JSONException {
        int differing = 0;
        int maxDiff = 0;
        for (int i = 0; i < reference.length; i++) {
            int grayAlpha = Color.alpha(r8[i]);
            int composite = grayAlpha + Color.alpha(color[i]) * (255 - grayAlpha) / 255;
            int diff = Math.abs(Color.alpha(reference[i]) - composite);
            differing += diff > REFERENCE_ALPHA_TOLERANCE ? 1 : 0;
            maxDiff = Math.max(maxDiff, diff);
        }
        return new JSONObject().put("reference_ink_pixels", inkPixels(reference))
            .put("alpha_tolerance", REFERENCE_ALPHA_TOLERANCE).put("alpha_differing_pixels", differing)
            .put("max_alpha_diff", maxDiff);
    }

    private JSONObject batch(Segment[] segments, Bitmap r8, Bitmap color, int r8Ink, int colorInk)
            throws JSONException {
        ByteBuffer records = ByteBuffer.allocateDirect(RECORD_BYTES * segments.length).order(ByteOrder.nativeOrder());
        int tintable = 0;
        int[] stageBytes = new int[2];
        int overlaps = 0;
        for (int pass = 0; pass < 2; pass++) {
            int previousRight = Integer.MIN_VALUE;
            for (Segment segment : segments) {
                if (segment.color != (pass == 1) || segment.ink == null) {
                    continue;
                }
                int[] ink = segment.ink;
                overlaps += ink[0] < previousRight ? 1 : 0;
                previousRight = ink[2];
                records.putInt(pass).putInt(segment.start).putInt(segment.end)
                    .putInt(ink[0]).putInt(ink[1]).putInt(ink[2]).putInt(ink[3]).putInt(stageBytes[pass]);
                stageBytes[pass] += (ink[2] - ink[0]) * (ink[3] - ink[1]) * (pass == 0 ? 1 : 4);
                tintable += pass == 0 ? 1 : 0;
            }
        }
        int count = records.position() / RECORD_BYTES;
        check(overlaps == 0, "ink rects overlap within an atlas plane: " + overlaps);
        if (count != segments.length || tintable == 0 || tintable == count) {
            check(false, "cannot build one R8 and one BGRA batch from " + count + " records");
            return new JSONObject().put("records", count);
        }
        ByteBuffer[] grayStages = {ByteBuffer.allocateDirect(stageBytes[0]), ByteBuffer.allocateDirect(stageBytes[0])};
        ByteBuffer[] colorStages = {ByteBuffer.allocateDirect(stageBytes[1]), ByteBuffer.allocateDirect(stageBytes[1])};
        long[][] transfer = new long[2][REPEATS];
        long[] staged = new long[2];
        for (int i = -WARMUP; i < REPEATS; i++) {
            for (int order = 0; order < 2; order++) {
                int mode = (i + order) & 1;
                long start = System.nanoTime();
                long bytes;
                if (mode == 0) {
                    bytes = add(NativeBench.stageRects(r8, records, 0, tintable, grayStages[0]),
                        NativeBench.stageRects(color, records, tintable, count - tintable, colorStages[0]));
                } else {
                    bytes = 0;
                    for (int record = 0; record < count; record++) {
                        bytes = add(bytes, NativeBench.stageRects(record < tintable ? r8 : color, records, record, 1,
                            record < tintable ? grayStages[1] : colorStages[1]));
                    }
                }
                if (i >= 0) {
                    transfer[mode][i] = System.nanoTime() - start;
                }
                staged[mode] = bytes;
            }
        }
        long[][] gray = new long[2][5];
        long[][] bgra = new long[2][5];
        for (int mode = 0; mode < 2; mode++) {
            NativeBench.inspectPixels(grayStages[mode], stageBytes[0], 1, 1, gray[mode]);
            NativeBench.inspectPixels(colorStages[mode], stageBytes[1] / 4, 1, 4, bgra[mode]);
        }
        long expected = (long) stageBytes[0] + stageBytes[1];
        check(staged[0] == expected && staged[1] == expected,
            "staged bytes " + Arrays.toString(staged) + " != " + expected);
        check(Arrays.equals(gray[0], gray[1]) && Arrays.equals(bgra[0], bgra[1]),
            "batch and per-segment stages differ");
        check(gray[0][0] == r8Ink && bgra[0][0] == colorInk,
            "staged ink " + gray[0][0] + "/" + bgra[0][0] + " != plane ink " + r8Ink + "/" + colorInk);
        check(bgra[0][2] == 0 && bgra[0][3] == 0, "BGRA stage is not clean premultiplied: " + Arrays.toString(bgra[0]));
        check(bgra[0][1] > 0, "BGRA stage has no chromatic pixels");
        return new JSONObject().put("records", count).put("record_bytes", RECORD_BYTES)
            .put("r8_records", tintable).put("bgra_records", count - tintable)
            .put("batch_jni_calls", 2).put("per_segment_jni_calls", count)
            .put("r8_staged_bytes", stageBytes[0]).put("bgra_staged_bytes", stageBytes[1])
            .put("r8_staged_ink", gray[0][0]).put("bgra_staged_ink", bgra[0][0])
            .put("r8_plane_ink", r8Ink).put("bgra_plane_ink", colorInk)
            .put("bgra_chromatic_pixels", bgra[0][1]).put("nonzero_rgb_at_zero_alpha", bgra[0][2])
            .put("non_premultiplied_pixels", bgra[0][3])
            .put("r8_checksum", Long.toUnsignedString(gray[0][4], 16))
            .put("bgra_checksum", Long.toUnsignedString(bgra[0][4], 16))
            .put("batch", LayoutBench.timing(transfer[0])).put("per_segment", LayoutBench.timing(transfer[1]));
    }

    private static long add(long total, long staged) {
        return total < 0 || staged < 0 ? -1 : total + staged;
    }

    // Per grapheme so that whitespace, whose fallback font carries no ink, cannot fail the gate.
    private JSONObject fonts(List<int[]> graphemes) throws JSONException {
        Map<String, Integer> fileIndices = new HashMap<>();
        JSONArray files = new JSONArray();
        JSONArray colorRecords = new JSONArray();
        int tintableGlyphs = 0;
        int colorGlyphs = 0;
        int tintableInColorFont = 0;
        int colorInTextFont = 0;
        int colrV1Glyphs = 0;
        int unknownFontGlyphs = 0;
        for (int[] cluster : graphemes) {
            if (text.substring(cluster[0], cluster[1]).trim().isEmpty()) {
                continue;
            }
            boolean color = cluster[2] == 1;
            PositionedGlyphs run = TextRunShaper.shapeTextRun(text, cluster[0], cluster[1] - cluster[0],
                0, text.length(), 0, 0, false, paint);
            check(run.glyphCount() > 0, "grapheme at " + cluster[0] + " shaped to zero glyphs");
            for (int i = 0; i < run.glyphCount(); i++) {
                Font font = run.getFont(i);
                File file = font.getFile();
                if (file == null) {
                    unknownFontGlyphs++;
                    continue;
                }
                String key = file.getPath() + "#" + font.getTtcIndex();
                Integer index = fileIndices.get(key);
                int glyph = color ? run.getGlyphId(i) : -1;
                int paintFormat = 0;
                JSONObject table;
                if (index == null || color) {
                    table = new JSONObject(new String(
                        NativeBench.fontTables(file.getPath(), font.getTtcIndex(), glyph), StandardCharsets.UTF_8));
                    if (color && !table.has("error")) {
                        paintFormat = table.getInt("paint_format");
                        table.remove("paint_format");
                    }
                    if (index == null) {
                        index = files.length();
                        fileIndices.put(key, index);
                        files.put(new JSONObject().put("path", file.getPath())
                            .put("collection_index", font.getTtcIndex()).put("sfnt", table));
                    }
                } else {
                    table = files.getJSONObject(index).getJSONObject("sfnt");
                }
                if (table.has("error")) {
                    unknownFontGlyphs++;
                    continue;
                }
                List<String> tags = new ArrayList<>();
                JSONArray tagArray = table.getJSONArray("tags");
                for (int t = 0; t < tagArray.length(); t++) {
                    tags.add(tagArray.getString(t));
                }
                boolean colorFont = tags.contains("COLR") || tags.contains("CBDT") || tags.contains("sbix")
                    || tags.contains("SVG ");
                if (color) {
                    colorGlyphs++;
                    colorInTextFont += colorFont ? 0 : 1;
                    colorRecords.put(new JSONObject().put("utf16_start", cluster[0])
                        .put("file_index", index).put("glyph_id", glyph).put("paint_format", paintFormat));
                    if (paintFormat > 0) colrV1Glyphs++;
                } else {
                    tintableGlyphs++;
                    tintableInColorFont += colorFont ? 1 : 0;
                }
            }
        }
        check(colorGlyphs > 0, "no color glyph has a readable font file");
        check(unknownFontGlyphs == 0, "unresolved font glyphs: " + unknownFontGlyphs);
        check(tintableInColorFont == 0, "tintable glyphs from color fonts: " + tintableInColorFont);
        check(colorInTextFont == 0, "color glyphs from fonts without color tables: " + colorInTextFont);
        return new JSONObject().put("tintable_glyphs", tintableGlyphs).put("color_glyphs", colorGlyphs)
            .put("tintable_in_color_font", tintableInColorFont).put("color_in_text_font", colorInTextFont)
            .put("colr_v1_glyphs", colrV1Glyphs).put("color_records", colorRecords)
            .put("unknown_font_glyphs", unknownFontGlyphs).put("files", files);
    }

    private int[] pixels(Bitmap bitmap) {
        int[] pixels = new int[width * height];
        bitmap.getPixels(pixels, 0, width, 0, 0, width, height);
        return pixels;
    }

    private static int inkPixels(int[] pixels) {
        int ink = 0;
        for (int pixel : pixels) {
            ink += Color.alpha(pixel) != 0 ? 1 : 0;
        }
        return ink;
    }

    /** Bitmap-space ink bounds {x0, y0, x1, y1}, end-exclusive, or null without ink. */
    private int[] inkRect(int[] pixels) {
        int left = width;
        int top = height;
        int right = -1;
        int bottom = -1;
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                if (Color.alpha(pixels[y * width + x]) != 0) {
                    left = Math.min(left, x);
                    right = Math.max(right, x);
                    top = Math.min(top, y);
                    bottom = Math.max(bottom, y);
                }
            }
        }
        return right < 0 ? null : new int[] {left, top, right + 1, bottom + 1};
    }
}
