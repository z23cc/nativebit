package dev.nativebit.androidspike;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Rect;
import android.os.Build;
import android.os.Bundle;
import android.text.InputType;
import android.util.DisplayMetrics;
import android.util.Log;
import android.view.Choreographer;
import android.view.PixelCopy;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowInsets;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.widget.FrameLayout;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * P4.5 Android spike shell (docs/phase4-spec.md §4.3): standard Activity + SurfaceView +
 * Choreographer + View.onCreateInputConnection. The native self-test (MoonBit core + Vulkan 1.1
 * offscreen NBFP v1 render + real WorkbenchApp frames) runs on a background thread; once it is
 * done, check two window submissions, a PixelCopy sample and MIN_FRAMES callbacks. One
 * ANDROID_APK_SELFTEST_OK / _FAIL line goes to logcat and to selftest.txt in
 * getExternalFilesDir(null) and getFilesDir().
 */
public final class SpikeActivity extends Activity
        implements SurfaceHolder.Callback2, Choreographer.FrameCallback {
    static final String TAG = "NativeBitSpike";
    private static final int MIN_FRAMES = 30;
    private static final long MAX_WAIT_NS = 20_000_000_000L;

    private static final ExecutorService RENDER = Executors.newSingleThreadExecutor();
    private final Object windowLock = new Object();
    private final long[] windowHandle = new long[1];
    private int generation;
    private Runnable redrawFinished;
    private int presented;
    private int sampleHash;
    private int windowFailures;
    private String windowEvidence = "";
    private String sampleAlpha = "0/0";
    private boolean resumed;
    private boolean windowChecked;
    private boolean windowOK;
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

    static native int nativePresent(Surface surface, int width, int height, int generation,
            long[] handle, String[] evidence);

    static native void nativeRelease(long handle);

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        view = new SpikeView(this);
        view.getHolder().addCallback(this);
        // SurfaceView may call surfaceChanged from inside layout, before this listener.
        // Either callback may be last, so both invalidate and schedule the new geometry.
        view.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
            @Override
            public void onLayoutChange(View v, int left, int top, int right, int bottom,
                    int oldLeft, int oldTop, int oldRight, int oldBottom) {
                if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) {
                    requestWindow();
                }
            }
        });
        // Resize the actual Surface, since padding inside a SurfaceView does not change
        // the Vulkan framebuffer or keep it clear of Android's system bars.
        FrameLayout content = new FrameLayout(this);
        content.setFitsSystemWindows(true);
        content.addView(view);
        setContentView(content);
        view.requestFocus();
        startNs = System.nanoTime();
        // Anonymous classes, not lambdas: android.jar has no LambdaMetafactory for javac.
        RENDER.execute(new Runnable() {
            @Override
            public void run() {
                runNative();
            }
        });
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
                requestWindow();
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
        if (nativeDone && (nativeCode != 0 || (windowChecked && frames >= MIN_FRAMES) || timedOut)) {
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
        boolean ok = nativeDone && nativeCode == 0 && surfaceLive && frames >= MIN_FRAMES
                && windowChecked && windowOK && windowFailures == 0;
        String line = (ok ? "ANDROID_APK_SELFTEST_OK" : "ANDROID_APK_SELFTEST_FAIL")
                + " session=" + startNs + " choreographer_frames=" + frames
                + " surface=" + surfaceW + "x" + surfaceH
                + " presented=" + presented + " sample=" + Integer.toHexString(sampleHash)
                + " ime_editor=" + view.onCheckIsTextEditor()
                + " native_code=" + nativeCode
                + " native_ms=" + nativeMs
                + " " + nativeSummary;
        if (ok) {
            Log.i(TAG, line);
        } else {
            Log.e(TAG, line);
        }
        writeResult(getExternalFilesDir(null), "selftest.txt", line);
        writeResult(getFilesDir(), "selftest.txt", line);
    }

    private static void writeResult(File dir, String name, String line) {
        if (dir == null) {
            return;
        }
        File out = new File(dir, name);
        try (FileOutputStream stream = new FileOutputStream(out)) {
            stream.write((line + "\n").getBytes(StandardCharsets.UTF_8));
        } catch (IOException e) {
            Log.e(TAG, "cannot write " + out + ": " + e);
        }
    }

    // Crossing this lock on destruction waits for a current two-frame burst to release
    // its ANativeWindow. A queued burst never starts against a later surface generation.
    private void invalidateWindow() {
        synchronized (windowLock) {
            generation++;
            if (windowHandle[0] != 0) {
                nativeRelease(windowHandle[0]);
                windowHandle[0] = 0;
            }
        }
        windowChecked = false;
        windowOK = false;
        presented = 0;
        sampleHash = 0;
        windowEvidence = "";
        sampleAlpha = "0/0";
        if (!resumed || !surfaceLive || (nativeDone && nativeCode != 0)) finishRedraw();
    }

    private void finishRedraw() {
        Runnable finished = redrawFinished;
        redrawFinished = null;
        if (finished != null) finished.run();
    }

    @Override
    public void surfaceRedrawNeeded(SurfaceHolder holder) {
        requestWindow();
    }

    @Override
    public void surfaceRedrawNeededAsync(SurfaceHolder holder, Runnable drawingFinished) {
        // Keep the SurfaceView redraw pending until this generation has actually submitted.
        finishRedraw();
        redrawFinished = drawingFinished;
        requestWindow();
    }

    private void requestWindow() {
        invalidateWindow();
        if (!resumed || !surfaceLive || !nativeDone || nativeCode != 0
                || surfaceW <= 0 || surfaceH <= 0) {
            return;
        }
        // singleTop rotation intents resume the Activity before the new Surface arrives.
        int orientation = getRequestedOrientation();
        if ((orientation == ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE && surfaceW <= surfaceH)
                || (orientation == ActivityInfo.SCREEN_ORIENTATION_PORTRAIT && surfaceW > surfaceH)) {
            finishRedraw();
            return;
        }
        final int epoch = generation;
        view.postOnAnimation(new Runnable() {
            @Override
            public void run() {
                if (generation == epoch) presentWindow(epoch);
            }
        });
    }

    private void presentWindow(final int epoch) {
        if (!geometryMatches(surfaceW, surfaceH)) {
            Log.i(TAG, "window generation " + generation + " waits for layout " + geometry());
            return;
        }
        final int width = surfaceW;
        final int height = surfaceH;
        final Surface surface = view.getHolder().getSurface();
        RENDER.execute(new Runnable() {
            @Override
            public void run() {
                final int count;
                final String[] evidence = new String[1];
                synchronized (windowLock) {
                    if (generation != epoch) return;
                    count = nativePresent(surface, width, height, epoch, windowHandle, evidence);
                }
                view.postOnAnimation(new Runnable() {
                    @Override
                    public void run() {
                        if (generation != epoch) return;
                        presented = count;
                        windowEvidence = evidence[0] == null ? "" : evidence[0];
                        finishRedraw();
                        if (count != 2) {
                            windowResult(false, "present");
                            return;
                        }
                        Runnable sample = new Runnable() {
                            @Override
                            public void run() {
                                if (generation == epoch) verifyPixels(epoch, width, height);
                            }
                        };
                        // The swapchain and the containing window redraw independently during
                        // rotation. Wait for HWUI to commit the new layout before sampling it.
                        if (Build.VERSION.SDK_INT >= 29 && view.isHardwareAccelerated()) {
                            view.getViewTreeObserver().registerFrameCommitCallback(sample);
                            view.invalidate();
                        } else {
                            view.postOnAnimation(sample);
                        }
                    }
                });
            }
        });
    }

    private boolean geometryMatches(int width, int height) {
        Rect frame = view.getHolder().getSurfaceFrame();
        return view.getWidth() == width && view.getHeight() == height
                && frame.width() == width && frame.height() == height;
    }

    private String geometry() {
        Rect frame = view.getHolder().getSurfaceFrame();
        return "view=" + view.getWidth() + "x" + view.getHeight()
                + " frame=" + frame.width() + "x" + frame.height() + " ime=" + imeBottom();
    }

    private String imeBottom() {
        WindowInsets insets = view.getRootWindowInsets();
        if (insets == null || Build.VERSION.SDK_INT < 30) return "NA";
        return Integer.toString(insets.getInsets(WindowInsets.Type.ime()).bottom);
    }

    // The sample belongs to this generation only while the view, the Surface frame and the burst
    // agree on one size. Relayouts and surface changes end the generation before this callback.
    private void verifyPixels(final int epoch, final int width, final int height) {
        if (!geometryMatches(width, height)) {
            windowResult(false, "geometry_before_copy");
            return;
        }
        final Bitmap sample = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888);
        PixelCopy.request(view, sample, new PixelCopy.OnPixelCopyFinishedListener() {
            @Override
            public void onPixelCopyFinished(int result) {
                if (generation != epoch) return;
                if (!geometryMatches(width, height)) {
                    windowResult(false, "geometry_after_copy");
                    return;
                }
                if (result != PixelCopy.SUCCESS) {
                    windowResult(false, "pixelcopy_" + result);
                    return;
                }
                int[] pixels = new int[64 * 64];
                sample.getPixels(pixels, 0, 64, 0, 0, 64, 64);
                int min = 765;
                int max = 0;
                int alphaMin = 255;
                int alphaMax = 0;
                for (int pixel : pixels) {
                    int sum = Color.red(pixel) + Color.green(pixel) + Color.blue(pixel);
                    min = Math.min(min, sum);
                    max = Math.max(max, sum);
                    alphaMin = Math.min(alphaMin, Color.alpha(pixel));
                    alphaMax = Math.max(alphaMax, Color.alpha(pixel));
                }
                sampleHash = Arrays.hashCode(pixels);
                sampleAlpha = alphaMin + "/" + alphaMax;
                windowResult(max - min >= 64, "rgb_range_" + (max - min));
            }
        }, view.getHandler());
    }

    private void windowResult(boolean ok, String detail) {
        // The host polls window.txt. A later relayout must not hide the first failed sample.
        boolean publish = windowFailures == 0;
        if (!ok) windowFailures++;
        String event = windowEvent(ok ? "OK" : "FAIL") + " detail=" + detail;
        if (ok) Log.i(TAG, event);
        else Log.e(TAG, event);
        if (publish) writeResult(getFilesDir(), "window.txt", event);
        windowChecked = true;
        windowOK = ok;
    }

    // Native evidence ties the Vulkan device, this generation and both frames' timings together.
    private String windowEvent(String status) {
        DisplayMetrics metrics = getResources().getDisplayMetrics();
        return "ANDROID_WINDOW_" + status + " session=" + startNs + " generation=" + generation
                + " surface=" + surfaceW + "x" + surfaceH + " presented=" + presented
                + " sample=" + Integer.toHexString(sampleHash) + " failures=" + windowFailures
                + " density=" + metrics.density + " dpi=" + metrics.densityDpi + " scale=2"
                + " " + geometry() + " alpha=" + sampleAlpha
                + (windowEvidence.isEmpty() ? "" : " " + windowEvidence);
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumed = true;
        requestWindow();
    }

    @Override
    protected void onPause() {
        // The IME may resize a still-live Surface while the Activity is leaving the screen.
        // Retire the foreground burst now, but only surfaceDestroyed can acknowledge teardown.
        resumed = false;
        invalidateWindow();
        super.onPause();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        // The harness rotates this Activity only, leaving system rotation settings untouched.
        String orientation = intent.getStringExtra("probe_orientation");
        if ("landscape".equals(orientation)) {
            setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE);
        } else if ("portrait".equals(orientation)) {
            setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
        }
    }

    @Override
    public void surfaceCreated(SurfaceHolder holder) {
        surfaceLive = true;
    }

    @Override
    public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
        surfaceW = width;
        surfaceH = height;
        requestWindow();
    }

    @Override
    public void surfaceDestroyed(SurfaceHolder holder) {
        surfaceLive = false;
        invalidateWindow();
        surfaceW = surfaceH = 0;
        String event = windowEvent("DESTROYED");
        Log.i(TAG, event);
        if (windowFailures == 0) writeResult(getFilesDir(), "window.txt", event);
    }

    @Override
    protected void onDestroy() {
        Choreographer.getInstance().removeFrameCallback(this);
        super.onDestroy();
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
