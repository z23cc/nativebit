package dev.nativebit.lifecycle;

import android.content.pm.ActivityInfo;
import android.os.Bundle;
import android.view.GestureDetector;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceControl;
import android.view.WindowInsetsController;
import dev.nativebit.android.NativeBitActivity;
import dev.nativebit.android.UiRuntime;
import dev.nativebit.android.VulkanTarget;
import dev.nativebit.android.WindowHost;

public final class UiActivity extends NativeBitActivity {
    private GestureDetector gestures;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        int bars = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
        getWindow().getInsetsController().setSystemBarsAppearance(bars, bars);
        ((UiRuntime) windowRuntime()).configure(getResources().getConfiguration().fontScale,
                getDisplay().getRefreshRate());
        gestures = new GestureDetector(this, new GestureDetector.SimpleOnGestureListener() {
            @Override public boolean onDown(MotionEvent event) { return acceptsInput(); }

            @Override public boolean onScroll(MotionEvent start, MotionEvent end, float dx, float dy) {
                if (!acceptsInput()) return false;
                ((UiRuntime) windowRuntime()).scroll(dy);
                requestFrame();
                return true;
            }
        });
        gestures.setIsLongpressEnabled(false);
    }

    @Override public boolean onTouchEvent(MotionEvent event) {
        return gestures.onTouchEvent(event) || super.onTouchEvent(event);
    }

    @Override protected WindowHost.Runtime createRuntime() { return new UiRuntime(); }

    @Override protected WindowHost.Endpoint createTarget(Surface ignored, SurfaceControl parent) {
        return new VulkanTarget(parent, ((UiRuntime) windowRuntime())::afterUpload);
    }

    @Override public boolean onKeyUp(int code, KeyEvent event) {
        switch (code) {
            case KeyEvent.KEYCODE_P -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
            case KeyEvent.KEYCODE_L -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE);
            case KeyEvent.KEYCODE_U -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT);
            case KeyEvent.KEYCODE_V -> setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE);
            case KeyEvent.KEYCODE_R -> recreate();
            case KeyEvent.KEYCODE_F -> finish();
            case KeyEvent.KEYCODE_PAGE_UP, KeyEvent.KEYCODE_PAGE_DOWN -> {
                if (acceptsInput()) {
                    ((UiRuntime) windowRuntime()).page(code == KeyEvent.KEYCODE_PAGE_DOWN);
                    requestFrame();
                }
            }
            case KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_T, KeyEvent.KEYCODE_D, KeyEvent.KEYCODE_X -> {
                if (acceptsInput()) {
                    ((UiRuntime) windowRuntime()).increment(code);
                    requestFrame();
                }
            }
            default -> { return super.onKeyUp(code, event); }
        }
        return true;
    }
}
