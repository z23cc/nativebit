package dev.nativebit.axcheck;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityWindowInfo;
import java.util.concurrent.TimeoutException;
import java.util.function.Predicate;

import static android.view.accessibility.AccessibilityNodeInfo.*;

/** Observe the running sample through Android's service API, without hooks in the app. */
public final class AxCheck extends Instrumentation {
    private UiAutomation service;

    private boolean floating;

    @Override public void onCreate(Bundle arguments) {
        floating = arguments != null && "floating".equals(arguments.getString("ime"));
        start();
    }

    private AccessibilityNodeInfo find(AccessibilityNodeInfo node, Predicate<AccessibilityNodeInfo> test) {
        if (node == null || !"dev.nativebit.lifecycle".contentEquals(node.getPackageName())) return null;
        if (node.isVisibleToUser() && test.test(node)) return node;
        for (int i = 0; i < node.getChildCount(); i++) {
            var match = find(node.getChild(i), test);
            if (match != null) return match;
        }
        return null;
    }

    private AccessibilityNodeInfo await(String stage, Predicate<AccessibilityNodeInfo> test) {
        long deadline = SystemClock.uptimeMillis() + 5000;
        do {
            var match = find(service.getRootInActiveWindow(), test);
            if (match != null) return match;
            SystemClock.sleep(50);
        } while (SystemClock.uptimeMillis() < deadline);
        throw new AssertionError(stage);
    }

    private static void require(boolean ok, String stage) {
        if (!ok) throw new AssertionError(stage);
    }

    private void click(AccessibilityNodeInfo node, String stage) {
        try {
            service.executeAndWaitForEvent(
                    () -> require(node.performAction(ACTION_CLICK), stage),
                    e -> e.getEventType() == AccessibilityEvent.TYPE_VIEW_CLICKED
                            && node.equals(e.getSource()), 5000);
        } catch (TimeoutException timeout) {
            throw new AssertionError(stage + " missing virtual click confirmation");
        }
    }

    private AccessibilityEvent act(AccessibilityNodeInfo node, AccessibilityAction action,
            Bundle args, int eventType, String stage) {
        require(node.getActionList().contains(action), stage + " unavailable");
        try {
            return service.executeAndWaitForEvent(
                    () -> require(node.performAction(action.getId(), args), stage),
                    e -> e.getEventType() == eventType && node.equals(e.getSource()), 5000);
        } catch (TimeoutException timeout) {
            throw new AssertionError(stage + " missing event");
        }
    }

    private boolean keyboardVisible() {
        if (floating) {
            // Some IMEs draw their floating controls in a popup outside TYPE_INPUT_METHOD.
            // Read only the two visibility flags. Never retain or log the IME dump.
            boolean shown = false, view = false;
            try (var input = new android.os.ParcelFileDescriptor.AutoCloseInputStream(
                        service.executeShellCommand("dumpsys input_method"));
                    var lines = new java.io.BufferedReader(new java.io.InputStreamReader(input))) {
                for (String line; (line = lines.readLine()) != null;) {
                    String flags = " " + line.trim() + " ";
                    if (flags.contains(" mInputShown=true ")) shown = true;
                    if (flags.contains(" mIsInputViewShown=true ")) view = true;
                }
            } catch (java.io.IOException failure) {
                throw new AssertionError("cannot read IME visibility");
            }
            return shown && view;
        }
        return service.getWindows().stream().anyMatch(
                w -> w.getType() == AccessibilityWindowInfo.TYPE_INPUT_METHOD);
    }

    private void settle(String stage) {
        try {
            service.waitForIdle(500, 5000);
        } catch (TimeoutException timeout) {
            throw new AssertionError(stage + " unstable accessibility tree");
        }
        require(keyboardVisible(), stage + " keyboard hidden");
    }

    private AccessibilityNodeInfo setText(AccessibilityNodeInfo field, String value) {
        Bundle args = new Bundle();
        args.putCharSequence(ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value);
        act(field, AccessibilityAction.ACTION_SET_TEXT, args,
                AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED, "set text");
        return await("text readback", n -> n.equals(field) && n.isFocused()
                && value.equals(String.valueOf(n.getText())));
    }

    private static AccessibilityAction direction(AccessibilityNodeInfo host, boolean down) {
        var action = down ? AccessibilityAction.ACTION_SCROLL_DOWN : AccessibilityAction.ACTION_SCROLL_UP;
        if (host.getActionList().contains(action)) return action;
        return down ? AccessibilityAction.ACTION_SCROLL_FORWARD : AccessibilityAction.ACTION_SCROLL_BACKWARD;
    }

