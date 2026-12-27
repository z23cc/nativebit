package dev.nativebit.android;

import android.text.Editable;
import android.text.Selection;
import android.text.SpannableStringBuilder;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.TextAttribute;
import java.util.ArrayList;
import java.util.List;
import java.util.function.BooleanSupplier;

/** Main-thread mirror. No IME query or edit waits for a render turn. */
final class ImeConnection extends BaseInputConnection {
    interface Listener {
        void batch(ImeState.Model next, List<ImeState.Change> changes);
        void selection(int start, int end, int from, int to);
        void done();
        default void anchor() {}
    }

    private final Listener listener;
    private final Editable buffer;
    private ImeState.Model sent;
    private final List<ImeState.Change> pending = new ArrayList<>();
    private boolean mutating;
    private int depth;
    private boolean localRegion, closed, monitor;

    ImeConnection(View view, ImeState.Model model, Listener listener) {
        super(view, true);
        this.listener = listener;
        sent = model;
        buffer = new SpannableStringBuilder(model.text());
        Selection.setSelection(buffer, model.start(), model.end());
        depth = 1;
        if (model.from() >= 0) super.setComposingRegion(model.from(), model.to());
        depth = 0;
    }

    @Override public Editable getEditable() { return closed ? null : buffer; }

    @Override public boolean beginBatchEdit() {
        if (closed) return false;
        depth++;
        return true;
    }

    @Override public boolean endBatchEdit() {
        if (closed || depth == 0) return false;
        if (--depth == 0) flush();
        return depth != 0;
    }

    private boolean mutate(int start, int end, boolean relative, BooleanSupplier action) {
        if (mutating) return action.getAsBoolean();
        mutating = true;
        try {
            return action.getAsBoolean();
        } finally {
            mutating = false;
            capture(start, end, relative);
        }
    }

    private boolean replace(boolean insertion, BooleanSupplier action) {
        int from = getComposingSpanStart(buffer), to = getComposingSpanEnd(buffer);
        if (from < 0 || from >= to) {
            from = sent.start();
            to = sent.end();
        } else insertion = false;
        localRegion = false;
        return mutate(from, to, insertion && from == to, action);
    }

    private void capture(int start, int end, boolean relative) {
        if (closed || mutating) return;
        int a = Selection.getSelectionStart(buffer), b = Selection.getSelectionEnd(buffer);
        int from = getComposingSpanStart(buffer), to = getComposingSpanEnd(buffer);
        if (from >= to) from = to = -1;
        // Marking an existing word for reconversion must never turn it into
        // provisional content that the engine can discard on cancellation.
        var next = new ImeState.Model(sent.session(), buffer.toString(), Math.min(a,b),
                Math.max(a,b), localRegion ? -1 : from, localRegion ? -1 : to);
        if (!sent.equals(next)) {
            // Repeated preedit updates in one batch replace the same run.
            if (from >= 0 && start == sent.from() && end == sent.to() && !pending.isEmpty()) {
                var last = pending.get(pending.size() - 1);
                if (last.start() >= 0 && last.after().from() >= 0) {
                    pending.remove(pending.size() - 1);
                    start = last.start();
                    end = last.end();
                }
            }
            sent = next;
            pending.add(new ImeState.Change(next, start, end, relative));
        }
        flush();
    }

    private void flush() {
        if (closed || depth != 0 || mutating || pending.isEmpty()) return;
        List<ImeState.Change> changes = List.copyOf(pending);
        pending.clear();
        listener.batch(sent, changes);
        if (!closed) listener.selection(Selection.getSelectionStart(buffer), Selection.getSelectionEnd(buffer),
                getComposingSpanStart(buffer), getComposingSpanEnd(buffer));
    }

    boolean reconcileSelection(ImeState.Model next) {
        if (closed || next == null || !pending.isEmpty() || next.session() != sent.session()
                || !next.text().equals(sent.text()) || next.from() != sent.from() || next.to() != sent.to())
            return false;
        sent = next;
        Selection.setSelection(buffer, next.start(), next.end());
        listener.selection(next.start(), next.end(), getComposingSpanStart(buffer), getComposingSpanEnd(buffer));
        return true;
    }

    void drain() {
        if (!closed && depth > 0) {
            depth = 0;
            flush();
        }
    }

    @Override public void closeConnection() {
        if (closed) return;
        drain();
        invalidate();
    }

    void invalidate() {
        if (closed) return;
        closed = true;
        pending.clear();
        depth = 0;
        super.closeConnection();
    }

