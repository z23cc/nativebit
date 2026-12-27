package dev.nativebit.android;

import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import java.util.function.LongConsumer;

/** One logical window. Entry points and completions run on the UI thread. */
public final class WindowHost {
    public record Geometry(int width, int height, float density, int rotation,
                           int left, int top, int right, int bottom, boolean imeVisible, int imeBottom) {
        // A floating IME can be visible without reserving the bottom of the window.
        public int contentBottomInset() { return Math.max(bottom, imeBottom); }

        boolean sameViewport(Geometry other) {
            return width == other.width && height == other.height && density == other.density
                    && rotation == other.rotation && left == other.left && top == other.top
                    && right == other.right && contentBottomInset() == other.contentBottomInset();
        }

        boolean valid() {
            return width > 0 && height > 0 && density > 0 && Float.isFinite(density);
        }
    }

    public enum Status { ACCEPTED, RETRY, DEFERRED, NO_WORK, REBUILD, DEVICE_LOST, FATAL }
    public enum Readiness { READY, REPAINT, BUSY, REBUILD, FATAL }
    public record Result(Status status, long waitMs) {}

    public interface Loop {
        void runtime(Runnable task);
        void main(Runnable task);
        void vsync(LongConsumer task);
        void later(long delayMs, Runnable task);
    }

    /** Borrowed only for the duration of step, like the native packet passed to present. */
    public interface Submit {
        Status present(long packet);
    }

    public interface Runtime {
        void cancel();
        void endIme();
        void occlude();
        void viewport(Geometry geometry);
        void expose();
        Result step(long generation, long frameNanos, Submit submit);
        void shutdown();
    }

    public interface TouchRuntime extends Runtime {
        void touch(TouchSession.Sample sample);
    }

    interface EditorRuntime extends TouchRuntime {
        ImeState ime();
        void imeInsets(Geometry snapshot);
        void edit(ImeState.Edit edit);
    }

    record AxCommand(int kind, String text, int start, int end) {
        static final int SET_TEXT = 4, SELECT = 5, FORWARD = 6, BACKWARD = 7;
        boolean scroll() { return kind == FORWARD || kind == BACKWARD; }
        boolean valid(long id) {
            if (scroll() != (id == 0)) return false;
            return switch (kind) {
                case 1, 2, 3, FORWARD, BACKWARD -> text == null && start == 0 && end == 0;
                case SELECT -> text == null && start >= 0 && start <= end && end <= 32768;
                case SET_TEXT -> start == 0 && end == 0 && text != null && text.length() <= 32768
                        && text.codePoints().noneMatch(c -> (c >= 0xd800 && c <= 0xdfff)
                                || c == 0 || c == '\r' || c == '\n');
                default -> false;
            };
        }
    }

    interface AxRuntime extends EditorRuntime {
        void accessibility(Consumer<AxSnapshot> receiver);
        boolean axAction(int revision, long packedId, AxCommand command);
    }

    interface AxClient {
        void update(AxSnapshot snapshot, Geometry geometry);
        void clicked(long packedId);
        void clear();
    }

    private AxClient axClient;
    private volatile Object axToken;

    void accessibility(long id, AxClient client) {
        if (!current(id) || axClient == client) return;
        clearAx();
        axClient = client;
        if (lease != null && client != null) {
            subscribeAx();
            requestFrame(id);
        }
    }

    private void subscribeAx() {
        if (axClient == null || !(runtime instanceof AxRuntime sink)) return;
        long id = binding;
        Lease active = lease;
        Object token = new Object();
        axToken = token;
        dispatch(() -> sink.accessibility(snapshot -> loop.main(() -> {
            // The first tree can arrive before complete opens the input gate.
            if (current(id) && token == axToken && active == lease && !active.revoked) {
                axClient.update(snapshot, geometry);
            }
        })));
    }

    private void clearAx() {
        if (axToken == null) return;
        axToken = null;
        dispatch(() -> ((AxRuntime) runtime).accessibility(null));
        axClient.clear();
    }

    boolean axAction(long id, int revision, long packedId, int kind) {
        return axAction(id, revision, packedId, new AxCommand(kind, null, 0, 0));
    }

