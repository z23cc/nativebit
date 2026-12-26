package dev.nativebit.lifecycle;

import android.content.pm.ActivityInfo;
import android.util.Log;
import android.view.KeyEvent;
import android.view.Surface;
import android.view.SurfaceControl;

import dev.nativebit.android.NativeBitActivity;
import dev.nativebit.android.VulkanTarget;
import dev.nativebit.android.WindowHost;
import dev.nativebit.android.WindowHost.Result;
import dev.nativebit.android.WindowHost.Status;

import java.util.concurrent.atomic.AtomicInteger;

/** Standalone device checks. Commands are compiled only into the probe APK. */
public final class VulkanActivity extends NativeBitActivity {
    private static final String TAG = "NativeBitVk";

    @Override public boolean onKeyUp(int code, KeyEvent event) {
        switch (code) {
            case KeyEvent.KEYCODE_P -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
            case KeyEvent.KEYCODE_L -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE);
            case KeyEvent.KEYCODE_U -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT);
            case KeyEvent.KEYCODE_V -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE);
            case KeyEvent.KEYCODE_R -> recreate();
            case KeyEvent.KEYCODE_F -> finish();
            case KeyEvent.KEYCODE_SPACE -> Log.i(TAG, "input=" + acceptsInput());
            default -> {
                if (code < KeyEvent.KEYCODE_0 || code > KeyEvent.KEYCODE_9 || code == KeyEvent.KEYCODE_8)
                    return super.onKeyUp(code, event);
                ((Model) windowRuntime()).command.set(code - KeyEvent.KEYCODE_0);
                requestFrame();
            }
        }
        return true;
    }

    @Override protected WindowHost.Endpoint createTarget(Surface ignored, SurfaceControl parent) {
        return new VulkanTarget(parent);
    }

    @Override protected WindowHost.Runtime createRuntime() { return new Model(); }

    private static final class Model implements WindowHost.Runtime {
        private final AtomicInteger command = new AtomicInteger();
        private boolean visible;
        private int remaining;

        public void cancel() {}
        public void endIme() {}
        public void occlude() { visible = false; }
        public void expose() { visible = true; remaining = 24; }
        public void viewport(WindowHost.Geometry g) { Log.i(TAG, "viewport=" + g); }
        public void shutdown() { Log.i(TAG, "shutdown"); }

        public Result step(long generation, long time, WindowHost.Submit submit) {
            if (!visible) return new Result(Status.NO_WORK, -1);
            int probe = command.getAndSet(0);
            Status status = submit.present(probe);
            if (status == Status.DEFERRED && probe != 0) command.compareAndSet(0, probe);
            if (status == Status.ACCEPTED) remaining--;
            if (remaining == 23 || remaining <= 0 || probe != 0 || status != Status.ACCEPTED)
                Log.i(TAG, "generation=" + generation + " probe=" + probe + " status=" + status
                        + " remaining=" + remaining);
            return new Result(status, remaining > 0 ? 0 : -1);
        }
    }
}
