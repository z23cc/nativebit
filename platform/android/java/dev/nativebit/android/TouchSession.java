package dev.nativebit.android;

/** One logical window, confined to the runtime thread. Coordinates here are view pixels. */
public final class TouchSession {
    public enum Action { DOWN, MOVE, UP, SECOND, LIFT, CANCEL }
    public record Sample(Action action, long ns, int id, float x, float y,
                         int id2, float x2, float y2, float slop, float vx, float vy) {}

    // Explicit values are shared with the MoonBit adapter.
    public enum Kind {
        DOWN(0), MOVE(1), UP(2), CANCEL(3),
        SCROLL_BEGIN(4), SCROLL_MOVE(5), SCROLL_END(6), SCROLL_CANCEL(7),
        PINCH_BEGIN(8), PINCH_MOVE(9), PINCH_END(10), PINCH_CANCEL(11),
        FLING_BEGIN(12), FLING_MOVE(13), FLING_END(14);

        public final int code;
        Kind(int code) { this.code = code; }
    }

    public interface Sink {
        /** DOWN returns reserved drag axes. A positive scroll result means the target moved. */
        int send(Kind kind, int seq, long ns, float x, float y, float dx, float dy);
    }

    private enum State { IDLE, PRESS, BRAKED, DRAG, SCROLL, PAIR, PINCH, FLING }
    private final Sink sink;
    private State state = State.IDLE;
    private int seq, first, second, axes;
    private float startX, startY, x, y, slop, spanX, spanY;
    private boolean moved;
    private long lastNs;

    public TouchSession(Sink sink) { this.sink = sink; }

    private int pointer(Kind kind, long ns) {
        return sink.send(kind, seq, ns, x, y, 0, 0);
    }

    private int scroll(Kind kind, long ns, float dx, float dy) {
        return sink.send(kind, seq, ns, startX, startY, dx, dy);
    }

    public void cancel(long ns) {
        switch (state) {
            case PRESS, DRAG -> pointer(Kind.CANCEL, ns);
            case SCROLL -> scroll(Kind.SCROLL_CANCEL, ns, 0, 0);
            case FLING -> scroll(Kind.FLING_END, ns, 0, 0);
            case PINCH -> sink.send(Kind.PINCH_CANCEL, seq, ns, x, y, 0, 1);
            default -> { }
        }
        state = State.IDLE;
    }

    public void sample(Sample s) {
        if (s.action == Action.CANCEL) {
            cancel(s.ns);
            return;
        }
        if (s.action == Action.DOWN) {
            boolean brake = flinging();
            cancel(s.ns);
            if (s.id2 != -1 || !Float.isFinite(s.slop) || s.slop < 0) return;
            if (s.id < 0 || !Float.isFinite(s.x) || !Float.isFinite(s.y)) return;
            if (++seq == 0) ++seq;
            first = s.id;
            startX = x = s.x;
            startY = y = s.y;
            slop = s.slop;
            lastNs = s.ns;
            moved = false;
            axes = brake ? 0 : pointer(Kind.DOWN, s.ns);
            state = brake ? State.BRAKED : State.PRESS;
            return;
        }
        if (state == State.IDLE || flinging()) return;
        if (!Float.isFinite(s.x) || !Float.isFinite(s.y)) {
            cancel(lastNs);
            return;
        }
        // Dispatch order defines the stream. A resampled MOVE can lead the physical UP.
        if (s.ns < lastNs) {
            s = new Sample(s.action, lastNs, s.id, s.x, s.y, s.id2, s.x2, s.y2, s.slop, s.vx, s.vy);
        }
        lastNs = s.ns;
        if (s.id2 != -1) {
            pair(s);
        } else if (first != s.id || state == State.PAIR || state == State.PINCH
                || (s.action != Action.MOVE && s.action != Action.UP)) {
            cancel(s.ns);
        } else {
            single(s);
        }
    }

