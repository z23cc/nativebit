package dev.nativebit.android;

import dev.nativebit.android.TouchSession.Action;
import dev.nativebit.android.TouchSession.Kind;
import dev.nativebit.android.TouchSession.Sample;
import java.util.ArrayList;
import java.util.List;

public final class TouchSessionTest {
    private record Event(Kind kind, int seq, long ns, float x, float y, float dx, float dy) {}

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static final class Trace {
        final List<Event> events = new ArrayList<>();
        final TouchSession session;
        long ns;

        Trace(int axes) {
            session = new TouchSession((kind, seq, time, x, y, dx, dy) -> {
                events.add(new Event(kind, seq, time, x, y, dx, dy));
                return switch (kind) {
                    case DOWN -> axes;
                    case SCROLL_BEGIN, SCROLL_MOVE, SCROLL_END -> 1;
                    default -> 0;
                };
            });
        }

        long next() { return ns += 10_000_000; }

        void one(Action action, float x, float y) {
            session.sample(new Sample(action, next(), 7, x, y, -1, 0, 0, 8, 0, 0));
        }

        void pair(Action action, int id, float x, float y, int id2, float x2, float y2) {
            session.sample(new Sample(action, next(), id, x, y, id2, x2, y2, 8, 0, 0));
        }

        void expect(Kind... kinds) {
            check(events.stream().map(Event::kind).toList().equals(List.of(kinds)),
                    "Expected " + List.of(kinds) + ", got " + events);
        }

        Event last(Kind kind) {
            Event event = events.get(events.size() - 1);
            check(event.kind == kind, "Expected " + kind + " last, got " + events);
            return event;
        }
    }

