package dev.nativebit.android;

import java.util.Objects;
import java.util.List;
import java.util.function.Consumer;
import java.util.function.Function;

/** Single worker. A new epoch supersedes all outstanding edits, even in the same field. */
final class ImeState {
    record Model(int session, String text, int start, int end, int from, int to) {}
    record Caret(long generation, float x, float top, float bottom, boolean visible) {}
    record Change(Model after, int start, int end, boolean relative) {
        // Only a plain insertion at the live caret can follow a policy correction.
        Change rebase(Model expected, Model actual) {
            if (!relative || start != end || start != expected.start || end != expected.end
                    || expected.from >= 0 || actual.from >= 0 || actual.start != actual.end
                    || after.from >= 0 || after.start != after.end || after.start <= start
                    || after.start > after.text.length()) return null;
            String added = after.text.substring(start, after.start);
            int pos = actual.start;
            String text = actual.text.substring(0, pos) + added + actual.text.substring(pos);
            int cursor = pos + added.length();
            return new Change(new Model(actual.session, text, cursor, cursor, -1, -1), pos, pos, true);
        }
    }
    record Edit(long epoch, long seq, Model before, Model after, List<Change> changes) {
        Edit(long epoch, long seq, Model before, Model after) {
            this(epoch, seq, before, after, List.of(new Change(after, -1, -1, false)));
        }
    }
    record Update(long epoch, long seq, Model model, boolean show, Caret caret) {}

    private Model model, predicted;
    private Consumer<Update> client;
    private long epoch, seq;

    void attach(Consumer<Update> sink) {
        client = sink;
        reset(model, false, null);
    }

    private void send(boolean show, Caret caret) {
        if (client != null) client.accept(new Update(epoch, seq, model, show, caret));
    }

    private void reset(Model actual, boolean show, Caret caret) {
        epoch++;
        seq = 0;
        predicted = model = actual;
        send(show, caret);
    }

    void observe(Model actual, boolean show, Caret caret) {
        if (!Objects.equals(actual, model)) reset(actual, show, caret);
        else if (show || caret != null) send(show, caret);
    }

    void edit(Edit edit, Function<Model, Model> apply) {
        apply(edit, change -> apply.apply(change.after));
    }

    void apply(Edit edit, Function<Change, Model> apply) {
        if (edit.epoch != epoch) return; // Authoritative reset is already in flight.
        if (model == null || edit.seq != seq + 1 || edit.after == null
                || (!model.equals(edit.before) && !predicted.equals(edit.before))
                || model.session != edit.after.session || edit.changes.isEmpty()) {
            reset(model, false, null);
            return;
        }
        Model before = edit.before;
        for (Change step : edit.changes) {
            Change change = model.equals(before) ? step : step.rebase(before, model);
            if (change == null || step.after.session != model.session) {
                reset(model, false, null);
                return;
            }
            Model actual = apply.apply(change);
            if (actual == null || actual.session != model.session
                    || (!step.relative && !change.after.equals(actual))) {
                reset(actual, false, null);
                return;
            }
            model = actual;
            before = step.after;
        }
        seq++;
        predicted = before;
        send(false, null);
    }
}