    boolean axAction(long id, int revision, long packedId, AxCommand command) {
        int kind = command.kind();
        Lease active = lease;
        Object token = axToken;
        if (!current(id) || !input || active.inputBlocked || token == null
                || (kind != 1 && !command.scroll() && (!focused || !connected))
                || revision <= 0 || revision > 0x3fffffff
                || !command.valid(packedId) || queued.get() >= INPUT_LIMIT) return false;
        long ticket = inputEpoch;
        if (connected) editor.beforeTouch();
        queued.incrementAndGet();
        dispatch(() -> {
            queued.decrementAndGet();
            if (ticket == inputEpoch && token == axToken && !active.revoked && !active.inputBlocked) {
                boolean applied = ((AxRuntime) runtime).axAction(revision, packedId, command);
                if (applied && (kind == 1 || kind == 3)) loop.main(() -> {
                    if (current(id) && token == axToken && ticket == inputEpoch
                            && active == lease && !active.revoked && !active.inputBlocked)
                        axClient.clicked(packedId);
                });
            }
        });
        requestFrame(id);
        return true;
    }

    interface Editor {
        default void beforeTouch() {}
        void update(ImeState.Update update);
        void disconnect();
    }

    private Editor editor;
    private long attachment;
    private boolean connected;

    void editor(long id, Editor client) {
        if (current(id)) editor = client;
    }

    private void connect() {
        if (connected || editor == null || !focused || lease == null ||
                !(runtime instanceof EditorRuntime sink)) return;
        connected = true;
        long token = ++attachment;
        dispatch(() -> sink.ime().attach(update -> loop.main(() -> {
            if (token == attachment && connected) editor.update(update);
        })));
    }

    private void disconnect() {
        if (!connected) return;
        editor.disconnect(); // Publish the open batch before the worker's endIme.
        connected = false;
        attachment++;
        dispatch(() -> ((EditorRuntime) runtime).ime().attach(null));
    }

    void edit(long id, ImeState.Edit edit) {
        if (!connected || !current(id)) return;
        dispatch(() -> ((EditorRuntime) runtime).edit(edit));
        requestFrame(id);
    }

    boolean currentCaret(long id, long generation) {
        return current(id) && lease != null && lease.generation == generation && input;
    }

    public sealed interface Endpoint permits Target, ChildTarget {
        void retire(long surface);
    }

    /** Direct holder access. The UI must drain this operation before returning. */
    public non-sealed interface Target extends Endpoint {
        Status present(long surface, Geometry geometry, long packet);
    }

    /** A private child survives detach until the serial worker releases it. */
    public non-sealed interface ChildTarget extends Endpoint {
        void resize(Geometry geometry);
        Readiness prepare(Geometry geometry);
        default boolean needsRecheck() { return false; }
        Status present(long surface, Geometry geometry, long packet, BooleanSupplier current);
        void release();
    }

    private static final class Face {
        final long id;
        final Endpoint target;
        boolean retired;

        Face(long id, Endpoint target) {
            this.id = id;
            this.target = target;
        }

        synchronized void retire() {
            if (!retired) {
                retired = true;
                target.retire(id);
            }
        }
    }

    private static final class Lease {
        final long generation;
        final Face face;
        final Geometry geometry;
        volatile boolean revoked;
        volatile boolean inputBlocked;

        Lease(long generation, Face face, Geometry geometry) {
            this.generation = generation;
            this.face = face;
            this.geometry = geometry;
        }

        void revoke(boolean retire) {
            revoked = true;
            // Close before draining so a queued presenter cannot barge in.
            synchronized (face) {
                if (retire && face.target instanceof Target) face.retire();
            }
        }

        Status present(long packet) {
            if (face.target instanceof ChildTarget child) {
                if (revoked) return Status.RETRY;
                Status status = child.present(face.id, geometry, packet, () -> !revoked);
                return revoked && status != Status.DEVICE_LOST ? Status.RETRY : status;
            }
            synchronized (face) {
                if (revoked) return Status.RETRY;
                return ((Target) face.target).present(face.id, geometry, packet);
            }
        }
    }

