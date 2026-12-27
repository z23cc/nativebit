package dev.nativebit.android;

import java.util.Objects;
import java.util.function.Consumer;
import java.util.function.Function;

/** Single worker. A new epoch supersedes all outstanding edits, even in the same field. */
final class ImeState {
    record Model(int session, String text, int start, int end, int from, int to) {}
    record Caret(long generation, float x, float top, float bottom) {}
    record Edit(long epoch, long seq, Model before, Model after) {}
    record Update(long epoch, long seq, Model model, boolean show, Caret caret) {}

    private Model model;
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
        model = actual;
        send(show, caret);
    }

    void observe(Model actual, boolean show, Caret caret) {
        if (!Objects.equals(actual, model)) reset(actual, show, caret);
        else if (show || caret != null) send(show, caret);
    }

    void edit(Edit edit, Function<Model, Model> apply) {
        if (edit.epoch != epoch) return; // Authoritative reset is already in flight.
        if (model == null || edit.seq != seq + 1 || !model.equals(edit.before)
                || edit.after == null || model.session != edit.after.session) {
            reset(model, false, null);
            return;
        }
        Model actual = apply.apply(edit.after);
        if (!edit.after.equals(actual)) {
            reset(actual, false, null);
            return;
        }
        seq++;
        model = actual;
        send(false, null);
    }
}