    private static void tapAndCancel() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 40);
        t.one(Action.UP, 27, 40);
        t.expect(Kind.DOWN, Kind.UP);
        Event down = t.events.get(0);
        Event up = t.last(Kind.UP);
        check(down.seq != 0 && down.seq == up.seq && up.ns == t.ns && up.x == 20 && up.y == 40,
                "Wrong tap identity or coordinates: " + t.events);
        t.one(Action.DOWN, 20, 40);
        int seq = t.last(Kind.DOWN).seq;
        check(seq != 0 && seq != down.seq, "Reused press sequence");
        t.session.cancel(t.next());
        t.session.cancel(t.next());
        t.one(Action.MOVE, 20, 10);
        t.one(Action.UP, 20, 10);
        t.expect(Kind.DOWN, Kind.UP, Kind.DOWN, Kind.CANCEL);
        check(t.last(Kind.CANCEL).seq == seq, "Cancelled wrong press");
    }

    private static void scroll(boolean crossOnUp, int axes) {
        Trace t = new Trace(axes);
        t.one(Action.DOWN, 30, 80);
        t.one(Action.MOVE, 31, 78);
        check(t.events.stream().allMatch(e -> e.kind == Kind.DOWN || e.kind == Kind.MOVE),
                "Scroll below slop: " + t.events);
        t.events.clear();
        t.one(crossOnUp ? Action.UP : Action.MOVE, 32, 50);
        if (!crossOnUp) {
            t.one(Action.MOVE, 32, 40);
            Event move = t.last(Kind.SCROLL_MOVE);
            check(move.dy == 10, "Non-incremental scroll: " + move);
            t.one(Action.UP, 32, 40);
        }
        check(t.events.size() >= 3 && t.events.get(0).kind == Kind.CANCEL
                && t.events.get(1).kind == Kind.SCROLL_BEGIN, "Missing handoff: " + t.events);
        t.last(Kind.SCROLL_END);
        boolean moved = false;
        for (int i = 1; i < t.events.size() - 1; i++) {
            Event e = t.events.get(i);
            check(i == 1 || e.kind == Kind.SCROLL_MOVE, "Unexpected scroll phase: " + e);
            check(e.x == 30 && e.y == 80, "Scroll left DOWN anchor: " + e);
            moved |= e.dy > 0;
        }
        check(moved, "Upward motion lost: " + t.events);
    }

    private static void reservedDrag(boolean horizontal) {
        Trace t = new Trace(horizontal ? 1 : 2);
        t.one(Action.DOWN, 10, 10);
        t.one(Action.MOVE, horizontal ? 40 : 12, horizontal ? 12 : 40);
        t.one(Action.MOVE, horizontal ? 41 : 90, horizontal ? 90 : 41);
        t.one(Action.UP, horizontal ? 41 : 90, horizontal ? 90 : 41);
        t.expect(Kind.DOWN, Kind.MOVE, Kind.MOVE, Kind.UP);
        int seq = t.events.get(0).seq;
        check(seq != 0 && t.events.stream().allMatch(e -> e.seq == seq),
                "Drag changed press sequence: " + t.events);
    }

    private static void reservedDragOnUp() {
        Trace t = new Trace(1);
        t.one(Action.DOWN, 20, 40);
        t.one(Action.UP, 45, 40);
        t.expect(Kind.DOWN, Kind.MOVE, Kind.UP);
        Event move = t.events.get(1);
        check(move.x == 45 && move.y == 40 && move.seq == t.events.get(0).seq
                && move.seq == t.last(Kind.UP).seq, "Missing final drag position: " + t.events);
    }

    private static void staleRelease() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 50);
        t.session.sample(new Sample(Action.UP, t.next(), 13, 20, 50, -1, 0, 0, 8, 0, 0));
        check(t.events.stream().noneMatch(e -> e.kind == Kind.UP),
                "Different pointer completed the press: " + t.events);
    }

    private static void twoFingerTap() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 50);
        t.pair(Action.SECOND, 7, 20, 50, 13, 100, 50);
        t.pair(Action.LIFT, 13, 101, 50, 7, 20, 50);
        t.one(Action.UP, 20, 50);
        check(t.events.stream().filter(e -> e.kind == Kind.DOWN).count() == 1
                && t.events.stream().anyMatch(e -> e.kind == Kind.CANCEL)
                && t.events.stream().noneMatch(e -> e.kind == Kind.UP || e.kind == Kind.PINCH_MOVE),
                "Sub-threshold pair promoted to tap or zoom: " + t.events);
    }

    private static void pinch() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 100);
        t.pair(Action.SECOND, 13, 100, 100, 7, 20, 100);
        t.pair(Action.MOVE, 7, 20, 100, 13, 101, 100);
        check(t.events.stream().noneMatch(e -> e.kind == Kind.PINCH_MOVE),
                "Pinch below slop: " + t.events);
        t.pair(Action.MOVE, 13, 140, 100, 7, 20, 100);
        t.expect(Kind.DOWN, Kind.CANCEL, Kind.PINCH_BEGIN, Kind.PINCH_MOVE);
        check(t.last(Kind.PINCH_MOVE).dy > 1, "Outward pinch lost: " + t.events);
        t.pair(Action.MOVE, 7, 20, 100, 13, 200, 100);
        Event zoom = t.last(Kind.PINCH_MOVE);
        check(zoom.x == 110 && zoom.y == 100 && zoom.dx == 0 && zoom.dy == 1.5f,
                "Expected midpoint and incremental scale: " + zoom);
        // In screen coordinates, right to up is counterclockwise. Swap indices again.
        t.pair(Action.MOVE, 13, 110, 10, 7, 110, 190);
        Event rotation = t.last(Kind.PINCH_MOVE);
        check(Math.abs(rotation.dx - 90) < 0.001f && rotation.dy == 1,
                "Wrong rotation after pointer reorder: " + rotation);
        t.pair(Action.LIFT, 7, 110, 190, 13, 110, 10);
        t.one(Action.MOVE, 110, 160);
        t.one(Action.UP, 110, 160);
        t.expect(Kind.DOWN, Kind.CANCEL, Kind.PINCH_BEGIN, Kind.PINCH_MOVE,
                Kind.PINCH_MOVE, Kind.PINCH_MOVE, Kind.PINCH_END);
    }

    private static void cancelGestures() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 50);
        t.one(Action.MOVE, 20, 20);
        t.session.cancel(t.next());
        t.last(Kind.SCROLL_CANCEL);
        int count = t.events.size();
        t.session.cancel(t.next());
        t.one(Action.UP, 20, 20);
        check(t.events.size() == count, "Stale scroll tail: " + t.events);

        t.events.clear();
        t.one(Action.DOWN, 20, 50);
        t.pair(Action.SECOND, 7, 20, 50, 13, 100, 50);
        t.pair(Action.MOVE, 7, 20, 50, 13, 140, 50);
        t.one(Action.CANCEL, 20, 50); // Android maps a third contact to CANCEL.
        t.pair(Action.LIFT, 13, 140, 50, 7, 20, 50);
        t.one(Action.UP, 20, 50);
        t.expect(Kind.DOWN, Kind.CANCEL, Kind.PINCH_BEGIN, Kind.PINCH_MOVE, Kind.PINCH_CANCEL);
    }

    private static void resampledMoveBeforeUp() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 100);
        t.one(Action.MOVE, 20, 60);
        t.one(Action.MOVE, 20, 40);
        long previous = t.last(Kind.SCROLL_MOVE).ns;
        t.events.clear();
        // Android can resample the last MOVE a millisecond past the physical UP.
        t.session.sample(new Sample(Action.UP, t.ns - 1_000_000, 7, 20, 35, -1, 0, 0, 8, 0, 0));
        t.last(Kind.SCROLL_END);
        for (Event e : t.events) {
            check(e.kind == Kind.SCROLL_MOVE || e.kind == Kind.SCROLL_END,
                    "Interrupted release: " + t.events);
            check(e.ns >= previous, "Time went backwards at release: " + t.events);
            previous = e.ns;
        }
    }

    private static Trace brake() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 100);
        t.one(Action.MOVE, 20, 60);
        t.session.sample(new Sample(Action.UP, t.next(), 7, 20, 40, -1, 0, 0, 8, 0, -2000));
        t.last(Kind.FLING_BEGIN);
        t.events.clear();
        t.one(Action.DOWN, 20, 40);
        t.expect(Kind.FLING_END);
        return t;
    }

    private static void pageDuringGesture() {
        Trace t = new Trace(0);
        t.one(Action.DOWN, 20, 100);
        check(!t.session.preparePage(t.next()), "Page stole a press");
        t.one(Action.MOVE, 20, 60);
        t.session.sample(new Sample(Action.UP, t.next(), 7, 20, 40, -1, 0, 0, 8, 0, -2000));
        t.last(Kind.FLING_BEGIN);
        t.events.clear();
        check(t.session.preparePage(t.next()) && !t.session.flinging(), "Page failed to brake");
        t.session.momentum(t.next(), 0, 10, false);
        t.expect(Kind.FLING_END);
    }

    private static void flingBrake() {
        Trace t = brake();
        t.one(Action.UP, 20, 40);
        t.expect(Kind.FLING_END);
        t.one(Action.DOWN, 20, 40);
        t.one(Action.UP, 20, 40);
        t.expect(Kind.FLING_END, Kind.DOWN, Kind.UP);
    }

    private static void dragAfterBrake() {
        Trace t = brake();
        t.one(Action.MOVE, 20, 15);
        t.one(Action.UP, 20, 15);
        check(t.events.size() >= 3 && t.events.get(1).kind == Kind.SCROLL_BEGIN,
                "Brake did not turn directly into scroll: " + t.events);
        t.last(Kind.SCROLL_END);
        for (int i = 2; i < t.events.size() - 1; i++) {
            check(t.events.get(i).kind == Kind.SCROLL_MOVE, "Unexpected brake event: " + t.events);
        }
    }

    public static void main(String[] args) {
        tapAndCancel();
        scroll(false, 0);
        scroll(true, 0);
        scroll(false, 1);
        reservedDrag(true);
        reservedDrag(false);
        reservedDragOnUp();
        staleRelease();
        twoFingerTap();
        pinch();
        cancelGestures();
        resampledMoveBeforeUp();
        pageDuringGesture();
        flingBrake();
        dragAfterBrake();
        System.out.println("TouchSessionTest passed");
    }
}
