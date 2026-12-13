package dev.nativebit.textspike;

import android.app.Activity;
import android.os.Build;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

public final class TextSpikeActivity extends Activity {
    private static final String TAG = "NativeBitTextSpike";
    private static final String RESULT = "text_spike_result.json";

    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);
        TextView view = new TextView(this);
        view.setText("Running NativeBit text benchmarks…");
        setContentView(view);
        String token = getIntent().getStringExtra("run_token");
        new Thread(() -> run(view, token == null ? "manual" : token), "text-bench").start();
    }

    private void run(TextView view, String token) {
        try {
            JSONObject result = new JSONObject()
                .put("schema", 3)
                .put("run_token", token)
                .put("sdk", Build.VERSION.SDK_INT)
                .put("abi", Build.SUPPORTED_ABIS[0])
                .put("fingerprint", Build.FINGERPRINT);
            boolean succeeded = true;
            try {
                result.put("static_layout", new LayoutBench().run());
            } catch (Exception | LinkageError failure) {
                Log.e(TAG, "Layout benchmark failed", failure);
                result.put("layout_error", failure.toString());
                succeeded = false;
            }
            // Measure first open and mmap before the mixed line inspects the same files.
            try {
                result.put("system_fonts", new JSONObject(
                    new String(NativeBench.systemFonts(Build.VERSION.SDK_INT), StandardCharsets.UTF_8)));
            } catch (Exception | LinkageError failure) {
                Log.e(TAG, "Font probe failed", failure);
                result.put("font_error", failure.toString());
                succeeded = false;
            }
            try {
                JSONObject segments = new SegmentProbe().run();
                result.put("mixed_segments", segments);
                succeeded &= "ok".equals(segments.getString("status"));
            } catch (Exception | LinkageError failure) {
                Log.e(TAG, "Mixed segment probe failed", failure);
                result.put("segment_error", failure.toString());
                succeeded = false;
            }
            result.put("status", succeeded ? "ok" : "error");
            byte[] bytes = result.toString(2).getBytes(StandardCharsets.UTF_8);
            publish(getFilesDir(), bytes);
            File external = getExternalFilesDir(null);
            if (external != null) {
                try {
                    publish(external, bytes);
                } catch (IOException failure) {
                    Log.w(TAG, "Result available through run-as", failure);
                }
            }
            String status = result.getString("status");
            Log.i(TAG, "token=" + token + " status=" + status);
            runOnUiThread(() -> view.setText("Text benchmarks: " + status));
        } catch (Exception failure) {
            Log.e(TAG, "Could not publish result for " + token, failure);
            runOnUiThread(() -> view.setText("Could not publish benchmark result"));
        }
    }

    private static void publish(File directory, byte[] bytes) throws IOException {
        File temp = File.createTempFile("text_spike_", ".tmp", directory);
        try {
            try (FileOutputStream stream = new FileOutputStream(temp)) {
                stream.write(bytes);
            }
            if (!temp.renameTo(new File(directory, RESULT))) {
                throw new IOException("Cannot publish " + RESULT + " in " + directory);
            }
        } finally {
            temp.delete();
        }
    }
}
