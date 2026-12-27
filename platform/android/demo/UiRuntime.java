package dev.nativebit.android;

import android.content.Context;
import android.util.Log;
import android.widget.OverScroller;
import android.view.KeyEvent;
import dev.nativebit.android.WindowHost.Result;
import dev.nativebit.android.WindowHost.Status;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/** The sample owns its worker state across Activity replacements. */
public final class UiRuntime implements WindowHost.AxRuntime {
    private Consumer<AxSnapshot> receiver;

    public void accessibility(Consumer<AxSnapshot> receiver) {
        this.receiver = receiver;
        event(receiver == null ? 11 : 10);
        Log.i(TAG, "ax active=" + (receiver != null));
    }

    private boolean publishAx(byte[] bytes, int revision, float y, float limit) {
        if (receiver == null) return false;
        AxSnapshot snapshot = AxSnapshot.decode(bytes, revision, y, limit);
        receiver.accept(snapshot);
        Log.i(TAG, "ax revision=" + revision + " nodes=" + snapshot.nodes().size());
        return true;
    }

    private native int action(AndroidText text, int id, int epoch, int revision, long packedId,
                              int kind, String value, int start, int end);

    public boolean axAction(int revision, long packedId, WindowHost.AxCommand command) {
        if (command.scroll() && !gestures.preparePage(System.nanoTime())) return false;
        int result = action(text, id, text.epoch(), revision, packedId, command.kind(),
                command.text() == null ? "" : command.text(), command.start(), command.end());
        if (result == 0) observe();
        else Log.w(TAG, "AX action refused");
        return result == 0;
    }

    private final ImeState ime = new ImeState();
    private ImeState.Model editor;
    private ImeState.Caret caret;
    private boolean show;
    private long frameGeneration;

    public ImeState ime() { return ime; }

    private native int applyEdit(AndroidText text, int id, int epoch, int session, String value,
                                 int start, int end, int from, int to, int replaceStart, int replaceEnd);

    private void model(int session, String value, int start, int end, int from, int to,
                       int keyboard, float x, float y, float height) {
        editor = session == 0 ? null : new ImeState.Model(session, value, start, end, from, to);
        show = (keyboard & 1) != 0;
        caret = height <= 0 ? null : new ImeState.Caret(frameGeneration,
                x * density, y * density, (y + height) * density, (keyboard & 2) != 0);
        if (show) Log.i(TAG, "editor session=" + session);
    }

    private void observe() {
        ime.observe(editor, show, caret);
        show = false;
        caret = null;
    }

    public void edit(ImeState.Edit edit) {
        ime.apply(edit, change -> {
            var next = change.after();
            int result = applyEdit(text, id, text.epoch(), next.session(), next.text(),
                    next.start(), next.end(), next.from(), next.to(), change.start(), change.end());
            if (result != 0 && result != 1) throw new IllegalStateException("IME bridge failure");
            Log.i(TAG, "edit session=" + next.session() + " seq=" + edit.seq()
                    + " exact=" + next.equals(editor) + " marked=" + (next.from() >= 0));
            return editor;
        });
    }
    private static final AtomicInteger IDS = new AtomicInteger();
    private static final String TAG = "NativeBitUi";
    private static final int CREATE = 0, VIEW = 6, STEP = 7, CLOSE = 8, SCROLL = 9;
    private final int id = IDS.incrementAndGet();
    private final ConcurrentLinkedQueue<Integer> commands = new ConcurrentLinkedQueue<>();
    private int command;
    private float pendingPixels;
    private float density;
    private volatile float pagePixels;
    private volatile long interval = 16_666_667;
    private volatile float fontScale = 1;
    private AndroidText text;
    private boolean created;
    private WindowHost.Submit submit;
    private Status actual;
    private final TouchSession gestures = new TouchSession(this::send);
    private final OverScroller scroller;
    private int lastX, lastY;

    public UiRuntime(Context application) {
        scroller = new OverScroller(application);
    }

    private native int input(AndroidText text, int id, int epoch, int kind, int seq, long ns,
                             float x, float y, float dx, float dy);

    public void touch(TouchSession.Sample sample) {
        gestures.sample(sample);
    }

    private int send(TouchSession.Kind kind, int seq, long ns, float x, float y, float dx, float dy) {
        switch (kind) {
            case FLING_BEGIN -> {
                lastX = lastY = 0;
                scroller.fling(0, 0, Math.round(dx), Math.round(dy), Integer.MIN_VALUE,
                        Integer.MAX_VALUE, Integer.MIN_VALUE, Integer.MAX_VALUE);
                dx = dy = 0;
            }
            case FLING_END -> scroller.forceFinished(true);
            case SCROLL_BEGIN, SCROLL_MOVE, FLING_MOVE -> {
                dx /= density;
                dy /= density;
            }
            default -> { }
        }
        int result = input(text, id, text.epoch(), kind.code, seq, ns, x / density, y / density, dx, dy);
        observe();
        if (result < 0 || result > 3) throw new IllegalStateException("Android touch " + kind);
        switch (kind) {
            case MOVE, SCROLL_MOVE, FLING_MOVE -> { }
            default -> Log.i(TAG, "touch=" + kind + " seq=" + seq + " result=" + result);
        }
        return result;
    }

