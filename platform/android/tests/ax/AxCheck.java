package dev.nativebit.axcheck;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityEvent;
import java.util.concurrent.TimeoutException;
import java.util.function.Predicate;

import static android.view.accessibility.AccessibilityNodeInfo.*;

/** Observe the running sample through Android's service API, without hooks in the app. */
public final class AxCheck extends Instrumentation {
    private UiAutomation service;

    @Override public void onCreate(Bundle arguments) { start(); }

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

    private void check() {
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
        click(field, "request keyboard");
        await("counter unchanged", n -> n.equals(button) && "专注 1 次  ＋".equals(String.valueOf(n.getText())));
    }

    @Override public void onStart() {
        Bundle report = new Bundle();
        service = getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES);
        try {
            check();
            report.putString("result", "AX_SERVICE_OK");
            finish(Activity.RESULT_OK, report);
        } catch (AssertionError failure) {
            report.putString("failed", failure.getMessage());
            finish(Activity.RESULT_CANCELED, report);
        }
    }
}
