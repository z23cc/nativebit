package dev.nativebit.lifecycle;

import android.app.Activity;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;

/** Debug APK only. Replay through the View, including an index swap on MOVE. */
final class TouchReplay {
    private final View view;
    private final long start = SystemClock.uptimeMillis();

    TouchReplay(Activity activity) {
        ViewGroup content = activity.findViewById(android.R.id.content);
        view = content.getChildAt(0);
    }

    void run(int key) {
        if (key == KeyEvent.KEYCODE_B) {
            var layout = view.getLayoutParams();
            float scale = view.getResources().getDisplayMetrics().density;
            boolean shrink = layout.width == ViewGroup.LayoutParams.MATCH_PARENT;
            layout.width = shrink ? Math.round(200 * scale) : ViewGroup.LayoutParams.MATCH_PARENT;
            layout.height = shrink ? Math.round(280 * scale) : ViewGroup.LayoutParams.MATCH_PARENT;
            view.setLayoutParams(layout);
            return;
        }
        send(MotionEvent.ACTION_DOWN, 1, false, 0.05f, 0);
        send(MotionEvent.ACTION_POINTER_DOWN | (1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT),
                2, false, 0.05f, 0);
        send(MotionEvent.ACTION_MOVE, 2, true, 0.07f, 0);
        if (key == KeyEvent.KEYCODE_J) {
            send(MotionEvent.ACTION_POINTER_DOWN | (2 << MotionEvent.ACTION_POINTER_INDEX_SHIFT),
                    3, true, 0.07f, 0);
            send(MotionEvent.ACTION_CANCEL, 3, true, 0.07f, 0);
        } else {
            send(MotionEvent.ACTION_POINTER_UP, 2, true, 0.07f,
                    key == KeyEvent.KEYCODE_C ? MotionEvent.FLAG_CANCELED : 0);
            send(MotionEvent.ACTION_UP, 1, false, 0.07f, 0);
        }
    }

    private void send(int action, int n, boolean reverse, float radius, int flags) {
        var props = new MotionEvent.PointerProperties[n];
        var coords = new MotionEvent.PointerCoords[n];
        for (int i = 0; i < n; i++) {
            boolean left = i == (reverse ? 1 : 0);
            props[i] = new MotionEvent.PointerProperties();
            props[i].id = i == 2 ? 17 : left ? 7 : 13;
            props[i].toolType = MotionEvent.TOOL_TYPE_FINGER;
            coords[i] = new MotionEvent.PointerCoords();
            coords[i].x = view.getWidth() * (0.23f + (left ? -radius : radius));
            coords[i].y = view.getHeight() * (i == 2 ? 0.33f : 0.235f);
            coords[i].pressure = 1;
        }
        MotionEvent event = MotionEvent.obtain(start, SystemClock.uptimeMillis(), action, n, props,
                coords, 0, 0, 1, 1, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, flags);
        try {
            view.dispatchTouchEvent(event);
        } finally {
            event.recycle();
        }
    }
}
