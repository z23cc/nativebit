package dev.nativebit.textspike;

import android.graphics.Typeface;
import android.graphics.fonts.Font;
import android.graphics.text.PositionedGlyphs;
import android.graphics.text.TextRunShaper;
import android.os.LocaleList;
import android.text.TextPaint;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class GlyphProbe {
    private GlyphProbe() {}

    static JSONObject inspect(int size) throws JSONException {
        TextPaint paint = new TextPaint();
        paint.setTextSize(size);
        paint.setTypeface(Typeface.create("serif", Typeface.NORMAL));
        paint.setTextLocales(LocaleList.forLanguageTags("en-US"));
        paint.setFontFeatureSettings("'liga' 1");
        JSONObject on = shape("office", paint);
        paint.setFontFeatureSettings("'liga' 0");
        JSONObject off = shape("office", paint);
        paint.setTypeface(Typeface.MONOSPACE);
        paint.setFontFeatureSettings("'liga' 1");
        JSONObject mono = shape("office", paint);
        paint.setTypeface(Typeface.DEFAULT);
        JSONObject family = shape("👨‍👩‍👧‍👦", paint);
        JSONObject skinTone = shape("👩🏽‍💻", paint);
        JSONObject flag = shape("🇨🇳", paint);
        paint.setTextLocales(LocaleList.forLanguageTags("zh-Hans,ja"));
        JSONObject chinese = shape("骨", paint);
        paint.setTextLocales(LocaleList.forLanguageTags("ja,zh-Hans"));
        JSONObject japanese = shape("骨", paint);
        return new JSONObject().put("serif_liga_on", on).put("serif_liga_off", off).put("monospace", mono)
            .put("zwj_family", family).put("zwj_skin_tone", skinTone).put("regional_flag", flag)
            .put("cjk_zh_hans", chinese).put("cjk_ja", japanese);
    }

    private static JSONObject shape(String text, TextPaint paint) throws JSONException {
        PositionedGlyphs run = TextRunShaper.shapeTextRun(text, 0, text.length(), 0, text.length(),
            0, 0, false, paint);
        JSONArray glyphs = new JSONArray();
        for (int i = 0; i < run.glyphCount(); i++) {
            Font font = run.getFont(i);
            var file = font.getFile();
            glyphs.put(new JSONObject().put("id", run.getGlyphId(i)).put("x_px", run.getGlyphX(i))
                .put("font_path", file == null ? JSONObject.NULL : file.getPath())
                .put("collection_index", font.getTtcIndex()));
        }
        return new JSONObject().put("source", text).put("utf16_length", text.length())
            .put("glyph_count", run.glyphCount()).put("advance_px", run.getAdvance()).put("glyphs", glyphs);
    }
}