    private final Loop loop;
    private final Runtime runtime;
    private final Consumer<String> failure;
    private long sequence, binding, timer;
    private boolean resumed, closed, failed, input, scheduled, requested, busy, full;
    private boolean workerFault; // Worker thread only.
    private boolean focused = true, overloaded, stream;
    private volatile long inputEpoch;
    private static final int INPUT_LIMIT = 256;
    private final AtomicInteger queued = new AtomicInteger();
    private Face face;
    private Geometry geometry;
    private Lease lease;
    private List<Runnable> pending = new ArrayList<>();
    private List<Runnable> drawing = new ArrayList<>();

    public WindowHost(Loop loop, Runtime runtime, Consumer<String> failure) {
        this.loop = loop;
        this.runtime = runtime;
        this.failure = failure;
        hide(false);
    }

    private void dispatch(Runnable task) {
        loop.runtime(() -> {
            if (workerFault) return;
            try {
                task.run();
            } catch (RuntimeException error) {
                workerFault = true;
                loop.main(() -> fail("Window runtime failed: " + error));
            }
        });
    }

    public long bind() {
        if (closed) throw new IllegalStateException("Window already closed");
        long next = ++sequence;
        detach(next, false);
        focused = true;
        return next;
    }

    private boolean current(long id) {
        return id != 0 && binding == id;
    }

    private boolean owns(long id, long surface) {
        return current(id) && face != null && face.id == surface;
    }

    public void destroy(long id, boolean changingConfigurations) {
        if (current(id)) detach(0, !changingConfigurations);
    }

    private void detach(long next, boolean finish) {
        disconnect();
        editor = null;
        binding = next;
        resumed = false;
        closed = finish;
        dropFace();
        axClient = null;
        if (finish) {
            timer++;
            loop.runtime(runtime::shutdown);
        }
        settle();
    }

    public void resume(long id) {
        if (!current(id) || resumed) return;
        resumed = true;
        activate();
    }

    public void pause(long id) {
        if (!current(id) || !resumed) return;
        resumed = false;
        deactivate();
        settle();
    }

    public long created(long id, Endpoint target) {
        if (!current(id)) return 0;
        dropFace();
        long surface = ++sequence;
        face = new Face(surface, Objects.requireNonNull(target));
        settle();
        return surface;
    }

    public void removed(long id, long surface) {
        if (!owns(id, surface)) return; // Already drained by destroy, rebind or replacement.
        dropFace();
        settle();
    }

    private void dropFace() {
        deactivate();
        if (face != null) {
            face.retire();
            if (face.target instanceof ChildTarget child) {
                // Cleanup must run even after a worker fault. A loss first observed here
                // must stop a replacement window before it can publish input.
                loop.runtime(() -> {
                    try {
                        child.release();
                    } catch (RuntimeException error) {
                        workerFault = true;
                        loop.main(() -> fail("Window retirement failed: " + error));
                    }
                });
            }
        }
        face = null;
        geometry = null;
    }

    public void changed(long id, long surface, Geometry next) {
        if (!owns(id, surface) || Objects.equals(geometry, next)) return;
        geometry = next;
        // A floating keyboard can appear or move without changing hit targets.
        // Keep the render lease, queued input and editor connection in that case.
        if (lease != null && next != null && lease.geometry.sameViewport(next)) {
            if (runtime instanceof EditorRuntime sink) dispatch(() -> sink.imeInsets(next));
            return;
        }
        if (next == null || !next.valid()) {
            deactivate();
            settle();
            return;
        }
        if (lease != null) {
            input = false;
            stream = false;
            inputEpoch++;
            lease.revoke(false);
            lease = null;
            // The system is waiting for this Surface, even when its viewport changes.
            pending.addAll(0, drawing);
            drawing.clear();
            dispatch(runtime::cancel);
        }
        activate();
    }

    private void activate() {
        if (!resumed || face == null || geometry == null || !geometry.valid() || failed) return;
        timer++;
        face.retired = false;
        lease = new Lease(++sequence, face, geometry);
        Geometry viewport = geometry;
        if (face.target instanceof ChildTarget child) {
            try {
                child.resize(viewport);
            } catch (RuntimeException error) {
                fail("Cannot attach Vulkan layer: " + error);
                return;
            }
        }
        dispatch(() -> runtime.viewport(viewport));
        subscribeAx();
        connect();
        full = true;
        requestFrame(binding);
    }

