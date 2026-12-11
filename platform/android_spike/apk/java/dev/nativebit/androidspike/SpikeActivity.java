package dev.nativebit.androidspike;

import android.app.Activity;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.os.Bundle;
import android.text.InputType;
import android.util.Log;
import android.view.Choreographer;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/**
 * P4.5 Android spike shell (docs/phase4-spec.md §4.3): standard Activity + SurfaceView +
 * Choreographer + View.onCreateInputConnection. The native self-test (MoonBit core + Vulkan 1.1
 * offscreen NBFP v1 render + real WorkbenchApp frames) runs on a background thread; once it is
 * done and the shell has ticked MIN_FRAMES Choreographer frames with a live surface, one
 * ANDROID_APK_SELFTEST_OK / _FAIL line goes to logcat and to selftest.txt in
 * getExternalFilesDir(null) and getFilesDir().
 */
public final class SpikeActivity extends Activity
        implements SurfaceHolder.Callback, Choreographer.FrameCallback {
    static final String TAG = "NativeBitSpike";
    private static final int MIN_FRAMES = 30;
    private static final long MAX_WAIT_NS = 20_000_000_000L;

    private SpikeView view;
    private long startNs;
    private int frames;
    private boolean surfaceLive;
    private int surfaceW;
    private int surfaceH;
    private boolean nativeDone;
    private int nativeCode = -1;
    private String nativeSummary = "";
    private long nativeMs;
    private boolean reported;

    static native int nativeSelfTest();

    static native String nativeSummary();

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        view = new SpikeView(this);
        view.getHolder().addCallback(this);
        setContentView(view);
        view.requestFocus();
        startNs = System.nanoTime();
        // Anonymous classes, not lambdas: android.jar has no LambdaMetafactory for javac.
        new Thread(new Runnable() {
            @Override
            public void run() {
                runNative();
            }
        }, "nb-selftest").start();
        Choreographer.getInstance().postFrameCallback(this);
    }

    private void runNative() {
        final long t0 = System.nanoTime();
        int code;
        String summary;
        try {
            System.loadLibrary("nb_android_spike");
            code = nativeSelfTest();
            summary = nativeSummary();
        } catch (Throwable t) {
            code = -1;
            summary = "java_error=\"" + t + "\"";
        }
        final int finalCode = code;
        final String finalSummary = summary;
        final long elapsedMs = (System.nanoTime() - t0) / 1_000_000L;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                nativeDone = true;
                nativeCode = finalCode;
                nativeSummary = finalSummary;
                nativeMs = elapsedMs;
            }
        });
    }

    @Override
    public void doFrame(long frameTimeNanos) {
        if (reported) {
            return;
        }
        frames++;
        boolean timedOut = System.nanoTime() - startNs > MAX_WAIT_NS;
        if (nativeDone && ((surfaceLive && frames >= MIN_FRAMES) || timedOut)) {
            report();
        } else if (timedOut && !nativeDone) {
            nativeSummary = "native_timeout";
            report();
        } else {
            Choreographer.getInstance().postFrameCallback(this);
        }
    }

    private void report() {
        reported = true;
        boolean ok = nativeDone && nativeCode == 0 && surfaceLive && frames >= MIN_FRAMES;
        String line = (ok ? "ANDROID_APK_SELFTEST_OK" : "ANDROID_APK_SELFTEST_FAIL")
                + " choreographer_frames=" + frames
                + " surface=" + surfaceW + "x" + surfaceH
                + " ime_editor=" + view.onCheckIsTextEditor()
                + " native_code=" + nativeCode
                + " native_ms=" + nativeMs
                + " " + nativeSummary;
        if (ok) {
            Log.i(TAG, line);
        } else {
            Log.e(TAG, line);
        }
        writeResult(getExternalFilesDir(null), line);
        writeResult(getFilesDir(), line);
        paintStatus(ok);
    }

    private static void writeResult(File dir, String line) {
        if (dir == null) {
            return;
        }
        File out = new File(dir, "selftest.txt");
        try (FileOutputStream stream = new FileOutputStream(out)) {
            stream.write((line + "\n").getBytes(StandardCharsets.UTF_8));
        } catch (IOException e) {
            Log.e(TAG, "cannot write " + out + ": " + e);
        }
    }

    private void paintStatus(boolean ok) {
        if (!surfaceLive) {
            return;
        }
        SurfaceHolder holder = view.getHolder();
        Canvas canvas = holder.lockCanvas();
        if (canvas == null) {
            return;
        }
        canvas.drawColor(ok ? Color.rgb(24, 96, 48) : Color.rgb(128, 24, 24));
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(Color.WHITE);
        paint.setTextSize(48f);
        canvas.drawText(ok ? "ANDROID_APK_SELFTEST_OK" : "ANDROID_APK_SELFTEST_FAIL", 48f, 160f,
                paint);
        holder.unlockCanvasAndPost(canvas);
    }

    @Override
    public void surfaceCreated(SurfaceHolder holder) {
        surfaceLive = true;
    }

    @Override
    public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
        surfaceW = width;
        surfaceH = height;
    }

    @Override
    public void surfaceDestroyed(SurfaceHolder holder) {
        surfaceLive = false;
    }

    /** Editor surface: the IME attaches through onCreateInputConnection, not a hidden EditText. */
    static final class SpikeView extends SurfaceView {
        SpikeView(Context context) {
            super(context);
            setFocusable(true);
            setFocusableInTouchMode(true);
        }

        @Override
        public boolean onCheckIsTextEditor() {
            return true;
        }

        @Override
        public InputConnection onCreateInputConnection(EditorInfo outAttrs) {
            outAttrs.inputType = InputType.TYPE_CLASS_TEXT;
            outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN;
            return new BaseInputConnection(this, false);
        }
    }
}
