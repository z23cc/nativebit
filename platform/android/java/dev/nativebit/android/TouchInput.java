package dev.nativebit.android;

import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;

/** UI thread sampler. A MotionEvent never crosses the thread boundary. */
final class TouchInput implements View.OnTouchListener {
    private final WindowHost host;
    private final long binding;
    private final int slop, minSpeed, maxSpeed;
    private VelocityTracker velocity;

    TouchInput(WindowHost host, long binding, ViewConfiguration config) {
        this.host = host;
        this.binding = binding;
        slop = config.getScaledTouchSlop();
        minSpeed = config.getScaledMinimumFlingVelocity();
        maxSpeed = config.getScaledMaximumFlingVelocity();
    }

    void clear() {
        if (velocity != null) velocity.recycle();
        velocity = null;
    }

    @Override public boolean onTouch(View view, MotionEvent e) {
        int count = e.getPointerCount();
        TouchSession.Action action = switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN -> TouchSession.Action.DOWN;
            case MotionEvent.ACTION_MOVE -> TouchSession.Action.MOVE;
            case MotionEvent.ACTION_UP -> TouchSession.Action.UP;
            case MotionEvent.ACTION_POINTER_DOWN -> TouchSession.Action.SECOND;
            case MotionEvent.ACTION_POINTER_UP -> TouchSession.Action.LIFT;
            default -> TouchSession.Action.CANCEL;
        };
        if (count > 2 || (e.getFlags() & MotionEvent.FLAG_CANCELED) != 0)
            action = TouchSession.Action.CANCEL;
        if (action == TouchSession.Action.DOWN) {
            clear();
            velocity = VelocityTracker.obtain();
        }
        if (velocity == null) return true;
        velocity.addMovement(e);
        float vx = 0, vy = 0;
        if (action == TouchSession.Action.UP) {
            velocity.computeCurrentVelocity(1000, maxSpeed);
            vx = velocity.getXVelocity(e.getPointerId(0));
            vy = velocity.getYVelocity(e.getPointerId(0));
            if (Math.abs(vx) < minSpeed) vx = 0;
            if (Math.abs(vy) < minSpeed) vy = 0;
        }
        int second = count == 2 ? e.getPointerId(1) : -1;
        if (action == TouchSession.Action.MOVE || action == TouchSession.Action.UP) {
            for (int i = 0; i < e.getHistorySize(); i++) {
                if (!host.touch(binding, new TouchSession.Sample(TouchSession.Action.MOVE,
                        e.getHistoricalEventTimeNanos(i), e.getPointerId(0),
                        e.getHistoricalX(0, i), e.getHistoricalY(0, i), second,
                        second < 0 ? 0 : e.getHistoricalX(1, i),
                        second < 0 ? 0 : e.getHistoricalY(1, i), slop, 0, 0))) {
                    clear();
                    return true;
                }
            }
        }
        boolean sent = host.touch(binding, new TouchSession.Sample(action, e.getEventTimeNanos(),
                e.getPointerId(0), e.getX(), e.getY(), second, second < 0 ? 0 : e.getX(1),
                second < 0 ? 0 : e.getY(1), slop, vx, vy));
        if (!sent || action == TouchSession.Action.UP || action == TouchSession.Action.CANCEL
                || action == TouchSession.Action.LIFT) clear();
        return sent || action != TouchSession.Action.DOWN;
    }
}