    private void deactivate() {
        clearAx();
        disconnect();
        if (lease == null) return;
        input = requested = full = false;
        stream = false;
        inputEpoch++;
        lease.revoke(true);
        lease = null;
        hide(true);
    }

    private void hide(boolean cancel) {
        long ticket = ++timer;
        long generation = ++sequence;
        dispatch(() -> {
            if (cancel) {
                runtime.cancel();
                runtime.endIme();
            }
            runtime.occlude();
            hiddenStep(ticket, generation);
        });
    }

    private void hiddenStep(long ticket, long generation) {
        Result result = runtime.step(generation, System.nanoTime(), packet -> Status.RETRY);
        loop.main(() -> {
            if (ticket != timer || closed || failed) return;
            if (result.status == Status.FATAL || result.status == Status.DEVICE_LOST) {
                fail("Hidden runtime step failed");
            } else if (result.waitMs >= 0 || result.status == Status.DEFERRED
                    || result.status == Status.RETRY) {
                long delay = result.waitMs < 0 ? 16 : Math.max(1, result.waitMs);
                loop.later(delay, () -> {
                    if (ticket == timer) dispatch(() -> hiddenStep(ticket, generation));
                });
            }
        });
    }

    public boolean acceptsInput(long id) {
        return current(id) && input && focused && !lease.inputBlocked;
    }

    public void focus(long id, boolean value) {
        if (!current(id) || focused == value) return;
        focused = value;
        if (value) connect();
        else if (connected) {
            disconnect();
            dispatch(runtime::endIme);
            requestFrame(id);
        }
        if (!value && input) {
            interruptTouch();
            requestFrame(id);
        }
    }

    private void interruptTouch() {
        stream = false;
        inputEpoch++;
        if (runtime instanceof TouchRuntime) dispatch(runtime::cancel);
    }

    public boolean touch(long id, TouchSession.Sample sample) {
        Lease active = lease;
        if (!current(id) || !input || active.inputBlocked || !(runtime instanceof TouchRuntime sink)) return false;
        // In split screen a new press may itself be what gives us focus.
        if (!stream && sample.action() != TouchSession.Action.DOWN) return false;
        if (connected && (sample.action() == TouchSession.Action.DOWN
                || sample.action() == TouchSession.Action.UP)) editor.beforeTouch();
        // A stalled worker must not accumulate an unbounded MotionEvent history.
        if (queued.get() >= INPUT_LIMIT) {
            if (!overloaded) {
                overloaded = true;
                interruptTouch();
                requestFrame(id);
            }
            return false;
        }
        overloaded = false;
        stream = switch (sample.action()) {
            case UP, LIFT, CANCEL -> false;
            default -> true;
        };
        long ticket = inputEpoch;
        queued.incrementAndGet();
        dispatch(() -> {
            queued.decrementAndGet();
            if (ticket == inputEpoch && !active.inputBlocked) sink.touch(sample);
        });
        requestFrame(id);
        return true;
    }

    public void redraw(long id, long surface, Runnable done) {
        if (!owns(id, surface) || lease == null) {
            done.run();
            return;
        }
        pending.add(done);
        full = true;
        requestFrame(id);
    }

    public void requestFrame(long id) {
        if (!current(id) || lease == null) return;
        timer++;
        requested = true;
        schedule();
    }

    private void schedule() {
        if (requested && !busy && !scheduled && lease != null) {
            scheduled = true;
            loop.vsync(this::tick);
        }
    }

