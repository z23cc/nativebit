package dev.nativebit.textspike;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Debug;
import android.os.LocaleList;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextDirectionHeuristics;
import android.text.TextPaint;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class LayoutBench {
    private static final int WIDTH = 296;
    private static final int TEXT_SIZE = 22;
    private static final int GUTTER = 8;
    private static final int SHAPES = 100;
    private static final int EDITS = 200;
    private static final int REPEATS = 64;
    private static final int WARMUP = 12;
    private static final int RECORD_BYTES = 32;
    private static final String[] COUNTERS = {
        "art.gc.gc-count", "art.gc.gc-time", "art.gc.blocking-gc-count", "art.gc.bytes-allocated"
    };

    private static final class Sample {
        final String name;
        final String text;
        final TextPaint paint;
        final boolean color;

        Sample(String name, String text, Typeface face, String features, LocaleList locales, boolean color) {
            this.name = name;
            this.text = text;
            this.color = color;
            paint = new TextPaint(Paint.ANTI_ALIAS_FLAG | Paint.SUBPIXEL_TEXT_FLAG);
            paint.setColor(Color.BLACK);
            paint.setTypeface(face);
            paint.setTextSize(TEXT_SIZE);
            paint.setFontFeatureSettings(features);
            paint.setTextLocales(locales);
        }

        StaticLayout shape(String source) {
            StaticLayout.Builder builder = StaticLayout.Builder
                .obtain(source, 0, source.length(), paint, WIDTH)
                .setTextDirection(TextDirectionHeuristics.FIRSTSTRONG_LTR)
                .setIncludePad(false)
                .setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
                .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE);
            if (Build.VERSION.SDK_INT >= 28) {
                builder.setUseLineSpacingFromFallbacks(true);
            }
            return builder.build();
        }
    }

    private static Sample[] corpus() {
        String code = "fn office(file) { if (file != null) value += affine(ffi); }";
        return new Sample[] {
            new Sample("ascii_mono", code, Typeface.MONOSPACE, "'liga' 1, 'calt' 1", LocaleList.forLanguageTags("en-US"), false),
            new Sample("ascii_ligature_control", code, Typeface.create("serif", Typeface.NORMAL),
                "'liga' 1", LocaleList.forLanguageTags("en-US"), false),
            new Sample("cjk_workbench",
                "编辑器 Workbench 正在同步文档。当前選択を保存して変換候補を表示します。\n"
                + "第二行混合中文 English 与日本語。状态栏显示行号与 column 27。",
                Typeface.DEFAULT, "'liga' 1", LocaleList.forLanguageTags("zh-Hans,ja,en-US"), false),
            new Sample("mixed_bidi",
                "السَّلَامُ 123 (editor) עברית 45 — abc; النص العربي 67 עברית xyz\n"
                + "LTR start 12 עברית (34) السَّلَامُ editor 56.",
                Typeface.DEFAULT, "'liga' 1", LocaleList.forLanguageTags("ar,he,en-US"), false),
            new Sample("emoji",
                "👨‍👩‍👧‍👦 👩🏽‍💻 👍🏽 🏳️‍🌈 😀 👨‍👩‍👧‍👦 👩🏽‍💻 🌈 🚀",
                Typeface.DEFAULT, "'liga' 1", LocaleList.forLanguageTags("en-US"), true),
            new Sample("mixed_emoji", "work 👨‍👩‍👧‍👦 编辑 👩🏽‍💻 RTL עברית 👍🏽 done 🚀.",
                Typeface.DEFAULT, "'liga' 1", LocaleList.forLanguageTags("zh-Hans,en-US"), true)
        };
    }

    JSONObject run() throws JSONException {
        Sample[] samples = corpus();
        JSONObject layout = coldShapes(samples);
        JSONArray edit = new JSONArray();
        JSONArray geometry = new JSONArray();
        JSONArray raster = new JSONArray();
        JSONArray bridge = new JSONArray();
        for (Sample sample : samples) {
            edit.put(editReflow(sample));
            StaticLayout shaped = sample.shape(sample.text);
            geometry.put(CaretProbe.inspect(sample.name, sample.text, shaped));
            raster.put(raster(sample, shaped));
            bridge.put(metricsBridge(sample.name, shaped));
        }
        return new JSONObject().put("width_px", WIDTH).put("text_size_px", TEXT_SIZE)
            .put("glyph_probe", Build.VERSION.SDK_INT >= 31 ? GlyphProbe.inspect(TEXT_SIZE) : JSONObject.NULL)
            .put("fallback_line_spacing", Build.VERSION.SDK_INT >= 28)
            .put("first_shape", layout).put("edit_reflow", edit).put("geometry", geometry)
            .put("raster", raster).put("metrics_bridge", bridge);
    }

    private static JSONObject coldShapes(Sample[] samples) throws JSONException {
        long[] times = new long[SHAPES];
        String[] texts = new String[SHAPES];
        StaticLayout[] layouts = new StaticLayout[SHAPES];
        for (int i = 0; i < SHAPES; i++) {
            texts[i] = samples[i % samples.length].text + "\n// buffer " + i;
        }
        for (int i = 0; i < SHAPES; i++) {
            long start = System.nanoTime();
            layouts[i] = samples[i % samples.length].shape(texts[i]);
            times[i] = System.nanoTime() - start;
        }
        int lines = 0;
        JSONArray timingsByCase = new JSONArray();
        for (int c = 0; c < samples.length; c++) {
            long[] subset = new long[(SHAPES - 1 - c) / samples.length + 1];
            int caseLines = 0;
            for (int i = c; i < SHAPES; i += samples.length) {
                subset[i / samples.length] = times[i];
                caseLines += layouts[i].getLineCount();
            }
            lines += caseLines;
            timingsByCase.put(new JSONObject().put("case", samples[c].name)
                .put("lines", caseLines).put("shape", timing(subset)));
        }
        return new JSONObject().put("shape", timing(times)).put("first_sample_us", times[0] / 1000.0)
            .put("lines", lines).put("by_case", timingsByCase);
    }

    private static JSONObject editReflow(Sample sample) throws JSONException {
        long[] times = new long[EDITS];
        String initial = sample.text;
        StringBuilder buffer = new StringBuilder(initial);
        int offset = switch (sample.name) {
            case "cjk_workbench" -> initial.indexOf('器') + 1;
            case "mixed_bidi" -> initial.indexOf("123") + 1;
            default -> initial.offsetByCodePoints(0, 1);
        };
        if (sample.color) {
            offset = initial.length();
        }
        String insertion = switch (sample.name) {
            case "cjk_workbench" -> "字";
            case "mixed_bidi" -> "م";
            default -> sample.color ? "👍🏽" : "f";
        };
        for (int i = 0; i < WARMUP; i++) {
            sample.shape(initial + i);
        }
        long[] before = counters();
        long heapBefore = usedHeap();
        int lines = 0;
        for (int i = 0; i < EDITS; i++) {
            long start = System.nanoTime();
            if (i % 2 == 0) {
                buffer.insert(offset, insertion);
            } else {
                buffer.delete(offset, offset + insertion.length());
            }
            lines += sample.shape(buffer.toString()).getLineCount();
            times[i] = System.nanoTime() - start;
        }
        long heapDelta = usedHeap() - heapBefore;
        long[] after = counters();
        JSONObject artDeltas = new JSONObject();
        for (int i = 0; i < COUNTERS.length; i++) {
            artDeltas.put(COUNTERS[i], before[i] < 0 || after[i] < 0 ? JSONObject.NULL : after[i] - before[i]);
        }
        return new JSONObject().put("case", sample.name).put("edit_and_shape", timing(times))
            .put("lines", lines).put("java_heap_used_delta_bytes", heapDelta).put("art_deltas", artDeltas);
    }

    private static long usedHeap() {
        Runtime runtime = Runtime.getRuntime();
        return runtime.totalMemory() - runtime.freeMemory();
    }

    private static long[] counters() {
        long[] result = new long[COUNTERS.length];
        for (int i = 0; i < COUNTERS.length; i++) {
            String value = Debug.getRuntimeStat(COUNTERS[i]);
            result[i] = value == null ? -1 : Long.parseLong(value);
        }
        return result;
    }

    static JSONObject timing(long[] times) throws JSONException {
        long[] ordered = times.clone();
        Arrays.sort(ordered);
        int n = ordered.length;
        double median = n % 2 == 0 ? (ordered[n / 2 - 1] + ordered[n / 2]) / 2000.0 : ordered[n / 2] / 1000.0;
        return new JSONObject().put("samples", n).put("p50_us", median)
            .put("p95_us", ordered[(int) Math.ceil(n * 0.95) - 1] / 1000.0)
            .put("max_us", ordered[n - 1] / 1000.0);
    }

    private static JSONObject metricsBridge(String name, StaticLayout layout) throws JSONException {
        int lines = layout.getLineCount();
        ByteBuffer metrics = ByteBuffer.allocateDirect(RECORD_BYTES * lines).order(ByteOrder.nativeOrder());
        long[] pack = new long[REPEATS];
        long[][] transfer = new long[2][REPEATS];
        long[] sums = new long[2];
        for (int i = -WARMUP; i < REPEATS; i++) {
            long start = System.nanoTime();
            metrics.clear();
            for (int line = 0; line < lines; line++) {
                metrics.putInt(layout.getLineStart(line)).putInt(layout.getLineEnd(line))
                    .putFloat(layout.getLineWidth(line)).putFloat(-layout.getLineAscent(line))
                    .putFloat(layout.getLineDescent(line)).putFloat(layout.getSpacingAdd())
                    .putFloat(layout.getLineBaseline(line)).putFloat(layout.getLineLeft(line));
            }
            if (i >= 0) {
                pack[i] = System.nanoTime() - start;
            }
            Arrays.fill(sums, 0);
            for (int order = 0; order < 2; order++) {
                int mode = (i + order) & 1;
                int records = mode == 0 ? lines : 1;
                start = System.nanoTime();
                for (int first = 0; first < lines; first += records) {
                    sums[mode] += NativeBench.lineMetrics(metrics, first, records);
                }
                if (i >= 0) {
                    transfer[mode][i] = System.nanoTime() - start;
                }
            }
            if (sums[0] <= 0 || sums[0] != sums[1]) {
                throw new IllegalStateException("Line metrics batch disagrees with per-line transfer");
            }
        }
        return new JSONObject().put("case", name).put("record_bytes", RECORD_BYTES)
            .put("payload_bytes_per_iteration", metrics.capacity()).put("pack", timing(pack))
            .put("batch_jni_calls", 1).put("per_line_jni_calls", lines)
            .put("batch", timing(transfer[0])).put("per_line", timing(transfer[1]));
    }

    private static JSONObject raster(Sample sample, StaticLayout layout) throws JSONException {
        int width = WIDTH + 2 * GUTTER;
        int height = layout.getHeight() + 2 * GUTTER;
        int lines = layout.getLineCount();
        int channels = sample.color ? 4 : 1;
        Bitmap bitmap = Bitmap.createBitmap(width, height, sample.color ? Bitmap.Config.ARGB_8888 : Bitmap.Config.ALPHA_8);
        Canvas canvas = new Canvas(bitmap);
        canvas.translate(GUTTER, GUTTER);
        if (sample.color && (!bitmap.hasAlpha() || !bitmap.isPremultiplied())) {
            throw new IllegalStateException("Expected premultiplied ARGB_8888 bitmap");
        }
        int stageBytes = width * height * channels;
        ByteBuffer[] stages = {ByteBuffer.allocateDirect(stageBytes), ByteBuffer.allocateDirect(stageBytes)};
        long[] draw = new long[REPEATS];
        long[][] transfer = new long[2][REPEATS];
        int[] rowBoundaries = new int[lines + 1];
        for (int line = 1; line < lines; line++) {
            rowBoundaries[line] = GUTTER + layout.getLineTop(line);
        }
        rowBoundaries[lines] = height;
        long[][] pixels = new long[2][5];
        try {
            for (int i = -WARMUP; i < REPEATS; i++) {
                long start = System.nanoTime();
                bitmap.eraseColor(Color.TRANSPARENT);
                layout.draw(canvas);
                if (i >= 0) {
                    draw[i] = System.nanoTime() - start;
                }
                for (int order = 0; order < 2; order++) {
                    int mode = (i + order) & 1;
                    int band = mode == 0 ? lines : 1;
                    start = System.nanoTime();
                    for (int line = 0; line < lines; line += band) {
                        if (!NativeBench.stagePixels(bitmap, stages[mode], rowBoundaries[line], rowBoundaries[line + band])) {
                            throw new IllegalStateException("Cannot lock/stage " + bitmap.getConfig());
                        }
                    }
                    if (i >= 0) {
                        transfer[mode][i] = System.nanoTime() - start;
                    }
                    if (i == REPEATS - 1) {
                        NativeBench.inspectPixels(stages[mode], width, height, channels, pixels[mode]);
                    }
                }
            }
            long[] ink = pixels[0];
            if (!Arrays.equals(ink, pixels[1]) || ink[0] == 0 || ink[0] == (long) width * height
                || ink[2] != 0 || ink[3] != 0 || (sample.color && ink[1] == 0)) {
                throw new IllegalStateException("Raster validation failed for " + sample.name + ": " + Arrays.toString(ink));
            }
            return new JSONObject().put("case", sample.name)
                .put("bitmap_config", bitmap.getConfig().name()).put("source_stride_bytes", bitmap.getRowBytes())
                .put("atlas_format", sample.color ? "BGRA8_PREMULTIPLIED" : "R8")
                .put("width_px", width).put("height_px", height).put("staged_bytes_per_iteration", stageBytes)
                .put("batch_jni_calls", 1).put("per_line_jni_calls", lines)
                .put("clear_and_draw", timing(draw)).put("batch_lock_stage", timing(transfer[0]))
                .put("per_line_lock_stage", timing(transfer[1])).put("ink_pixels", ink[0])
                .put("chromatic_pixels", ink[1]).put("nonzero_rgb_at_zero_alpha", ink[2])
                .put("non_premultiplied_pixels", ink[3]).put("checksum", Long.toUnsignedString(ink[4], 16));
        } finally {
            bitmap.recycle();
        }
    }
}
