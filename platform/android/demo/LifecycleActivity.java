package dev.nativebit.lifecycle;

import android.graphics.Canvas;
import android.os.SystemClock;
import android.util.Log;
import android.view.KeyEvent;
import android.view.Surface;
import android.view.SurfaceControl;

import dev.nativebit.android.NativeBitActivity;
import dev.nativebit.android.WindowHost;
import dev.nativebit.android.WindowHost.Geometry;
import dev.nativebit.android.WindowHost.Result;
import dev.nativebit.android.WindowHost.Status;

import java.util.concurrent.atomic.AtomicBoolean;

/** Device harness for window ownership only. No application or Vulkan renderer. */
public final class LifecycleActivity extends NativeBitActivity {
    private static final String TAG = "NativeBitLifecycle";
    private static final AtomicBoolean stall = new AtomicBoolean();

    // Delivering a new intent pauses the resumed Activity and would close the input gate.
    @Override public boolean onKeyUp(int code, KeyEvent event) {
        switch (code) {
            case KeyEvent.KEYCODE_S -> {
                stall.set(true);
                requestFrame();
            }
            case KeyEvent.KEYCODE_R -> recreate();
            case KeyEvent.KEYCODE_F -> finish();
            case KeyEvent.KEYCODE_SPACE -> Log.i(TAG, "input=" + acceptsInput());
            default -> { return super.onKeyUp(code, event); }
        }
        return true;
    }

    @Override protected void onPause() {
        long start = SystemClock.elapsedRealtime();
        super.onPause();
        Log.i(TAG, "pause_ms=" + (SystemClock.elapsedRealtime() - start));
    }

    @Override protected WindowHost.Runtime createRuntime() {
        Log.i(TAG, "new_window");
        return new Model();
    }

    private static final class Model implements WindowHost.Runtime {
        private boolean visible;
        private long frames;

        public void cancel() { Log.i(TAG, "cancel"); }
        public void endIme() { Log.i(TAG, "end_ime"); }
        public void occlude() { visible = false; }
        public void expose() { visible = true; }
        public void viewport(Geometry value) { Log.i(TAG, "viewport=" + value); }
        public void shutdown() { Log.i(TAG, "shutdown"); }

        public Result step(long generation, long nanos, WindowHost.Submit submit) {
            if (!visible) return new Result(Status.NO_WORK, -1);
            if (stall.getAndSet(false)) {
                Log.i(TAG, "layout_begin=" + generation);
                SystemClock.sleep(2000);
                Log.i(TAG, "layout_end=" + generation);
            }
            Status result = submit.present(frames + 1);
            if (result == Status.ACCEPTED) frames++;
            Log.i(TAG, "step=" + generation + " status=" + result + " frames=" + frames);
            return new Result(result, -1);
        }
    }

    @Override protected WindowHost.Target createTarget(Surface surface, SurfaceControl parent) {
        return new CanvasTarget(surface);
    }

    private record CanvasTarget(Surface surface) implements WindowHost.Target {
        public Status present(long id, Geometry geometry, long frame) {
            try {
                Canvas canvas = surface.lockCanvas(null);
                try {
                    canvas.drawColor(frame % 2 == 0 ? 0xff136459 : 0xff183456);
                } finally {
                    surface.unlockCanvasAndPost(canvas);
                }
                Log.i(TAG, "present=" + id);
                return Status.ACCEPTED;
            } catch (IllegalArgumentException | Surface.OutOfResourcesException error) {
                Log.e(TAG, "Canvas submission failed", error);
                return Status.FATAL;
            }
        }

        public void retire(long id) { Log.i(TAG, "retire=" + id); }
    }
}