    boolean open() { return !closed; }
    boolean monitoring() { return monitor && !closed; }

    @Override public boolean requestCursorUpdates(int mode) {
        if (closed || (mode & ~(CURSOR_UPDATE_IMMEDIATE | CURSOR_UPDATE_MONITOR)) != 0) return false;
        monitor = (mode & CURSOR_UPDATE_MONITOR) != 0;
        if ((mode & CURSOR_UPDATE_IMMEDIATE) != 0) listener.anchor();
        return true;
    }

    @Override public boolean setSelection(int start, int end) {
        if (closed || start < 0 || end < 0 || start > buffer.length() || end > buffer.length()) return false;
        Selection.setSelection(buffer, start, end);
        capture(-1, -1, false);
        return true;
    }

    @Override public boolean setComposingRegion(int start, int end) {
        if (closed) return false;
        localRegion = sent.from() < 0 || start != sent.from() || end != sent.to();
        return mutate(-1, -1, false, () -> super.setComposingRegion(start, end));
    }

    @Override public boolean finishComposingText() {
        if (closed) return false;
        localRegion = false;
        return mutate(-1, -1, false, super::finishComposingText);
    }

    @Override public boolean commitText(CharSequence value, int cursor) {
        if (closed) return false;
        return replace(cursor == 1 && value.length() > 0, () -> super.commitText(value, cursor));
    }

    @Override public boolean setComposingText(CharSequence value, int cursor) {
        if (closed) return false;
        return replace(false, () -> super.setComposingText(value, cursor));
    }

    @Override public boolean replaceText(int start, int end, CharSequence value, int cursor, TextAttribute attr) {
        if (closed) return false;
        localRegion = false;
        return mutate(Math.min(start, end), Math.max(start, end), false,
                () -> super.replaceText(start, end, value, cursor, attr));
    }

    @Override public boolean deleteSurroundingText(int left, int right) {
        if (closed || left < 0 || right < 0) return false;
        return mutate(-1, -1, false, () -> super.deleteSurroundingText(
                Math.min(buffer.length(), left), Math.min(buffer.length(), right)));
    }

    @Override public boolean deleteSurroundingTextInCodePoints(int left, int right) {
        return !closed && left >= 0 && right >= 0 &&
                mutate(-1, -1, false, () -> super.deleteSurroundingTextInCodePoints(left, right));
    }

    @Override public boolean performEditorAction(int action) {
        if (closed || (action != EditorInfo.IME_ACTION_DONE && action != EditorInfo.IME_ACTION_UNSPECIFIED))
            return false;
        finishComposingText();
        drain();
        listener.done();
        return true;
    }

    @Override public boolean sendKeyEvent(KeyEvent key) {
        if (closed) return false;
        int code = key.getKeyCode(), ch = key.getUnicodeChar();
        boolean erase = code == KeyEvent.KEYCODE_DEL || code == KeyEvent.KEYCODE_FORWARD_DEL;
        boolean enter = code == KeyEvent.KEYCODE_ENTER || code == KeyEvent.KEYCODE_NUMPAD_ENTER;
        boolean arrow = code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT;
        if (!erase && !enter && !arrow && (!Character.isValidCodePoint(ch) || Character.isISOControl(ch)))
            return false;
        if (key.getAction() != KeyEvent.ACTION_DOWN) return true;
        if (enter) return performEditorAction(EditorInfo.IME_ACTION_DONE);

        beginBatchEdit();
        try {
            finishComposingText();
            if (!erase && !arrow) return commitText(new String(Character.toChars(ch)), 1);
            int a = Selection.getSelectionStart(buffer), b = Selection.getSelectionEnd(buffer);
            if (erase && a != b) return commitText("", 1);
            boolean left = code == KeyEvent.KEYCODE_DEL || code == KeyEvent.KEYCODE_DPAD_LEFT;
            int pos = left ? Math.min(a,b) : Math.max(a,b);
            if (a == b && (left ? pos > 0 : pos < buffer.length())) {
                android.icu.text.BreakIterator breaks = android.icu.text.BreakIterator.getCharacterInstance();
                breaks.setText(buffer.toString());
                pos = left ? breaks.preceding(pos) : breaks.following(pos);
            }
            if (erase) {
                buffer.delete(Math.min(pos,b), Math.max(pos,b));
                capture(Math.min(pos,b), Math.max(pos,b), false);
            }
            else setSelection(pos, pos);
            return true;
        } finally {
            endBatchEdit();
        }
    }
}