    private void advanceMomentum() {
        if (!gestures.flinging()) return;
        scroller.computeScrollOffset();
        int x = scroller.getCurrX(), y = scroller.getCurrY();
        gestures.momentum(System.nanoTime(), x - lastX, y - lastY, scroller.isFinished());
        lastX = x;
        lastY = y;
    }

    public void configure(float value, float refreshRate) {
        fontScale = value;
        if (refreshRate > 0) interval = Math.round(1_000_000_000.0 / refreshRate);
    }

    public void increment(int code) {
        commands.add(code);
    }

    public synchronized void page(boolean down) {
        pendingPixels += down ? pagePixels : -pagePixels;
    }

    private synchronized float takeScroll() {
        float pixels = pendingPixels;
        pendingPixels = 0;
        return pixels;
    }

    private native long invoke(AndroidText text, int id, int op, long generation, long nanos,
                               int[] viewport, float value, int epoch);

    private void check(int op, int[] viewport, float value) {
        if (invoke(text, id, op, 0, 0, viewport, value, text.epoch()) != 0)
            throw new IllegalStateException("Android runtime operation " + op);
        observe();
    }

    private void initialize() {
        if (created) return;
        System.loadLibrary("nativebit_vk");
        try {
            Log.i(TAG, AndroidTextCheck.run());
        } catch (AssertionError failure) {
            throw new IllegalStateException("Text check failed", failure);
        }
        text = new AndroidText();
        check(CREATE, null, 0);
        created = true;
    }

    private void event(int kind) {
        initialize();
        check(kind, null, 0);
    }

    public void cancel() {
        gestures.cancel(System.nanoTime());
        takeScroll();
        event(4);
    }
    public void endIme() { event(5); }
    private boolean visible;
    public void occlude() { visible = false; event(1); Log.i(TAG, "hidden=" + id); }
    public void expose() { event(2); visible = true; }

    public void viewport(WindowHost.Geometry g) {
        initialize();
        density = g.density();
        int bottom = g.contentBottomInset();
        pagePixels = Math.max(0, g.height() - g.top() - bottom) * 0.75f;
        text.configure(g.density(), fontScale);
        check(VIEW, new int[]{g.width(), g.height(), g.left(), g.top(), g.right(), bottom},
                g.density());
        imeInsets(g);
    }

    @Override public void imeInsets(WindowHost.Geometry g) {
        Log.i(TAG, "viewport=" + g);
    }

    public void afterUpload() {
        if (command == KeyEvent.KEYCODE_D) {
            command = KeyEvent.KEYCODE_SPACE;
            Log.i(TAG, "before submit after upload");
            android.os.SystemClock.sleep(900);
        }
    }

    // Called synchronously by nb_ui_submit. Only the current call owns a packet.
    private int present() {
        if (submit == null || actual != null) throw new IllegalStateException("Invalid submit");
        if (command == KeyEvent.KEYCODE_X) return 4;
        if (command == KeyEvent.KEYCODE_T) {
            command = KeyEvent.KEYCODE_SPACE;
            return 1;
        }
        actual = submit.present(-1);
        return switch (actual) {
            case ACCEPTED -> 0;
            case RETRY, DEFERRED, REBUILD -> 1;
            default -> 4;
        };
    }

    public Result step(long generation, long nanos, WindowHost.Submit callback) {
        initialize();
        if (visible) {
            advanceMomentum();
            float pixels = takeScroll();
            if (pixels != 0) check(SCROLL, null, pixels / density);
        }
        if (visible && command == 0) {
            Integer next = commands.poll();
            if (next != null) {
                command = next;
                event(3);
            }
        }
        submit = callback;
        actual = null;
        try {
            // step_paced takes a duration. Choreographer supplies an absolute timestamp.
            frameGeneration = generation;
            long result = invoke(text, id, STEP, generation, interval, null, 0, text.epoch());
            observe();
            int code = (int) result;
            long wait = result >> 32;
            Status status = switch (code) {
                case 0 -> Status.ACCEPTED;
                case 1 -> actual == null ? Status.RETRY : actual;
                case 2 -> Status.DEFERRED;
                case 3 -> Status.NO_WORK;
                default -> Status.FATAL;
            };
            if (actual == Status.DEVICE_LOST) status = actual;
            if (status == Status.ACCEPTED && actual == Status.ACCEPTED) {
                text.accepted();
                command = 0;
                if (!commands.isEmpty()) wait = 0;
            }
            if (gestures.flinging()) wait = 0;
            Log.i(TAG, "window=" + id + " generation=" + generation + " status=" + status + " wait=" + wait);
            return new Result(status, wait);
        } finally {
            submit = null;
        }
    }

    public void shutdown() {
        try {
            if (created) check(CLOSE, null, 0);
        } finally {
            if (text != null) text.clear();
            created = false;
            Log.i(TAG, "shutdown=" + id);
        }
    }
}
