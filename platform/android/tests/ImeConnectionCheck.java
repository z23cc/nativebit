package dev.nativebit.android;

import android.text.TextUtils;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.InputConnection;

/** Debug APK checks run on the UI thread with a disposable view. */
public final class ImeConnectionCheck {
    private ImeConnectionCheck() {}

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static ImeState.Model model(String text, int caret, int from, int to) {
        return new ImeState.Model(7, text, caret, caret, from, to);
    }

    private static final class Probe implements ImeConnection.Listener {
        private int publications;
        private int selections;
        private ImeState.Model latest;
        private int start = -1;
        private int end = -1;

        private java.util.List<ImeState.Change> edits;

        @Override public void batch(ImeState.Model next, java.util.List<ImeState.Change> changes) {
            edits = changes;
            publications++;
            latest = next;
        }

        @Override public void selection(int start, int end, int from, int to) {
            selections++;
            this.start = start;
            this.end = end;
        }

        @Override public void done() {
            throw new AssertionError("Unexpected editor action");
        }

        void expect(int count, ImeState.Model expected, String step) {
            check(publications == count, step + " publication count");
            check(expected.equals(latest), step + " published model");
        }
    }

    private static void composition(View view) {
        Probe probe = new Probe();
        InputConnection input = new ImeConnection(view, model("AB", 1, -1, -1), probe);
        check(input.beginBatchEdit(), "Begin outer batch");
        check(input.setComposingText("zhong", 1), "Start composition");
        check(input.beginBatchEdit(), "Begin inner batch");
        check(input.setComposingText("中文", 1), "Update composition");
        input.endBatchEdit();
        check(probe.publications == 0, "Published before outer batch ended");
        check(input.setSelection(2, 2), "Move caret inside composition");
        input.endBatchEdit();
        probe.expect(1, model("A中文B", 2, 1, 3), "Nested batch");
        check(input.finishComposingText(), "Finish composition");
        probe.expect(2, model("A中文B", 2, -1, -1), "Finish at middle caret");
        input.closeConnection();
    }

    private static void deleteAroundComposition(View view, boolean codePoints) {
        Probe probe = new Probe();
        InputConnection input = new ImeConnection(view, model("A😀中文😀B", 4, 3, 5), probe);
        // Both deletions should remove exactly the two emoji outside the marked range.
        String step = codePoints ? "Code point deletion" : "UTF-16 deletion";
        check(codePoints ? input.deleteSurroundingTextInCodePoints(1, 1)
                : input.deleteSurroundingText(2, 2), step);
        probe.expect(1, model("A中文B", 2, 1, 3), step);
        check(input.commitText("中", 1), "Commit candidate");
        probe.expect(2, model("A中B", 2, -1, -1), "Replace marked range");
        input.closeConnection();
    }

    private static void reconversion(View view) {
        Probe probe = new Probe();
        InputConnection input = new ImeConnection(view, model("A中文B", 4, -1, -1), probe);
        check(input.setComposingRegion(1, 3), "Mark existing range");
        check(probe.publications == 0, "Published local composing region");
        check(input.commitText("汉字", 1), "Commit reconversion");
        probe.expect(1, model("A汉字B", 3, -1, -1), "Reconversion");
        input.closeConnection();
    }

