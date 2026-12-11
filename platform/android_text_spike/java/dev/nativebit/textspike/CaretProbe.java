package dev.nativebit.textspike;

import android.icu.text.BreakIterator;
import android.text.StaticLayout;
import java.util.Locale;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class CaretProbe {
    private static final float EPSILON_PX = 0.05f;
    private static final int EXAMPLES = 12;

    private CaretProbe() {}

    static JSONObject inspect(String name, String text, StaticLayout layout) throws JSONException {
        BreakIterator graphemes = BreakIterator.getCharacterInstance(Locale.ROOT);
        graphemes.setText(text);
        int count = layout.getLineCount();
        JSONArray lines = new JSONArray();
        JSONArray examples = new JSONArray();
        int invalidLines = 0;
        int outOfLineHits = 0;
        int hitsInsideSurrogate = 0;
        int hitsInsideGrapheme = 0;
        int tested = 0;
        int exact = 0;
        int equivalent = 0;
        int different = 0;
        int softWraps = 0;
        int hardBreaks = 0;
        for (int line = 0; line < count; line++) {
            int start = layout.getLineStart(line);
            int end = layout.getLineEnd(line);
            if (start > end || (line == 0 && start != 0) || (line > 0 && start != layout.getLineEnd(line - 1))
                || (line == count - 1 && end != text.length()) || splitsSurrogate(text, start) || splitsSurrogate(text, end)) {
                invalidLines++;
            }
            boolean hard = end > start && text.charAt(end - 1) == '\n';
            boolean soft = line + 1 < count && !hard;
            hardBreaks += hard ? 1 : 0;
            softWraps += soft ? 1 : 0;

            JSONObject record = new JSONObject().put("utf16_start", start).put("utf16_end_exclusive", end)
                .put("visible_end", layout.getLineVisibleEnd(line))
                .put("left_px", layout.getLineLeft(line)).put("width_px", layout.getLineWidth(line))
                .put("ascent_px", -layout.getLineAscent(line)).put("descent_px", layout.getLineDescent(line))
                .put("baseline_px", layout.getLineBaseline(line)).put("top_px", layout.getLineTop(line))
                .put("bottom_px", layout.getLineBottom(line)).put("paragraph_direction", layout.getParagraphDirection(line))
                .put("break", soft ? "soft" : hard ? "hard" : "end");
            if (soft) {
                record.put("wrap_end_offset_owner_line", layout.getLineForOffset(end))
                    .put("wrap_end_primary_x_px", layout.getPrimaryHorizontal(end))
                    .put("visual_left_hit", layout.getOffsetForHorizontal(line, -1f))
                    .put("visual_right_hit", layout.getOffsetForHorizontal(line, layout.getWidth() + 1f));
            }
            lines.put(record);

            for (int offset = start; offset <= end; offset++) {
                if (layout.getLineForOffset(offset) != line || !graphemes.isBoundary(offset)) {
                    continue;
                }
                float x = layout.getPrimaryHorizontal(offset);
                int hit = layout.getOffsetForHorizontal(line, x);
                tested++;
                if (hit < start || hit > end || hit < 0 || hit > text.length()) {
                    outOfLineHits++;
                    continue;
                }
                hitsInsideSurrogate += splitsSurrogate(text, hit) ? 1 : 0;
                hitsInsideGrapheme += graphemes.isBoundary(hit) ? 0 : 1;
                boolean sameX = layout.getLineForOffset(hit) == line
                    && (Math.abs(layout.getPrimaryHorizontal(hit) - x) <= EPSILON_PX
                        || Math.abs(layout.getSecondaryHorizontal(hit) - x) <= EPSILON_PX);
                if (offset == hit) {
                    exact++;
                } else if (sameX) {
                    equivalent++;
                } else {
                    different++;
                }
                if (examples.length() < EXAMPLES && (examples.length() < 2 || hit != offset)) {
                    examples.put(new JSONObject().put("line", line).put("offset", offset)
                        .put("primary_x_px", x).put("hit", hit).put("same_visual_x", sameX));
                }
            }
        }
        return new JSONObject().put("case", name).put("source", text).put("utf16_length", text.length())
            .put("lines", lines).put("soft_wraps", softWraps).put("hard_breaks", hardBreaks)
            .put("invalid_lines", invalidLines).put("caret_samples", tested).put("exact", exact)
            .put("equivalent_x", equivalent).put("different_x", different)
            .put("out_of_line_hits", outOfLineHits).put("inside_surrogate_hits", hitsInsideSurrogate)
            .put("inside_grapheme_hits", hitsInsideGrapheme).put("examples", examples);
    }

    private static boolean splitsSurrogate(String text, int offset) {
        return offset > 0 && offset < text.length()
            && Character.isHighSurrogate(text.charAt(offset - 1))
            && Character.isLowSurrogate(text.charAt(offset));
    }
}