    private void tick(long nanos) {
        scheduled = false;
        Lease active = lease;
        if (active == null || !requested || busy) return;
        busy = true;
        requested = false;
        boolean expose = full;
        full = false;
        drawing = pending;
        pending = new ArrayList<>();
        dispatch(() -> {
            if (active.revoked) {
                loop.main(() -> complete(active, null, expose, null));
                return;
            }
            Readiness ready = active.face.target instanceof ChildTarget target
                    ? target.prepare(active.geometry) : Readiness.READY;
            boolean redraw = expose || ready == Readiness.REPAINT;
            if ((ready != Readiness.READY && ready != Readiness.REPAINT) || active.revoked) {
                Status status = switch (ready) {
                    case BUSY, READY, REPAINT -> Status.DEFERRED;
                    case REBUILD -> Status.REBUILD;
                    case FATAL -> Status.FATAL;
                };
                if (status == Status.REBUILD || status == Status.FATAL) active.inputBlocked = true;
                loop.main(() -> complete(active, new Result(status, -1), redraw, null));
                return;
            }
            if (redraw) runtime.expose();
            Submission submit = new Submission(active);
            Result result;
            try {
                result = runtime.step(active.generation, nanos, submit);
            } finally {
                submit.open = false;
            }
            Result checked = submit.checked(result);
            // Queued input can run before main receives this completion.
            if (checked.status == Status.REBUILD || checked.status == Status.FATAL
                    || checked.status == Status.DEVICE_LOST) active.inputBlocked = true;
            if (checked.status == Status.ACCEPTED && active.face.target instanceof ChildTarget child
                    && child.needsRecheck() && (checked.waitMs < 0 || checked.waitMs > 16)) {
                loop.main(() -> complete(active, new Result(Status.ACCEPTED, 16), redraw, null));
                return;
            }
            loop.main(() -> complete(active, checked, redraw, submit.error));
        });
    }

    private static final class Submission implements Submit {
        final Lease lease;
        final Thread owner = Thread.currentThread();
        boolean open = true;
        Status actual;
        String error;

        Submission(Lease lease) { this.lease = lease; }

        public Status present(long packet) {
            if (Thread.currentThread() != owner || !open || actual != null)
                throw new IllegalStateException("Submit outside synchronous step");
            try {
                actual = lease.present(packet);
            } catch (RuntimeException targetFailure) {
                // A lost platform target only faults this lease. Complete on the UI thread
                // so a concurrent rebind can discard the failure just like a late success.
                error = targetFailure.getClass().getSimpleName();
                actual = Status.FATAL;
            }
            return actual;
        }

        Result checked(Result result) {
            if (actual == Status.DEVICE_LOST) return new Result(actual, -1);
            if (result.status == Status.ACCEPTED && actual != Status.ACCEPTED
                    || actual != null && actual != result.status) {
                return new Result(Status.FATAL, -1);
            }
            return result;
        }
    }

    private void complete(Lease active, Result result, boolean exposed, String error) {
        busy = false;
        if (result != null && result.status == Status.DEVICE_LOST) {
            fail("Vulkan device lost");
            return;
        }
        if (active != lease) {
            schedule();
            return;
        }
        List<Runnable> finished = drawing;
        drawing = new ArrayList<>();
        switch (result.status) {
            case FATAL -> {
                drawing = finished;
                fail(error == null ? "Window submission failed" : "Window submission failed: " + error);
                return;
            }
            case ACCEPTED -> {
                active.inputBlocked = false;
                input = true;
            }
            case RETRY, DEFERRED, REBUILD, NO_WORK -> {
                if (result.status == Status.REBUILD) {
                    input = false;
                    interruptTouch();
                    full = true;
                }
                if (exposed || result.status != Status.NO_WORK) {
                    finished.addAll(pending);
                    pending = finished;
                    full |= exposed;
                    if (requested || result.waitMs <= 0) requested = true;
                    else wake(result.waitMs);
                    schedule();
                    return;
                }
            }
        }
        if (!requested && result.waitMs >= 0) wake(result.waitMs);
        schedule();
        finish(finished);
    }

    private void wake(long delay) {
        long ticket = ++timer;
        if (delay == 0) requested = true;
        else loop.later(delay, () -> {
            if (timer == ticket) requestFrame(binding);
        });
    }

    private void fail(String message) {
        if (failed || closed) return;
        failed = true;
        deactivate();
        settle();
        failure.accept(message);
    }

    private void settle() {
        List<Runnable> all = drawing;
        all.addAll(pending);
        drawing = new ArrayList<>();
        pending = new ArrayList<>();
        finish(all);
    }

    private static void finish(List<Runnable> callbacks) {
        for (Runnable callback : callbacks) callback.run();
    }
}
