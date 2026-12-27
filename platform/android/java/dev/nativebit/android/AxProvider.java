package dev.nativebit.android;

import android.graphics.Rect;
import android.os.Bundle;
import android.view.MotionEvent;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityManager;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import static android.view.accessibility.AccessibilityEvent.*;
import static android.view.accessibility.AccessibilityNodeInfo.*;

/** UI-thread projection of the current NBAX tree. Virtual IDs never alias retired nodes. */
final class AxProvider extends AccessibilityNodeProvider implements WindowHost.AxClient,
        AccessibilityManager.AccessibilityStateChangeListener {
    private static final int NONE = 0;
    private static final int GROUP = 1, BUTTON = 2, FIELD = 3, STATIC = 5, HEADING = 34;
    private static final int ENABLED = 1, PRESS = 4, SETTABLE = 8, INVALID = 2048, SECURE = 0x40000;

    private record Item(int id, int parent, AxSnapshot.Node node, Rect bounds,
                        List<Integer> children) {
        boolean has(int flags) { return (node.flags() & flags) == flags; }
        boolean field() { return node.role() == FIELD && has(ENABLED | SETTABLE); }
        boolean button() { return node.role() == BUTTON && has(ENABLED | PRESS); }
        boolean readable() { return node.role() != GROUP || !node.label().isEmpty(); }
        String widget() {
            return switch (node.role()) {
                case BUTTON -> "android.widget.Button";
                case FIELD -> "android.widget.EditText";
                case STATIC, HEADING -> "android.widget.TextView";
                default -> "android.view.ViewGroup";
            };
        }
    }

    private final EditorView view;
    private final WindowHost host;
    private final long binding;
    private final AccessibilityManager manager;
    private boolean attached, enabled;
    private int nextId = 1, revision, focused, hovered, input;
    private Map<Integer, Item> items = Map.of();
    private List<Integer> roots = List.of();
    private AxSnapshot snapshot;
    private WindowHost.Geometry geometry;

    AxProvider(EditorView view, WindowHost host, long binding) {
        this.view = view;
        this.host = host;
        this.binding = binding;
        manager = view.getContext().getSystemService(AccessibilityManager.class);
    }

    void attach() {
        attached = true;
        manager.addAccessibilityStateChangeListener(this);
        onAccessibilityStateChanged(manager.isEnabled());
    }

    void detach() {
        attached = false;
        manager.removeAccessibilityStateChangeListener(this);
        onAccessibilityStateChanged(false);
    }

    @Override public void onAccessibilityStateChanged(boolean active) {
        active &= attached;
        if (enabled == active) return;
        enabled = active;
        host.accessibility(binding, active ? this : null);
        if (!active) clear();
    }

    @Override public void clear() {
        setHover(NONE);
        setFocus(NONE);
        boolean changed = !items.isEmpty();
        items = Map.of();
        roots = List.of();
        snapshot = null;
        geometry = null;
        revision = input = NONE;
        if (changed) contentChanged();
    }

    private static Rect bounds(AxSnapshot.Node node, WindowHost.Geometry g) {
        // NBAX coordinates already include the safe-area origin in logical units.
        float d = g.density();
        Rect rect = new Rect((int) Math.floor(node.x() * d), (int) Math.floor(node.y() * d),
                (int) Math.ceil((node.x() + node.width()) * d),
                (int) Math.ceil((node.y() + node.height()) * d));
        if (node.width() == 0 || node.height() == 0 || !rect.intersect(g.left(), g.top(),
                g.width() - g.right(), g.height() - Math.max(g.bottom(), g.imeBottom())))
            rect.setEmpty();
        return rect;
    }

    @Override public void update(AxSnapshot tree, WindowHost.Geometry g) {
        if (!enabled) return;
        revision = tree.rev();
        if (snapshot != null && g.equals(geometry) && snapshot.nodes().equals(tree.nodes())) return;
        Map<Long, Integer> previous = new HashMap<>();
        for (Item item : items.values()) previous.put(item.node().id(), item.id());
        Map<Integer, Item> current = new LinkedHashMap<>();
        List<Integer> top = new ArrayList<>();
        int[] ids = new int[tree.nodes().size()];
        for (int i = 0; i < ids.length; i++) {
            AxSnapshot.Node node = tree.nodes().get(i);
            int parent = node.parent() < 0 ? HOST_VIEW_ID : ids[node.parent()];
            Item ancestor = current.get(parent);
            if (node.role() == STATIC && ancestor != null
                    && ancestor.node().label().equals(node.label()) && !node.label().isEmpty()) {
                ids[i] = parent;
                continue;
            }
            Integer old = previous.get(node.id());
            int id = ids[i] = old == null ? nextId++ : old;
            current.put(id, new Item(id, parent, node, bounds(node, g), new ArrayList<>()));
            (ancestor == null ? top : ancestor.children()).add(id);
        }
        if (!current.containsKey(focused)) setFocus(NONE);
        if (!current.containsKey(hovered) || current.get(hovered).bounds().isEmpty()) setHover(NONE);
        int oldInput = input;
        input = tree.focus() < 0 ? NONE : ids[tree.focus()];
        snapshot = tree;
        geometry = g;
        items = current;
        roots = top;
        contentChanged();
        if (input != oldInput) send(input, TYPE_VIEW_FOCUSED);
    }

    private void contentChanged() {
        if (!enabled || view.getParent() == null) return;
        AccessibilityEvent event = new AccessibilityEvent(TYPE_WINDOW_CONTENT_CHANGED);
        event.setContentChangeTypes(CONTENT_CHANGE_TYPE_SUBTREE);
        event.setSource(view);
        event.setPackageName(view.getContext().getPackageName());
        event.setClassName(view.getAccessibilityClassName());
        view.getParent().requestSendAccessibilityEvent(view, event);
    }

    private void send(int id, int type) {
        Item item = items.get(id);
        if (!enabled || item == null || view.getParent() == null) return;
        AccessibilityEvent event = new AccessibilityEvent(type);
        event.setSource(view, id);
        event.setPackageName(view.getContext().getPackageName());
        event.setClassName(item.widget());
        event.setEnabled(item.has(ENABLED));
        event.setPassword(item.has(SECURE));
        event.setAccessibilityDataSensitive(item.has(SECURE));
        view.getParent().requestSendAccessibilityEvent(view, event);
    }

    @Override public void clicked(long packedId) {
        for (Item item : items.values()) {
            if (item.node().id() == packedId) {
                send(item.id(), TYPE_VIEW_CLICKED);
                return;
            }
        }
    }

    private void setFocus(int id) {
        if (focused == id) return;
        int old = focused;
        focused = id;
        send(old, TYPE_VIEW_ACCESSIBILITY_FOCUS_CLEARED);
        send(id, TYPE_VIEW_ACCESSIBILITY_FOCUSED);
        view.invalidate();
    }

    private void setHover(int id) {
        if (hovered == id) return;
        int old = hovered;
        hovered = id;
        send(id, TYPE_VIEW_HOVER_ENTER);
        send(old, TYPE_VIEW_HOVER_EXIT);
    }

    boolean hover(MotionEvent event) {
        if (!enabled || !manager.isTouchExplorationEnabled()) return false;
        int hit = NONE;
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE -> {
                int x = (int) Math.floor(event.getX()), y = (int) Math.floor(event.getY());
                for (Item item : items.values())
                    if (item.readable() && item.bounds().contains(x, y)) hit = item.id();
            }
            case MotionEvent.ACTION_HOVER_EXIT -> { }
            default -> { return false; }
        }
        boolean handled = hovered != NONE || hit != NONE;
        setHover(hit);
        return handled;
    }

    @Override public AccessibilityNodeInfo createAccessibilityNodeInfo(int id) {
        if (id == HOST_VIEW_ID) {
            AccessibilityNodeInfo info = new AccessibilityNodeInfo(view);
            view.onInitializeAccessibilityNodeInfo(info);
            for (int root : roots) info.addChild(view, root);
            return info;
        }
        Item item = items.get(id);
        if (item == null) return null;
        AxSnapshot.Node node = item.node();
        AccessibilityNodeInfo info = new AccessibilityNodeInfo(view, id);
        info.setPackageName(view.getContext().getPackageName());
        info.setClassName(item.widget());
        info.setParent(view, item.parent());
        for (int child : item.children()) info.addChild(view, child);
        int[] location = new int[2];
        view.getLocationOnScreen(location);
        Rect screen = new Rect(item.bounds());
        screen.offset(location[0], location[1]);
        info.setBoundsInScreen(screen);
        boolean visible = !screen.isEmpty() && view.isShown();
        info.setVisibleToUser(visible);
        info.setEnabled(item.has(ENABLED));
        info.setScreenReaderFocusable(item.readable());
        info.setHeading(node.role() == HEADING);
        info.setFocusable(item.field() || item.button() || id == input);
        info.setFocused(id == input);
        info.setAccessibilityFocused(id == focused);
        if (id == focused) info.addAction(AccessibilityAction.ACTION_CLEAR_ACCESSIBILITY_FOCUS);
        else if (visible && item.readable()) info.addAction(AccessibilityAction.ACTION_ACCESSIBILITY_FOCUS);
        if (node.role() == FIELD) {
            info.setEditable(item.has(SETTABLE));
            info.setContentInvalid(item.has(INVALID));
            info.setHintText(node.label());
            info.setShowingHintText(!item.has(SECURE) && node.value().isEmpty());
            info.setPassword(item.has(SECURE));
            info.setAccessibilityDataSensitive(item.has(SECURE));
            if (!item.has(SECURE)) {
                info.setText(node.value());
                info.setTextSelection(node.start(), node.start() + node.length());
            }
            if (visible && item.field() && id != input) info.addAction(AccessibilityAction.ACTION_FOCUS);
        } else if (!node.label().isEmpty()) {
            info.setText(node.label());
        }
        if (visible && (item.button() || item.field())) {
            info.setClickable(true);
            info.addAction(AccessibilityAction.ACTION_CLICK);
        }
        return info;
    }

    @Override public AccessibilityNodeInfo findFocus(int kind) {
        return switch (kind) {
            case FOCUS_ACCESSIBILITY -> createAccessibilityNodeInfo(focused);
            case FOCUS_INPUT -> createAccessibilityNodeInfo(input);
            default -> null;
        };
    }

    @Override public boolean performAction(int id, int action, Bundle args) {
        if (id == HOST_VIEW_ID) return view.performAccessibilityAction(action, args);
        Item item = items.get(id);
        if (item == null) return false;
        if (action == ACTION_CLEAR_ACCESSIBILITY_FOCUS && id == focused) {
            setFocus(NONE);
            return true;
        }
        if (item.bounds().isEmpty() || !view.isShown()) return false;
        if (action == ACTION_ACCESSIBILITY_FOCUS && id != focused && item.readable()) {
            setFocus(id);
            return true;
        }
        int kind = switch (action) {
            case ACTION_CLICK -> item.button() ? 1 : item.field() ? 3 : 0;
            case ACTION_FOCUS -> item.field() && id != input ? 2 : 0;
            default -> 0;
        };
        if (kind == 0) return false;
        return host.axAction(binding, revision, item.node().id(), kind);
    }
}
