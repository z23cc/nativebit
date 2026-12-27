package dev.nativebit.android;

import android.content.Context;
import android.graphics.Matrix;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.SurfaceView;
import android.view.accessibility.AccessibilityNodeProvider;
import android.view.inputmethod.CursorAnchorInfo;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;

final class EditorView extends SurfaceView implements WindowHost.Editor, ImeConnection.Listener {
    private final AxProvider provider;
    private final WindowHost host;
    private final long binding;
    private final InputMethodManager imm;
    private long epoch, sent, confirmed;
    private ImeState.Model model;
    private ImeState.Caret caret;
    private ImeConnection connection;
    private boolean anchorRequested;

    EditorView(Context context, WindowHost host, long binding) {
        super(context);
        this.host = host;
        this.binding = binding;
        imm = context.getSystemService(InputMethodManager.class);
        provider = new AxProvider(this, host, binding);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setFocusableInTouchMode(true);
        host.editor(binding, this);
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        provider.attach();
    }

    @Override protected void onDetachedFromWindow() {
        provider.detach();
        super.onDetachedFromWindow();
    }

    @Override public AccessibilityNodeProvider getAccessibilityNodeProvider() {
        return provider;
    }

    @Override public boolean dispatchHoverEvent(MotionEvent event) {
        return provider.hover(event) || super.dispatchHoverEvent(event);
    }

    private void close(boolean drain) {
        ImeConnection old = connection;
        connection = null;
        if (old != null) {
            if (drain) old.closeConnection();
            else old.invalidate();
        }
        anchorRequested = false;
    }

    @Override public void beforeTouch() {
        if (connection != null) connection.drain();
    }

    @Override public void disconnect() {
        close(true);
        model = null;
        caret = null;
    }

    @Override public void update(ImeState.Update update) {
        if (update.epoch() < epoch) return;
        boolean reset = epoch != update.epoch();
        if (reset) {
            epoch = update.epoch();
            confirmed = sent = update.seq();
        } else {
            confirmed = Math.max(confirmed, update.seq());
        }
        if (reset || (confirmed == sent && !java.util.Objects.equals(model, update.model()))) {
            boolean restart = model != null || update.model() != null;
            model = update.model();
            caret = null;
            if (restart && (connection == null || !connection.reconcileSelection(model))) {
                close(false);
                if (model == null) done();
                imm.restartInput(this);
            }
        }
        if (model == null) return;
        if (update.show() && hasWindowFocus()) {
            requestFocus();
            imm.showSoftInput(this, 0);
        }
        if (confirmed == sent && update.caret() != null) {
            caret = update.caret();
            if (connection != null && (anchorRequested || connection.monitoring()))
                postOnAnimation(this::anchor);
        }
    }

    @Override public boolean onCheckIsTextEditor() { return model != null; }

    ImeConnection current() {
        if (model == null) throw new IllegalStateException("No editor");
        if (connection == null || !connection.open()) connection = new ImeConnection(this, model, this);
        return connection;
    }

    @Override public InputConnection onCreateInputConnection(EditorInfo info) {
        close(true);
        if (model == null) return null;
        info.inputType = InputType.TYPE_CLASS_TEXT;
        info.imeOptions = EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_FULLSCREEN
                | EditorInfo.IME_FLAG_NO_EXTRACT_UI;
        info.initialSelStart = model.start();
        info.initialSelEnd = model.end();
        info.setInitialSurroundingText(model.text());
        return current();
    }

    @Override public void batch(ImeState.Model next, java.util.List<ImeState.Change> changes) {
        if (model == null) return;
        if (sent - confirmed >= 128) {
            // Reconcile at the FIFO barrier instead of growing an unbounded queue.
            host.edit(binding, new ImeState.Edit(epoch, ++sent, model, null));
            close(false);
            model = null;
            return;
        }
        host.edit(binding, new ImeState.Edit(epoch, ++sent, model, next, changes));
        model = next;
        caret = null;
    }

    @Override public void selection(int start, int end, int from, int to) {
        imm.updateSelection(this, start, end, from, to);
    }

    @Override public void done() {
        getWindowInsetsController().hide(android.view.WindowInsets.Type.ime());
    }

    @Override public void anchor() {
        anchorRequested = true;
        if (model == null || caret == null || !host.currentCaret(binding, caret.generation())) return;
        int[] location = new int[2];
        getLocationOnScreen(location);
        Matrix matrix = new Matrix();
        matrix.setTranslate(location[0], location[1]);
        var builder = new CursorAnchorInfo.Builder().setMatrix(matrix)
                .setSelectionRange(model.start(), model.end())
                .setInsertionMarkerLocation(caret.x(), caret.top(), Float.NaN, caret.bottom(),
                        caret.visible() ? CursorAnchorInfo.FLAG_HAS_VISIBLE_REGION
                                : CursorAnchorInfo.FLAG_HAS_INVISIBLE_REGION);
        if (model.from() >= 0)
            builder.setComposingText(model.from(), model.text().substring(model.from(), model.to()));
        imm.updateCursorAnchorInfo(this, builder.build());
        anchorRequested = false;
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        if (model != null && current().sendKeyEvent(event)) return true;
        return super.dispatchKeyEvent(event);
    }
}
