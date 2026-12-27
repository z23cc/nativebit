package dev.nativebit.android;

import android.app.Activity;
import android.graphics.Insets;
import android.hardware.display.DisplayManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.util.Log;
import android.view.Choreographer;
import android.view.Display;
import android.view.Surface;
import android.view.SurfaceControl;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.ViewConfiguration;
import android.view.WindowInsets;
import android.widget.TextView;

import java.util.function.LongConsumer;

/** Android 16 shell. Runtime objects belong to the logical window, never the Activity. */
public abstract class NativeBitActivity extends Activity implements SurfaceHolder.Callback2 {
    private static final class ProcessLoop implements WindowHost.Loop {
        static final ProcessLoop INSTANCE = new ProcessLoop();
        final Handler ui = new Handler(Looper.getMainLooper());
        final Handler worker;

        private ProcessLoop() {
            HandlerThread thread = new HandlerThread("NativeBit");
            thread.start();
            worker = new Handler(thread.getLooper());
        }

        public void runtime(Runnable task) { worker.post(task); }
        public void main(Runnable task) { ui.post(task); }
        public void later(long delayMs, Runnable task) { ui.postDelayed(task, delayMs); }
        public void vsync(LongConsumer task) {
            Choreographer.getInstance().postFrameCallback(task::accept);
        }
    }

    private static final class Window {
        final WindowHost host;
        final WindowHost.Runtime runtime;
        NativeBitActivity owner;
        String fault;

        Window(WindowHost.Runtime runtime) {
            this.runtime = runtime;
            host = new WindowHost(ProcessLoop.INSTANCE, runtime, message -> {
                fault = message;
                Log.e("NativeBit", message);
                if (owner != null) owner.showFailure(message);
            });
        }
    }

    private Window window;
    private SurfaceView view;
    private TouchInput touch;
    private WindowInsets insets;
    private long binding;
    private long surface;
    private int width;
    private int height;

    // A half-turn can leave the Surface dimensions and all Insets unchanged.
    private final DisplayManager.DisplayListener displayListener = new DisplayManager.DisplayListener() {
        public void onDisplayAdded(int id) {}
        public void onDisplayRemoved(int id) {}
        public void onDisplayChanged(int id) {
            Display display = view == null ? null : view.getDisplay();
            if (display != null && display.getDisplayId() == id) updateViewport();
        }
    };

    /** Construct a detached adapter only. Initialize the engine on its first worker call. */
    protected abstract WindowHost.Runtime createRuntime();

    /** Must not retain the Activity. Access Surface only during synchronous presentation. */
    protected abstract WindowHost.Endpoint createTarget(Surface surface, SurfaceControl parent);

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        Window retained = (Window) getLastNonConfigurationInstance();
        window = retained != null ? retained : new Window(createRuntime());
        binding = window.host.bind();
        window.owner = this;
        if (window.fault != null) {
            showFailure(window.fault);
            return;
        }
        view = window.runtime instanceof WindowHost.EditorRuntime
                ? new EditorView(this, window.host, binding) : new SurfaceView(this);
        if (window.runtime instanceof WindowHost.TouchRuntime) {
            touch = new TouchInput(window.host, binding, ViewConfiguration.get(this));
            view.setOnTouchListener(touch);
        }
        view.getHolder().addCallback(this);
        view.setOnApplyWindowInsetsListener((v, value) -> {
            insets = value;
            updateViewport();
            return value;
        });
        setContentView(view);
        if (view instanceof EditorView) view.requestFocus();
        getSystemService(DisplayManager.class).registerDisplayListener(displayListener, ProcessLoop.INSTANCE.ui);
        view.requestApplyInsets();
    }

    private void showFailure(String message) {
        TextView error = new TextView(this);
        error.setGravity(android.view.Gravity.CENTER);
        error.setOnApplyWindowInsetsListener((v, insets) -> {
            Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            v.setPadding(safe.left, safe.top, safe.right, safe.bottom);
            return insets;
        });
        error.setText(message);
        setContentView(error);
    }

    @Override public final Object onRetainNonConfigurationInstance() { return window; }

    @Override protected void onResume() {
        super.onResume();
        window.host.resume(binding);
    }

    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        if (touch != null) {
            if (!focused) touch.clear();
            window.host.focus(binding, focused);
        }
    }

    @Override protected void onPause() {
        if (touch != null) touch.clear();
        window.host.pause(binding);
        super.onPause();
    }

    @Override protected void onDestroy() {
        if (view != null) getSystemService(DisplayManager.class).unregisterDisplayListener(displayListener);
        if (window.owner == this) window.owner = null;
        window.host.destroy(binding, isChangingConfigurations());
        super.onDestroy();
    }

    @Override public final void surfaceCreated(SurfaceHolder holder) {
        width = height = 0;
        surface = window.host.created(binding, createTarget(holder.getSurface(), view.getSurfaceControl()));
    }

    @Override public final void surfaceChanged(SurfaceHolder holder, int format, int w, int h) {
        width = w;
        height = h;
        updateViewport();
    }

    private void updateViewport() {
        if (surface == 0 || insets == null || view.getDisplay() == null) return;
        Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
        int ime = insets.getInsets(WindowInsets.Type.ime()).bottom;
        float density = getResources().getDisplayMetrics().density;
        window.host.changed(binding, surface, new WindowHost.Geometry(width, height, density,
                view.getDisplay().getRotation(), safe.left, safe.top, safe.right, safe.bottom,
                insets.isVisible(WindowInsets.Type.ime()), ime));
    }

    @Override public final void surfaceRedrawNeededAsync(SurfaceHolder holder, Runnable done) {
        window.host.redraw(binding, surface, done);
    }

    @Override public final void surfaceRedrawNeeded(SurfaceHolder holder) {
        window.host.redraw(binding, surface, () -> {});
    }

    @Override public final void surfaceDestroyed(SurfaceHolder holder) {
        long old = surface;
        surface = 0;
        window.host.removed(binding, old);
    }

    protected final boolean acceptsInput() { return window.host.acceptsInput(binding); }
    protected final void requestFrame() { window.host.requestFrame(binding); }
    protected final WindowHost.Runtime windowRuntime() { return window.runtime; }
}