    private void single(Sample s) {
        float dx = x - s.x, dy = y - s.y;
        x = s.x;
        y = s.y;
        if ((state == State.PRESS || state == State.BRAKED)
                && Math.hypot(x - startX, y - startY) >= slop) {
            int axis = Math.abs(x - startX) > Math.abs(y - startY) ? 1 : 2;
            if ((axes & axis) != 0) {
                state = State.DRAG;
                // A swipe row claims its press on Move, even when only the lift crossed slop.
                if (s.action == Action.UP) pointer(Kind.MOVE, s.ns);
            } else {
                if (state == State.PRESS) pointer(Kind.CANCEL, s.ns);
                state = State.SCROLL;
                moved = scroll(Kind.SCROLL_BEGIN, s.ns, startX - x, startY - y) > 0;
                dx = dy = 0;
            }
        }
        if (state == State.SCROLL) {
            if (dx != 0 || dy != 0) moved |= scroll(Kind.SCROLL_MOVE, s.ns, dx, dy) > 0;
            if (s.action == Action.UP) {
                scroll(Kind.SCROLL_END, s.ns, 0, 0);
                state = State.IDLE;
                if (moved && (s.vx != 0 || s.vy != 0)) {
                    state = State.FLING;
                    scroll(Kind.FLING_BEGIN, s.ns, -s.vx, -s.vy);
                }
            }
        } else if (s.action == Action.UP) {
            if (state == State.PRESS) {
                sink.send(Kind.UP, seq, s.ns, startX, startY, 0, 0);
            } else if (state == State.DRAG) pointer(Kind.UP, s.ns);
            state = State.IDLE;
        } else if (state == State.DRAG) {
            pointer(Kind.MOVE, s.ns);
        }
    }

    private void pair(Sample s) {
        boolean swap = s.id2 == first;
        int other = swap ? s.id : s.id2;
        boolean begin = s.action == Action.SECOND;
        boolean paired = state == State.PAIR || state == State.PINCH;
        if ((!swap && s.id != first) || other < 0 || other == first
                || !Float.isFinite(s.x2) || !Float.isFinite(s.y2) || begin == paired
                || (!begin && (other != second || (s.action != Action.MOVE && s.action != Action.LIFT)))) {
            cancel(s.ns);
            return;
        }
        if (begin) {
            cancel(s.ns);
            second = other;
            state = State.PAIR;
        }
        x = (s.x + s.x2) * 0.5f;
        y = (s.y + s.y2) * 0.5f;
        float u = swap ? s.x - s.x2 : s.x2 - s.x;
        float v = swap ? s.y - s.y2 : s.y2 - s.y;
        double span = Math.hypot(u, v);
        double old = Math.hypot(spanX, spanY);
        if (begin || old == 0 || span == 0) {
            spanX = u;
            spanY = v;
        } else if (state == State.PINCH || Math.hypot(u - spanX, v - spanY) >= slop) {
            if (state == State.PAIR) {
                state = State.PINCH;
                sink.send(Kind.PINCH_BEGIN, seq, s.ns, x, y, 0, 1);
            }
            if (u != spanX || v != spanY) {
                double radians = Math.atan2(spanY * u - spanX * v, spanX * u + spanY * v);
                sink.send(Kind.PINCH_MOVE, seq, s.ns, x, y,
                        (float) Math.toDegrees(radians), (float) (span / old));
            }
            spanX = u;
            spanY = v;
        }
        if (s.action == Action.LIFT) {
            if (state == State.PINCH) sink.send(Kind.PINCH_END, seq, s.ns, x, y, 0, 1);
            state = State.IDLE;
        }
    }

    boolean preparePage(long ns) {
        if (flinging()) cancel(ns);
        return state == State.IDLE;
    }

    public boolean flinging() { return state == State.FLING; }

    public void momentum(long ns, int dx, int dy, boolean done) {
        if (!flinging()) return;
        if ((dx != 0 || dy != 0) && scroll(Kind.FLING_MOVE, ns, dx, dy) == 0) done = true;
        if (done) cancel(ns);
    }
}
