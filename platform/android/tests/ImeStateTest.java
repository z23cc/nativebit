package dev.nativebit.android;

import dev.nativebit.android.ImeState.Change;
import dev.nativebit.android.ImeState.Edit;
import dev.nativebit.android.ImeState.Model;
import dev.nativebit.android.ImeState.Update;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

public final class ImeStateTest {
    private static final Model INITIAL = new Model(7, "ab", 2, 2, -1, -1);
    private static final Model FIRST = new Model(7, "abc", 3, 3, -1, -1);
    private static final Model SECOND = new Model(7, "abcd", 4, 4, -1, -1);
    private static final Model OTHER = new Model(8, "ab", 2, 2, -1, -1);

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static final class Trace {
        final ImeState state = new ImeState();
        final ArrayDeque<Update> updates = new ArrayDeque<>();
        final long epoch;

        Trace() { this(INITIAL); }

        Trace(Model field) {
            state.observe(field, false, null);
            state.attach(updates::add);
            Update initial = take();
            check(initial.seq() == 0 && field.equals(initial.model()), "Initial binding");
            epoch = initial.epoch();
        }

        Update take() {
            check(updates.size() == 1, "Expected exactly one update");
            return updates.remove();
        }

        void resetTo(Model expected) {
            Update reset = take();
            check(reset.epoch() != epoch && reset.seq() == 0 && expected.equals(reset.model())
                    && !reset.show(), "Expected authoritative reset");
        }

        void acknowledge(Edit edit) {
            state.edit(edit, proposed -> {
                check(edit.after().equals(proposed), "Wrong edit applied");
                return proposed;
            });
            check(take().equals(new Update(edit.epoch(), edit.seq(), edit.after(), false, null)),
                    "Wrong acknowledgement");
        }

        void reject(Edit edit) {
            state.edit(edit, proposed -> {
                throw new AssertionError("Invalid edit reached the field");
            });
        }
    }

    private static void consecutiveEdits() {
        Trace t = new Trace();
        Edit first = new Edit(t.epoch, 1, INITIAL, FIRST);
        Edit second = new Edit(t.epoch, 2, FIRST, SECOND);
        t.acknowledge(first);
        t.state.observe(FIRST, true, null);
        check(t.take().equals(new Update(t.epoch, 1, FIRST, true, null)),
                "Same-field keyboard request lost or invalidated the next edit");
        t.acknowledge(second);
    }

    private static void externalSelection() {
        Trace t = new Trace();
        Edit first = new Edit(t.epoch, 1, INITIAL, FIRST);
        Edit second = new Edit(t.epoch, 2, FIRST, SECOND);
        Model selected = new Model(7, "ab", 0, 1, -1, -1);
        t.state.observe(selected, false, null);
        t.resetTo(selected);
        t.reject(first);
        t.reject(second);
        check(t.updates.isEmpty(), "Stale edits disturbed the new selection");
    }

    private static void filtered(Model actual) {
        Trace t = new Trace();
        ArrayDeque<Model> requests = new ArrayDeque<>();
        t.state.edit(new Edit(t.epoch, 1, INITIAL, FIRST), proposed -> {
            requests.add(proposed);
            return actual;
        });
        check(requests.size() == 1 && FIRST.equals(requests.remove()), "Wrong filter input");
        t.resetTo(actual);
        t.reject(new Edit(t.epoch, 2, FIRST, SECOND));
        check(t.updates.isEmpty(), "Filtered edit left its successor live");
    }

    private static void queuedAfterFilter(boolean externalSelection) {
        Model digits = new Model(7, "12", 2, 2, -1, -1);
        Model invalid = new Model(7, "12x", 3, 3, -1, -1);
        Model queued = new Model(7, "12x3", 4, 4, -1, -1);
        Trace t = new Trace(digits);
        Edit first = new Edit(t.epoch, 1, digits, invalid, List.of(new Change(invalid, 2, 2, true)));
        Edit second = new Edit(t.epoch, 2, invalid, queued, List.of(new Change(queued, 3, 3, true)));
        List<Change> requests = new ArrayList<>();
        t.state.apply(first, change -> {
            requests.add(change);
            return digits;
        });
        check(requests.equals(first.changes()), "Rejected character did not reach filter");
        check(digits.equals(t.take().model()), "Filter result was not published");
        if (externalSelection) {
            Model selected = new Model(7, "12", 1, 1, -1, -1);
            t.state.observe(selected, false, null);
            t.resetTo(selected);
            t.state.apply(second, change -> {
                throw new AssertionError("Queued insertion crossed an external selection");
            });
            check(t.updates.isEmpty(), "Stale insertion disturbed external selection");
            return;
        }
        requests.clear();
        t.state.apply(second, change -> {
            requests.add(change);
            return change.after();
        });
        Model accepted = new Model(7, "123", 3, 3, -1, -1);
        check(requests.equals(List.of(new Change(accepted, 2, 2, true))),
                "Queued digit was not inserted at the corrected caret");
        check(accepted.equals(t.take().model()), "Rebased insertion was not published");
    }

    private static void rebind() {
        Trace t = new Trace();
        t.acknowledge(new Edit(t.epoch, 1, INITIAL, FIRST));
        ArrayDeque<Update> rebound = new ArrayDeque<>();
        t.state.attach(rebound::add);
        check(rebound.size() == 1, "Missing rebound snapshot");
        Update snapshot = rebound.remove();
        check(snapshot.epoch() != t.epoch && snapshot.seq() == 0
                && FIRST.equals(snapshot.model()), "Rebind reused old epoch or lost field");
        t.reject(new Edit(t.epoch, 2, FIRST, SECOND));
        check(t.updates.isEmpty() && rebound.isEmpty(), "Old binding disturbed new client");
        t.state.edit(new Edit(snapshot.epoch(), 1, FIRST, SECOND), proposed -> proposed);
        check(t.updates.isEmpty() && rebound.size() == 1
                && rebound.remove().equals(new Update(snapshot.epoch(), 1, SECOND, false, null)),
                "Rebound client did not exclusively receive the new acknowledgement");
    }

    private static void invalidEdits() {
        Trace gap = new Trace();
        gap.reject(new Edit(gap.epoch, 2, INITIAL, FIRST));
        gap.resetTo(INITIAL);

        Trace session = new Trace();
        session.reject(new Edit(session.epoch, 1, INITIAL, OTHER));
        session.resetTo(INITIAL);

        Trace switched = new Trace();
        switched.state.observe(OTHER, false, null);
        switched.resetTo(OTHER);
        switched.reject(new Edit(switched.epoch, 1, INITIAL, FIRST));
        check(switched.updates.isEmpty(), "Old session disturbed current field");
    }

    public static void main(String[] args) {
        consecutiveEdits();
        externalSelection();
        filtered(INITIAL);
        filtered(new Model(7, "ABC", 3, 3, -1, -1));
        queuedAfterFilter(false);
        queuedAfterFilter(true);
        rebind();
        invalidEdits();
        System.out.println("ImeStateTest passed");
    }
}