    private static void spaceAfterRegion(View view) {
        Probe probe = new Probe();
        InputConnection input = new ImeConnection(view, model("hello", 5, -1, -1), probe);
        int before = probe.selections;
        check(input.setComposingRegion(0, 5), "Mark existing word");
        check(probe.selections == before, "Marking a region notified selection");
        check(probe.publications == 0, "Marking a region published text");
        check(input.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_SPACE)),
                "Hardware space");
        input.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_SPACE));
        probe.expect(1, model("hello ", 6, -1, -1), "Append space after marked word");
        input.closeConnection();
    }

    private static void closeOpenBatch(View view) {
        Probe probe = new Probe();
        InputConnection input = new ImeConnection(view, model("", 0, -1, -1), probe);
        check(input.beginBatchEdit(), "Begin batch before close");
        check(input.commitText("X", 1), "Commit inside open batch");
        check(probe.publications == 0, "Published before close");
        input.closeConnection();
        probe.expect(1, model("X", 1, -1, -1), "Flush batch on close");
        input.closeConnection();
        check(probe.publications == 1, "Repeated close republished batch");
    }

    private static void selectionAndClose(View view) {
        Probe probe = new Probe();
        InputConnection input = new ImeConnection(view, model("A😀B", 4, -1, -1), probe);
        check(input.setSelection(1, 3), "Select emoji");
        check(probe.start == 1 && probe.end == 3, "Selection callback");
        check(TextUtils.equals("😀", input.getSelectedText(0)), "Selected range");
        int before = probe.publications;
        check(input.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DEL)), "DEL");
        input.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DEL));
        probe.expect(before + 1, model("AB", 1, -1, -1), "Delete selection");
        input.closeConnection();
        check(!input.commitText("X", 1), "Stale commit accepted");
        check(!input.setComposingText("X", 1), "Stale composition accepted");
        check(!input.deleteSurroundingText(1, 0), "Stale deletion accepted");
        probe.expect(before + 1, model("AB", 1, -1, -1), "Closed connection");
    }

    private static void ranges(View view) {
        for (boolean full : new boolean[] {true, false}) {
            Probe capture = new Probe();
            String base = full ? "1234" : "12";
            ImeConnection marked = new ImeConnection(view, model(base, base.length(), -1, -1), capture);
            check(marked.setComposingText(full ? "5" : "q", 1), "Separate composition");
            int end = full ? 0 : 1;
            check(marked.replaceText(0, end, full ? "9" : "x", 1, null), "Replace outside mark");
            capture.expect(2, model(full ? "912345" : "x2q", 1, -1, -1), "Replace outside mark");
            check(capture.edits.size() == 1 && capture.edits.get(0).start() == 0
                    && capture.edits.get(0).end() == end, "Lost separate range");
            marked.closeConnection();
        }
        Probe probe = new Probe();
        ImeConnection input = new ImeConnection(view, model("12", 2, -1, -1), probe);
        check(input.replaceText(0, 2, "1x", 1, null), "Explicit replacement");
        probe.expect(1, model("1x", 2, -1, -1), "Keep common prefix in replacement");
        check(probe.edits.size() == 1 && probe.edits.get(0).start() == 0
                && probe.edits.get(0).end() == 2, "Lost replacement bounds");
        check(input.setComposingText("helo", 1), "Create composing word");
        check(input.reconcileSelection(model("1xhelo", 4, 2, 6)), "Move inside composition");
        check(probe.publications == 2 && probe.start == 4 && probe.end == 4, "Selection echoed");
        check(input.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_L)), "Insert in word");
        probe.expect(3, model("1xhello", 5, -1, -1), "Keep composing word");
        input.closeConnection();
    }

    public static String run(View view) {
        ranges(view);
        composition(view);
        deleteAroundComposition(view, false);
        deleteAroundComposition(view, true);
        reconversion(view);
        spaceAfterRegion(view);
        closeOpenBatch(view);
        selectionAndClose(view);
        return "ImeConnection OK";
    }

    /** Send a deterministic batch through the attached editor, including the real worker. */
    public static void replay(View view) {
        ImeConnection input = ((EditorView) view).current();
        check(input.beginBatchEdit(), "Live batch");
        check(input.setComposingText("zh", 1), "Live preedit");
        check(input.setComposingText("zhong", 1), "Live update");
        input.endBatchEdit();
        check(input.commitText("中😀", 1), "Live commit");
        check(input.deleteSurroundingTextInCodePoints(1, 0), "Live delete");
        check(input.setComposingText("文", 1), "Live mark");
        check(input.finishComposingText(), "Live finish");
        check(TextUtils.equals("中文", input.getTextBeforeCursor(2, 0)), "Live result");
        android.util.Log.i("NativeBitUi", "IME replay sent");
    }
}