    private void scroll(AccessibilityNodeInfo host, boolean down) {
        var event = act(host, direction(host, down), null, AccessibilityEvent.TYPE_VIEW_SCROLLED,
                down ? "scroll down" : "scroll up");
        require(down ? event.getScrollDeltaY() > 0 : event.getScrollDeltaY() < 0, "scroll delta");
        settle(down ? "scroll down" : "scroll up");
    }

    private void editAndScroll(AccessibilityNodeInfo field, android.graphics.Rect before) {
        long deadline = SystemClock.uptimeMillis() + 5000;
        while (!keyboardVisible() && SystemClock.uptimeMillis() < deadline) SystemClock.sleep(50);
        settle("editor click");
        var focused = await("focused note", n -> n.equals(field) && n.isFocused());
        if (floating) {
            android.graphics.Rect after = new android.graphics.Rect();
            focused.getBoundsInScreen(after);
            require(!before.isEmpty() && before.equals(after), "floating IME moved the field");
        }
        var editor = setText(focused, "今🙂天");
        Bundle selection = new Bundle();
        selection.putInt(ACTION_ARGUMENT_SELECTION_START_INT, 1);
        selection.putInt(ACTION_ARGUMENT_SELECTION_END_INT, 3);
        act(editor, AccessibilityAction.ACTION_SET_SELECTION, selection,
                AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED, "select emoji");
        editor = await("UTF-16 selection", n -> n.equals(field) && n.isFocused()
                && n.getTextSelectionStart() == 1 && n.getTextSelectionEnd() == 3);
        selection.putInt(ACTION_ARGUMENT_SELECTION_END_INT, 2);
        require(!editor.performAction(ACTION_SET_SELECTION, selection), "split surrogate accepted");

        setText(editor, "记".repeat(180));
        settle("long text");
        // Revealing the caret can already have scrolled the host to the bottom.
        var host = await("scroll host", AccessibilityNodeInfo::isScrollable);
        var ancestor = field.getParent();
        while (ancestor != null && !host.equals(ancestor)) ancestor = ancestor.getParent();
        require(ancestor != null, "scroll source outside note hierarchy");
        boolean down = host.getActionList().contains(direction(host, true));
        scroll(host, down);
        scroll(await("reverse scroll", n -> n.equals(host) && n.isScrollable()
                && n.getActionList().contains(direction(n, !down))), !down);
    }

    private void check() {
        var info = service.getServiceInfo();
        info.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;
        service.setServiceInfo(info);
        await("heading", n -> n.isHeading() && "今日清单".equals(String.valueOf(n.getText())));
        var button = await("counter", n -> n.isClickable() && "专注 0 次  ＋".equals(String.valueOf(n.getText())));
        require(button.performAction(ACTION_ACCESSIBILITY_FOCUS), "reader focus");
        await("separate reader focus", n -> n.equals(button) && n.isAccessibilityFocused() && !n.isFocused());
        click(button, "press");
        await("stable counter", n -> n.equals(button) && "专注 1 次  ＋".equals(String.valueOf(n.getText())));
        var field = await("editor", n -> n.isEditable() && "随手记".equals(String.valueOf(n.getHintText())));
        require(field.performAction(ACTION_ACCESSIBILITY_FOCUS), "reader on editor");
        await("read without editing", n -> n.equals(field) && n.isAccessibilityFocused() && !n.isFocused());
        require(field.performAction(ACTION_FOCUS), "editor focus");
        await("input focus", n -> n.equals(field) && n.isFocused());
        android.graphics.Rect before = new android.graphics.Rect();
        field.getBoundsInScreen(before);
        click(field, "request keyboard");
        await("counter unchanged", n -> n.equals(button) && "专注 1 次  ＋".equals(String.valueOf(n.getText())));
        editAndScroll(field, before);
    }

    @Override public void onStart() {
        Bundle report = new Bundle();
        service = getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES);
        try {
            check();
            report.putString("result", floating ? "AX_FLOATING_ACTIONS_OK" : "AX_SERVICE_OK");
            finish(Activity.RESULT_OK, report);
        } catch (AssertionError failure) {
            report.putString("failed", failure.getMessage());
            finish(Activity.RESULT_CANCELED, report);
        }
    }
}
