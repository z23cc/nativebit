package dev.nativebit.android;

import android.text.Editable;
import android.text.Selection;
import android.text.SpannableStringBuilder;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.TextAttribute;

/** Main-thread mirror. No IME query or edit waits for a render turn. */
final class ImeConnection extends BaseInputConnection {
    interface Listener {
        void publish(ImeState.Model next);
        void selection(int start, int end, int from, int to);
        void done();
        default void anchor() {}
    }

    private final Listener listener;
    private final Editable buffer;
    private ImeState.Model sent;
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

    private void flush() {
        if (closed || depth != 0) return;
        int a = Selection.getSelectionStart(buffer), b = Selection.getSelectionEnd(buffer);
        int from = getComposingSpanStart(buffer), to = getComposingSpanEnd(buffer);
        if (from >= to) from = to = -1;
        // Marking an existing word for reconversion must never turn it into
        // provisional content that the engine can discard on cancellation.
        var next = new ImeState.Model(sent.session(), buffer.toString(), Math.min(a,b),
                Math.max(a,b), localRegion ? -1 : from, localRegion ? -1 : to);
        if (!sent.equals(next)) {
            sent = next;
            listener.publish(next);
        }
        if (!closed) listener.selection(a, b, from, to);
    }

    void drain() {
        if (!closed && depth > 0) {
            depth = 0;
            flush();
        }
    }

    @Override public void closeConnection() {
        if (closed) return;
        closed = true;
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
        flush();
        return true;
    }

    @Override public boolean setComposingRegion(int start, int end) {
        if (closed) return false;
        localRegion = sent.from() < 0 || start != sent.from() || end != sent.to();
        return super.setComposingRegion(start, end);
    }

    @Override public boolean finishComposingText() {
        if (closed) return false;
        localRegion = false;
        return super.finishComposingText();
    }

    @Override public boolean commitText(CharSequence value, int cursor) {
        if (closed) return false;
        localRegion = false;
        return super.commitText(value, cursor);
    }

    @Override public boolean setComposingText(CharSequence value, int cursor) {
        if (closed) return false;
        localRegion = false;
        return super.setComposingText(value, cursor);
    }

    @Override public boolean replaceText(int start, int end, CharSequence value, int cursor, TextAttribute attr) {
        if (closed) return false;
        localRegion = false;
        return super.replaceText(start, end, value, cursor, attr);
    }

    @Override public boolean deleteSurroundingText(int left, int right) {
        if (closed || left < 0 || right < 0) return false;
        return super.deleteSurroundingText(Math.min(buffer.length(), left), Math.min(buffer.length(), right));
    }

    @Override public boolean deleteSurroundingTextInCodePoints(int left, int right) {
        return !closed && left >= 0 && right >= 0 && super.deleteSurroundingTextInCodePoints(left, right);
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
        if (!erase && !arrow) return commitText(new String(Character.toChars(ch)), 1);

        beginBatchEdit();
        try {
            finishComposingText();
            int a = Selection.getSelectionStart(buffer), b = Selection.getSelectionEnd(buffer);
            if (erase && a != b) return commitText("", 1);
            boolean left = code == KeyEvent.KEYCODE_DEL || code == KeyEvent.KEYCODE_DPAD_LEFT;
            int pos = left ? Math.min(a,b) : Math.max(a,b);
            if (a == b && (left ? pos > 0 : pos < buffer.length())) {
                android.icu.text.BreakIterator breaks = android.icu.text.BreakIterator.getCharacterInstance();
                breaks.setText(buffer.toString());
                pos = left ? breaks.preceding(pos) : breaks.following(pos);
            }
            if (erase) buffer.delete(Math.min(pos,b), Math.max(pos,b));
            else setSelection(pos, pos);
            return true;
        } finally {
            endBatchEdit();
        }
    }
}
