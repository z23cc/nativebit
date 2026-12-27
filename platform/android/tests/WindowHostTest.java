package dev.nativebit.android;

import dev.nativebit.android.ImeState.Edit;
import dev.nativebit.android.ImeState.Model;
import dev.nativebit.android.ImeState.Update;
import dev.nativebit.android.TouchSession.Action;
import dev.nativebit.android.TouchSession.Sample;
import dev.nativebit.android.WindowHost.Geometry;
import dev.nativebit.android.WindowHost.Readiness;
import dev.nativebit.android.WindowHost.Result;
import dev.nativebit.android.WindowHost.Status;
import dev.nativebit.android.WindowHost.Submit;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Queue;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.LongConsumer;

public final class WindowHostTest {
    private static final Geometry SCREEN = new Geometry(800, 600, 2, 0, 0, 24, 0, 12, false, 0);
    private static final Geometry KEYBOARD = new Geometry(800, 600, 2, 0, 0, 24, 0, 12, true, 250);

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static void settled(List<String> done, String... expected) {
        check(done.size() == expected.length && done.containsAll(List.of(expected)),
                "Expected one completion each for " + List.of(expected) + ", got " + done);
    }

    private static final class Loop implements WindowHost.Loop {
        final Queue<Runnable> runtime = new ConcurrentLinkedQueue<>();
        final Queue<Runnable> main = new ConcurrentLinkedQueue<>();
        final Queue<LongConsumer> frames = new ArrayDeque<>();
        final Queue<Timer> timers = new ArrayDeque<>();
        long nanos;

        record Timer(long delay, Runnable wake) {}

        public void runtime(Runnable task) { runtime.add(task); }
        public void main(Runnable task) { main.add(task); }
        public void vsync(LongConsumer task) { frames.add(task); }
        public void later(long delayMs, Runnable task) { timers.add(new Timer(delayMs, task)); }

        void drain() {
            // Allow a full 256-sample touch queue and the cancellation behind it.
            for (int i = 0; i < 512; i++) {
                Runnable task = runtime.poll();
                if (task == null) task = main.poll();
                if (task == null) return;
                task.run();
            }
            throw new AssertionError("Queue never idled");
        }

        void tick() {
            drain();
            check(!frames.isEmpty(), "No frame scheduled");
            nanos += 16_666_667;
            var callbacks = new ArrayList<>(frames);
            frames.clear();
            for (LongConsumer callback : callbacks) callback.accept(nanos);
        }

        void wake(long delay) {
            check(!timers.isEmpty() && timers.element().delay() == delay, "Wrong wakeup delay");
            timers.remove().wake().run();
            drain();
        }
    }

    private static class Probe implements WindowHost.Runtime, WindowHost.Target {
        final Loop loop = new Loop();
        final List<String> events = new CopyOnWriteArrayList<>();
        final List<Long> retired = new ArrayList<>();
        final List<String> failures = new ArrayList<>();
        final WindowHost host = new WindowHost(loop, this, failures::add);
        final long binding = host.bind();
        final Child child = new Child();
        final long surface;
        Geometry viewport;
        boolean hidden;
        long generation;
        long presented;
        Status answer = Status.ACCEPTED;
        Status hiddenAnswer = Status.NO_WORK;
        Status submitted;
        boolean skipSubmit;
        long waitMs = -1;
        Runnable layout = () -> {};
        Runnable access = () -> {};

        Probe() { this(false); }

        Probe(boolean useChild) {
            surface = host.created(binding, useChild ? child : this);
        }

        private final class Child implements WindowHost.ChildTarget {
            final Thread ui = Thread.currentThread();
            Geometry size;
            Readiness readiness = Readiness.READY;
            Function<BooleanSupplier, Status> draw = current -> answer;

            public void resize(Geometry geometry) {
                check(Thread.currentThread() == ui, "Child resized off UI");
                size = geometry;
                events.add("resize");
            }

            public Readiness prepare(Geometry geometry) {
                check(geometry.equals(size) && geometry.equals(viewport), "Unprepared child size");
                events.add("prepare");
                return readiness;
            }

            public Status present(long id, Geometry geometry, long packet, BooleanSupplier current) {
                check(id == surface && geometry.equals(viewport) && packet == 42, "Wrong child packet");
                check(current.getAsBoolean(), "Child entered without a current lease");
                events.add("child present");
                return draw.apply(current);
            }

            public void retire(long id) {
                check(Thread.currentThread() == ui && id == surface, "Wrong child detach");
                Probe.this.retire(id);
            }

            public void release() {
                check(Thread.currentThread() != ui, "Child released on UI");
                events.add("release");
            }
        }

        public void cancel() { events.add("cancel"); }
        public void endIme() { events.add("endIme"); }
        public void occlude() { hidden = true; events.add("occlude"); }
        public void viewport(Geometry value) { viewport = value; events.add("viewport"); }
        public void expose() { hidden = false; events.add("expose"); }
        public void shutdown() { events.add("shutdown"); }

        public Result step(long id, long frameNanos, Submit submit) {
            if (hidden) {
                events.add("hidden");
                check(submit.present(42) == Status.RETRY, "Hidden step could submit");
                return new Result(hiddenAnswer, waitMs);
            }
            generation = id;
            events.add("step");
            layout.run();
            if (skipSubmit || answer == Status.DEFERRED || answer == Status.NO_WORK)
                return new Result(answer, waitMs);
            submitted = submit.present(42);
            return new Result(submitted, waitMs);
        }

        public Status present(long id, Geometry geometry, long packet) {
            check(geometry.equals(viewport) && packet == 42, "Wrong viewport or packet");
            access.run();
            presented = id;
            events.add("present");
            return answer;
        }

        public void retire(long id) {
            retired.add(id);
            events.add("retire");
        }

        void ready() {
            host.resume(binding);
            host.changed(binding, surface, SCREEN);
            loop.drain();
            check(!input(), "Viewport alone opened input");
        }

        boolean input() { return host.acceptsInput(binding); }

        void frame() {
            loop.tick();
            loop.drain();
        }

        void beforeCompletion() {
            loop.tick();
            while (!loop.runtime.isEmpty()) loop.runtime.remove().run();
            check(!loop.main.isEmpty(), "Missing frame completion");
        }

        void expect(String... sequence) {
            int index = 0;
            for (String event : events) {
                if (index < sequence.length && sequence[index].equals(event)) index++;
            }
            check(index == sequence.length, "Expected " + List.of(sequence) + ", got " + events);
        }
    }

    private static Probe visible() {
        Probe p = new Probe();
        p.ready();
        p.beforeCompletion();
        check(p.presented == p.surface && !p.input(), "Input must wait for main completion");
        p.loop.drain();
        p.expect("occlude", "hidden", "viewport", "expose", "step", "present");
        check(p.input(), "Accepted first frame did not open input");
        p.events.clear();
        return p;
    }

    private static boolean await(CountDownLatch latch, long millis) {
        try {
            return latch.await(millis, TimeUnit.MILLISECONDS);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new AssertionError(interrupted);
        }
    }

    private static FutureTask<Void> startFrame(Probe p, CountDownLatch entered) {
        p.host.requestFrame(p.binding);
        p.loop.tick();
        FutureTask<Void> worker = startWorker(p);
        check(await(entered, 5000), "Runtime did not reach the barrier");
        return worker;
    }

    private static FutureTask<Void> startWorker(Probe p) {
        var worker = new FutureTask<Void>(() -> {
            while (!p.loop.runtime.isEmpty()) p.loop.runtime.remove().run();
            return null;
        });
        Thread thread = new Thread(worker, "WindowHostTest-runtime");
        thread.setDaemon(true);
        thread.start();
        return worker;
    }

    private static void removeDuringLayout() throws Exception {
        Probe p = visible();
        CountDownLatch entered = new CountDownLatch(1);
        p.layout = () -> {
            entered.countDown();
            await(new CountDownLatch(1), 2000);
            p.events.add("layout finished");
        };
        FutureTask<Void> frame = startFrame(p, entered);
        long start = System.nanoTime();
        p.host.removed(p.binding, p.surface);
        check(System.nanoTime() - start < TimeUnit.SECONDS.toNanos(1), "Removal waited on layout");
        check(!p.input() && p.retired.equals(List.of(p.surface)), "Removal did not revoke immediately");
        frame.get(5, TimeUnit.SECONDS);
        p.loop.drain();
        p.expect("retire", "layout finished", "cancel", "endIme", "occlude", "hidden");
        check(p.submitted == Status.RETRY && !p.events.contains("present") && !p.input(),
                "Revoked frame entered the target or reopened input");
    }

    private static void removeDuringAccess() throws Exception {
        Probe p = visible();
        CountDownLatch entered = new CountDownLatch(1);
        CountDownLatch removing = new CountDownLatch(1);
        CountDownLatch returned = new CountDownLatch(1);
        p.access = () -> {
            entered.countDown();
            check(await(removing, 5000), "Removal never started");
            check(!await(returned, 200), "Removal returned inside target access");
        };
        FutureTask<Void> frame = startFrame(p, entered);
        removing.countDown();
        p.host.removed(p.binding, p.surface);
        returned.countDown();
        check(p.retired.equals(List.of(p.surface)), "Removal returned before retire");
        frame.get(5, TimeUnit.SECONDS);
        p.loop.drain();
        p.expect("present", "retire");
        check(!p.input(), "Late successful completion reopened input");
    }

    private static void keyboardGeometry() {
        Probe p = visible();
        long old = p.generation;
        p.host.changed(p.binding, p.surface, KEYBOARD);
        check(!p.input(), "IME resize kept stale hit targets");
        p.beforeCompletion();
        check(!p.input() && p.generation != old && KEYBOARD.equals(p.viewport), "Stale geometry");
        p.loop.drain();
        p.expect("cancel", "viewport", "expose", "step", "present");
        check(p.input() && p.retired.isEmpty() && !p.events.contains("endIme")
                && !p.events.contains("occlude"), "IME resize interrupted editing");
    }

    private static void replaceSurface() {
        Probe p = visible();
        long old = p.generation;
        List<String> done = new ArrayList<>();
        p.host.redraw(p.binding, p.surface, () -> done.add("drawing"));
        p.beforeCompletion();
        p.host.redraw(p.binding, p.surface, () -> done.add("pending"));
        long next = p.host.created(p.binding, p);
        check(next != p.surface && p.retired.equals(List.of(p.surface)), "Reused surface identity");
        settled(done, "drawing", "pending");
        p.host.changed(p.binding, next, SCREEN);
        p.host.removed(p.binding, p.surface);
        p.loop.drain();
        check(!p.input(), "Old frame completion authorized replacement");
        p.events.clear();
        p.frame();
        p.expect("expose", "step", "present");
        check(p.generation != old && p.presented == next && p.input(), "No equal-size repaint");
        settled(done, "drawing", "pending");
    }

    private static void activityHandoff() {
        Probe p = visible();
        p.host.requestFrame(p.binding);
        p.beforeCompletion();
        long second = p.host.bind();
        check(second != p.binding && p.retired.equals(List.of(p.surface)), "Binding not drained");
        long surface = p.host.created(second, p);
        p.host.changed(second, surface, SCREEN);
        p.host.resume(second);
        p.host.pause(p.binding);
        p.host.destroy(p.binding, false);
        p.host.removed(p.binding, p.surface);
        p.loop.drain();
        check(!p.input() && !p.host.acceptsInput(second), "Old completion crossed bindings");
        p.frame();
        check(p.host.acceptsInput(second) && p.presented == surface, "Stale activity detached successor");
        p.host.destroy(second, true);
        p.host.removed(second, surface);
        p.loop.drain();
        check(!p.events.contains("shutdown") && p.retired.equals(List.of(p.surface, surface)),
                "Configuration change closed window or leaked surface");
        long last = p.host.bind();
        long face = p.host.created(last, p);
        p.host.resume(last);
        p.host.changed(last, face, SCREEN);
        p.frame();
        check(p.host.acceptsInput(last), "Retained window did not resume");
        p.events.clear();
        List<Long> done = new ArrayList<>();
        p.host.redraw(last, face, () -> done.add(face));
        p.host.destroy(last, false);
        p.host.destroy(last, false);
        p.host.removed(last, face);
        check(!p.host.acceptsInput(last) && !p.events.contains("shutdown"), "Synchronous shutdown");
        p.loop.drain();
        p.expect("retire", "cancel", "endIme", "occlude", "hidden", "shutdown");
        check(p.events.stream().filter("shutdown"::equals).count() == 1
                && p.retired.equals(List.of(p.surface, surface, face))
                && done.equals(List.of(face)), "Final cleanup must run once");
    }

    private static void redrawBuckets() {
        Probe p = visible();
        List<String> done = new ArrayList<>();
        p.host.redraw(p.binding, p.surface, () -> {
            done.add("first");
            p.host.redraw(p.binding, p.surface, () -> done.add("reentrant"));
        });
        p.loop.tick();
        p.host.redraw(p.binding, p.surface, () -> done.add("later"));
        check(done.isEmpty(), "Redraw settled on scheduling");
        p.loop.drain();
        check(done.equals(List.of("first")), "Frame consumed later redraws");
        p.frame();
        settled(done, "first", "later", "reentrant");
    }

    private static void redrawAcrossGeometry(boolean retry) {
        Probe p = visible();
        List<String> done = new ArrayList<>();
        String first = retry ? "retry" : "drawing";
        p.host.redraw(p.binding, p.surface, () -> done.add(first));
        if (retry) {
            p.answer = Status.RETRY;
            p.frame();
            p.answer = Status.ACCEPTED;
        } else {
            p.beforeCompletion();
        }
        p.expect("present");
        check(p.submitted == (retry ? Status.RETRY : Status.ACCEPTED), "Wrong old frame result");
        p.host.redraw(p.binding, p.surface, () -> done.add("pending"));
        p.host.changed(p.binding, p.surface, KEYBOARD);
        check(done.isEmpty(), "Geometry change settled redraws: " + done);
        p.loop.drain();
        check(done.isEmpty(), "Old completion settled redraws: " + done);
        p.events.clear();
        p.beforeCompletion();
        p.expect("present");
        check(done.isEmpty() && KEYBOARD.equals(p.viewport) && p.presented == p.surface,
                "Redraws must wait for acceptance of the new viewport");
        p.loop.drain();
        settled(done, first, "pending");
        p.host.removed(p.binding, p.surface);
        p.loop.drain();
        settled(done, first, "pending");
    }

    private static void presentException(boolean rebind) {
        Probe p = visible();
        List<String> done = new ArrayList<>();
        p.access = () -> {
            p.events.add("target failure");
            throw new IllegalArgumentException("Surface lost");
        };
        p.host.redraw(p.binding, p.surface, () -> done.add("failed frame"));
        p.beforeCompletion();
        p.expect("target failure");
        check(p.failures.isEmpty(), "Target failure bypassed main completion");
        if (rebind) {
            long next = p.host.bind();
            p.access = () -> {};
            long face = p.host.created(next, p);
            p.host.changed(next, face, SCREEN);
            p.host.resume(next);
            p.loop.drain();
            p.expect("cancel", "endIme", "occlude");
            p.frame();
            check(p.failures.isEmpty() && p.host.acceptsInput(next) && p.presented == face,
                    "Old target failure disabled the new binding");
        } else {
            p.loop.drain();
            check(p.submitted == Status.FATAL && !p.input() && p.failures.size() == 1,
                    "Current target exception did not become a fatal submission");
            p.expect("cancel", "endIme", "occlude");
        }
        settled(done, "failed frame");
    }

    private static void redrawOutcomes() {
        Probe p = new Probe();
        p.ready();
        List<String> done = new ArrayList<>();
        p.host.redraw(p.binding, p.surface, () -> done.add("retry"));
        for (Status status : List.of(Status.RETRY, Status.DEFERRED, Status.NO_WORK)) {
            p.events.clear();
            p.answer = status;
            p.frame();
            p.expect("expose", "step");
            check(done.isEmpty() && !p.input() && p.failures.isEmpty(), "Premature success: " + status);
        }
        p.answer = Status.ACCEPTED;
        p.frame();
        check(done.equals(List.of("retry")) && p.input(), "Redraw not retained until acceptance");
        p.answer = Status.FATAL;
        p.host.redraw(p.binding, p.surface, () -> done.add("fatal"));
        p.beforeCompletion();
        p.host.redraw(p.binding, p.surface, () -> done.add("pending"));
        p.loop.drain();
        check(!p.input() && p.failures.size() == 1, "Fatal did not close input and report");
        settled(done, "retry", "fatal", "pending");
        p.host.destroy(p.binding, false);
        p.loop.drain();
        settled(done, "retry", "fatal", "pending");
    }

    private static void acceptanceRequiresSubmission() {
        Probe p = new Probe();
        p.ready();
        p.skipSubmit = true;
        p.frame();
        check(!p.input(), "Accepted without a synchronous submission opened input");
    }

    private static void idleWakeup() {
        Probe p = visible();
        p.answer = Status.NO_WORK;
        p.waitMs = 51;
        p.host.requestFrame(p.binding);
        p.frame();
        check(p.input() && p.loop.frames.isEmpty(), "Idle window did not wait");
        p.answer = Status.ACCEPTED;
        p.waitMs = -1;
        p.loop.wake(51);
        p.frame();
        p.expect("step", "step", "present");
    }

    private static void hiddenDispatch() {
        Probe p = new Probe();
        p.loop.drain();
        p.expect("occlude", "hidden");
        p.host.resume(p.binding);
        p.host.changed(p.binding, p.surface, new Geometry(0, 0, 2, 0, 0, 0, 0, 0, false, 0));
        p.loop.drain();
        check(!p.input() && p.loop.frames.isEmpty(), "Invalid size activated window");
        List<Long> done = new ArrayList<>();
        p.host.redraw(p.binding, p.surface, () -> done.add(p.surface));
        check(done.equals(List.of(p.surface)), "Undrawable redraw did not settle immediately");
        p.host.changed(p.binding, p.surface, SCREEN);
        p.frame();
        long old = p.generation;
        p.events.clear();
        p.waitMs = 37;
        p.host.pause(p.binding);
        check(!p.input(), "Pause left input open");
        p.loop.drain();
        p.expect("cancel", "endIme", "occlude", "hidden");
        p.events.clear();
        p.waitMs = -1;
        p.loop.wake(37);
        p.expect("hidden");
        check(!p.events.contains("present"), "Hidden wakeup touched surface");
        p.host.resume(p.binding);
        p.frame();
        check(p.input() && p.generation != old, "Resume reused old scheduling generation");
    }

    private static void hiddenRetryWithoutDeadline() {
        Probe p = new Probe();
        p.hiddenAnswer = Status.RETRY;
        p.waitMs = -1;
        p.loop.drain();
        p.expect("occlude", "hidden");
        check(!p.loop.timers.isEmpty() && p.loop.timers.element().delay() > 0,
                "Hidden retry without a deadline needs a delayed wakeup");
        p.events.clear();
        p.hiddenAnswer = Status.NO_WORK;
        p.loop.timers.remove().wake().run();
        p.loop.drain();
        p.expect("hidden");
        check(p.loop.timers.isEmpty() && p.loop.frames.isEmpty() && p.failures.isEmpty(),
                "Hidden idle step without a deadline did not stop");
    }

    private static Probe visibleChild() {
        Probe p = new Probe(true);
        p.ready();
        p.frame();
        p.expect("resize", "viewport", "prepare", "step", "child present");
        check(p.input(), "Child never opened input");
        p.events.clear();
        return p;
    }

    private enum Stop { BEFORE_ACQUIRE, AFTER_ACQUIRE, AFTER_SUBMIT }

    private static void revokeChild(Stop stop, boolean loseDevice) throws Exception {
        Probe p = visibleChild();
        CountDownLatch entered = new CountDownLatch(1);
        CountDownLatch detached = new CountDownLatch(1);
        p.child.draw = current -> {
            if (stop != Stop.BEFORE_ACQUIRE) p.events.add("acquire");
            if (stop == Stop.AFTER_SUBMIT) p.events.add("submit");
            entered.countDown();
            check(await(detached, 5000), "UI waited on private present at " + stop);
            check(!current.getAsBoolean(), "Stale child lease at " + stop);
            if (stop == Stop.BEFORE_ACQUIRE) return Status.RETRY;
            // Acquired images still go through submission and private presentation.
            if (stop == Stop.AFTER_ACQUIRE) p.events.add("submit");
            p.events.add("finish present");
            return loseDevice ? Status.DEVICE_LOST : Status.ACCEPTED;
        };
        List<String> done = new ArrayList<>();
        p.host.redraw(p.binding, p.surface, () -> done.add("old"));
        FutureTask<Void> frame = startFrame(p, entered);
        long next = 0;
        try {
            if (loseDevice) {
                next = p.host.bind();
                long surface = p.host.created(next, p);
                p.host.changed(next, surface, SCREEN);
                p.host.resume(next);
                p.host.redraw(next, surface, () -> done.add("new"));
            } else {
                p.host.removed(p.binding, p.surface);
            }
            check(!p.input() && p.retired.equals(List.of(p.surface))
                    && !p.events.contains("release"), "Detach must precede worker cleanup");
            settled(done, "old");
        } finally {
            detached.countDown();
        }
        frame.get(5, TimeUnit.SECONDS);
        p.loop.drain();
        switch (stop) {
            case BEFORE_ACQUIRE -> p.expect("child present", "retire", "release");
            case AFTER_ACQUIRE -> p.expect("acquire", "retire", "submit", "finish present", "release");
            case AFTER_SUBMIT -> p.expect("acquire", "submit", "retire", "finish present", "release");
        }
        if (loseDevice) {
            check(p.submitted == Status.DEVICE_LOST && p.failures.size() == 1,
                    "Rebinding masked device loss");
            settled(done, "old", "new");
            p.host.pause(next);
            p.host.resume(next);
            p.loop.drain();
            if (!p.loop.frames.isEmpty()) p.frame();
            check(!p.host.acceptsInput(next) && p.presented == 0 && p.failures.size() == 1,
                    "Device loss did not keep the successor closed");
        } else {
            check(p.submitted == Status.RETRY && !p.input() && p.failures.isEmpty(),
                    "Revoked child accepted at " + stop);
            settled(done, "old");
        }
    }

    private static void childLifetime(boolean workerFault) throws Exception {
        Probe p = visibleChild();
        p.host.pause(p.binding);
        p.loop.drain();
        check(!p.input(), "Paused child kept input");
        p.host.resume(p.binding);
        p.beforeCompletion();
        check(!p.input(), "Resume authorized input before repaint");
        p.loop.drain();
        p.expect("occlude", "viewport", "expose", "step", "child present");
        check(p.input() && p.retired.isEmpty() && !p.events.contains("release"),
                "Pause detached the child");
        if (workerFault) {
            p.layout = () -> { throw new IllegalStateException("runtime fault"); };
            p.host.requestFrame(p.binding);
            p.frame();
            check(!p.input() && p.failures.size() == 1, "Worker fault went unreported");
        }
        p.host.destroy(p.binding, false);
        p.host.removed(p.binding, p.surface);
        check(p.retired.equals(List.of(p.surface)) && !p.events.contains("release")
                && !p.events.contains("shutdown"), "Expected synchronous detach only");
        startWorker(p).get(5, TimeUnit.SECONDS);
        p.expect("retire", "release", "shutdown");
        p.loop.drain();
        check(p.events.stream().filter("release"::equals).count() == 1, "Duplicate release");
    }

    private static void busyChild() {
        Probe p = new Probe(true);
        p.ready();
        List<String> done = new ArrayList<>();
        p.host.redraw(p.binding, p.surface, () -> done.add("redraw"));
        p.child.readiness = Readiness.BUSY;
        p.frame();
        p.expect("prepare");
        check(!p.events.contains("step") && !p.input() && done.isEmpty()
                && p.loop.frames.size() == 1, "Busy child consumed work or missed vsync");
        p.events.clear();
        p.child.readiness = Readiness.READY;
        p.beforeCompletion();
        p.expect("prepare", "expose", "step", "child present");
        check(!p.input() && done.isEmpty(), "Busy redraw settled before main completion");
        p.loop.drain();
        check(p.input(), "Ready child did not recover");
        settled(done, "redraw");
    }

    private static void rebuildChild(boolean duringPrepare, boolean redraw) {
        Probe p = visibleChild();
        List<String> done = new ArrayList<>();
        if (duringPrepare) p.child.readiness = Readiness.REBUILD;
        else p.answer = Status.REBUILD;
        if (redraw) p.host.redraw(p.binding, p.surface, () -> done.add("redraw"));
        else p.host.requestFrame(p.binding); // Must force exposure even without a system redraw.
        p.frame();
        p.expect("prepare");
        check(p.events.contains("step") != duringPrepare && !p.input() && p.failures.isEmpty(),
                "Wrong rebuild handling: " + p.events);
        check(done.isEmpty(), "Rebuild consumed the redraw");
        p.events.clear();
        p.child.readiness = Readiness.READY;
        p.answer = Status.ACCEPTED;
        p.beforeCompletion();
        p.expect("prepare", "expose", "step", "child present");
        check(!p.input() && done.isEmpty(), "Rebuild accepted before main completion");
        p.loop.drain();
        check(p.input(), "Rebuilt child did not reopen input");
        if (redraw) settled(done, "redraw");
    }

    private static final Sample DOWN = new Sample(Action.DOWN, 10, 7, 40, 30, -1, 0, 0, 8, 0, 0);
    private static final Sample UP = new Sample(Action.UP, 20, 7, 40, 30, -1, 0, 0, 8, 0, 0);

    private static final class TouchProbe extends Probe implements WindowHost.TouchRuntime {
        final List<Sample> samples = new ArrayList<>();

        public void touch(Sample sample) { samples.add(sample); }

        void press(long id) {
            int previous = samples.size();
            check(host.touch(id, DOWN), "Rejected touch on accepted frame");
            check(samples.size() == previous, "Touch bypassed the runtime queue");
            loop.drain();
            check(samples.size() == previous + 1 && DOWN.equals(samples.get(previous)),
                    "Wrong touch delivery: " + samples);
            events.clear();
        }

        void expectCancelled() {
            loop.drain();
            check(samples.equals(List.of(DOWN)), "Stale touch reached runtime: " + samples);
            check(events.contains("cancel") && failures.isEmpty(), "Missing cancellation: " + events);
        }
    }

    private static void touchAdmission() {
        Probe plain = visible();
        check(!plain.host.touch(plain.binding, DOWN), "Runtime without touch accepted input");
        TouchProbe p = new TouchProbe();
        p.ready();
        p.beforeCompletion();
        check(!p.host.touch(p.binding, DOWN), "Touch admitted before main completion");
        p.loop.drain();
        check(p.samples.isEmpty(), "Rejected touch was queued");
        p.press(p.binding);
        p.host.focus(p.binding, false);
        check(!p.host.touch(p.binding, UP), "Old release survived focus loss");
        p.expectCancelled();
        // A fresh press can give the window focus before another frame is presented.
        p.press(p.binding);
        p.host.focus(p.binding, true);
        check(p.host.touch(p.binding, UP), "Focus gain interrupted the new press");
        p.loop.drain();
        check(p.samples.equals(List.of(DOWN, DOWN, UP)), "Missing fresh gesture: " + p.samples);
    }

    private static void touchQueueOverflow() {
        TouchProbe p = new TouchProbe();
        p.ready();
        p.frame();
        p.press(p.binding);
        for (int i = 0; i < 256; i++) {
            Sample move = new Sample(Action.MOVE, 11 + i, 7, 40 + i, 30, -1, 0, 0, 8, 0, 0);
            check(p.host.touch(p.binding, move), "Queue rejected sample " + (i + 1));
        }
        Sample overflow = new Sample(Action.MOVE, 267, 7, 296, 30, -1, 0, 0, 8, 0, 0);
        check(!p.host.touch(p.binding, overflow), "Queue admitted sample 257");
        p.expectCancelled();
        check(!p.host.touch(p.binding, UP), "Overflow left old stream open");
        p.press(p.binding);
        check(p.host.touch(p.binding, UP), "Queue did not recover after overflow");
        p.loop.drain();
        check(p.samples.equals(List.of(DOWN, DOWN, UP)), "Wrong recovery: " + p.samples);
    }

    private enum Interruption { FOCUS, PAUSE, GEOMETRY, REBIND }

    private static void queuedTouch(Interruption interruption) {
        TouchProbe p = new TouchProbe();
        p.ready();
        p.frame();
        long id = p.binding;
        p.press(id);
        check(p.host.touch(id, UP), "Could not queue release");
        switch (interruption) {
            case FOCUS -> p.host.focus(id, false);
            case PAUSE -> p.host.pause(id);
            case GEOMETRY -> p.host.changed(id, p.surface, KEYBOARD);
            case REBIND -> id = p.host.bind();
        }
        // Regaining focus before the worker runs must not revive the old release.
        if (interruption == Interruption.FOCUS) p.host.focus(id, true);
        else check(!p.host.touch(id, DOWN), "Touch admitted after " + interruption);
        p.expectCancelled();
        if (interruption == Interruption.REBIND) {
            long surface = p.host.created(id, p);
            p.host.changed(id, surface, SCREEN);
        }
        p.host.resume(id);
        p.host.requestFrame(id);
        p.frame();
        if (interruption == Interruption.REBIND) {
            p.host.focus(p.binding, false);
            check(!p.host.touch(p.binding, DOWN), "Old binding accepted touch");
        }
        p.press(id);
    }

    private static void rebuildDuringTouch(boolean queueRelease) {
        TouchProbe p = new TouchProbe();
        p.ready();
        p.frame();
        p.press(p.binding);
        p.answer = Status.REBUILD;
        p.host.requestFrame(p.binding);
        p.loop.tick();
        // The worker observes REBUILD before the main thread gets its completion.
        if (queueRelease) check(p.host.touch(p.binding, UP), "Release was not queued");
        p.loop.drain();
        check(!p.host.touch(p.binding, UP), "Rebuild admitted touch");
        p.expectCancelled();
        check(p.events.stream().filter("cancel"::equals).count() == 1,
                "Rebuild cancelled touch more than once: " + p.events);
        p.answer = Status.ACCEPTED;
        p.frame();
        p.press(p.binding);
    }

    private static final Model EMPTY = new Model(7, "", 0, 0, -1, -1);
    private static final Model FIRST = new Model(7, "a", 1, 1, -1, -1);
    private static final Model SECOND = new Model(7, "ab", 2, 2, -1, -1);

    private static class EditorProbe extends Probe implements WindowHost.EditorRuntime {
        final ImeState state = new ImeState();
        final Queue<Update> updates = new ArrayDeque<>();
        int disconnects;
        Edit batch;

        EditorProbe() { this(false); }

        EditorProbe(boolean childTarget) {
            super(childTarget);
            state.observe(EMPTY, false, null);
            attach(binding);
            ready();
            frame();
            check(input(), "Editor window did not open touch input");
            events.clear();
        }

        public void touch(Sample sample) { throw new AssertionError("Unexpected touch"); }
        Geometry insets;
        public void imeInsets(Geometry snapshot) { insets = snapshot; }
        public ImeState ime() { return state; }
        public void edit(Edit edit) {
            events.add("edit" + edit.seq());
            state.edit(edit, model -> model);
        }

        void attach(long id) {
            host.editor(id, new WindowHost.Editor() {
                public void update(Update update) { updates.add(update); }
                public void beforeTouch() {
                    if (batch != null) host.edit(id, batch);
                    batch = null;
                }
                public void disconnect() {
                    disconnects++;
                    beforeTouch();
                }
            });
        }

        long expectUpdate(long seq, Model model) {
            check(updates.size() == 1, "Expected one editor update, got " + updates.size());
            Update update = updates.remove();
            check(update.seq() == seq && model.equals(update.model()), "Wrong editor snapshot");
            return update.epoch();
        }
    }

    private static void editorInsets() {
        EditorProbe p = new EditorProbe();
        long epoch = p.expectUpdate(0, EMPTY);
        Geometry floating = new Geometry(800, 600, 2, 0, 0, 24, 0, 12, true, 0);
        check(floating.contentBottomInset() == 12 && KEYBOARD.contentBottomInset() == 250,
                "Navigation and IME insets must not stack");
        long generation = p.generation;
        p.host.changed(p.binding, p.surface, floating);
        p.loop.drain();
        check(floating.equals(p.insets) && p.input(), "Lost visible IME with zero bottom inset");
        check(p.loop.frames.isEmpty() && p.events.isEmpty(), "Floating IME forced layout or cancel");
        p.host.requestFrame(p.binding);
        p.frame();
        check(p.generation == generation && p.viewport.equals(SCREEN), "Floating IME resized the scene");
        p.host.changed(p.binding, p.surface, KEYBOARD);
        check(!p.input() && !p.host.touch(p.binding, DOWN), "Insets kept stale touch targets");
        p.host.edit(p.binding, new Edit(epoch, 1, EMPTY, FIRST));
        p.loop.drain();
        check(!p.input() && p.expectUpdate(1, FIRST) == epoch, "Resize blocked editing");
        p.frame();
        check(p.input() && p.disconnects == 0 && p.updates.isEmpty()
                && !p.events.contains("endIme"), "Insets restarted the editor");
    }

    private static void editorInterruption(Interruption interruption) {
        EditorProbe p = new EditorProbe();
        long id = p.binding;
        long epoch = p.expectUpdate(0, EMPTY);
        p.host.edit(id, new Edit(epoch, 1, EMPTY, FIRST));
        // Leave the first acknowledgement on the main queue until after reconnection.
        while (!p.loop.runtime.isEmpty()) p.loop.runtime.remove().run();
        check(!p.loop.main.isEmpty(), "Missing pending editor callback");
        p.batch = new Edit(epoch, 2, FIRST, SECOND);
        switch (interruption) {
            case FOCUS -> p.host.focus(id, false);
            case PAUSE -> p.host.pause(id);
            case REBIND -> id = p.host.bind();
            case GEOMETRY -> throw new AssertionError("Insets must keep the editor");
        }
        check(p.disconnects == 1, "Missing disconnect on " + interruption);
        p.host.edit(p.binding, new Edit(epoch, 3, SECOND, EMPTY));
        if (interruption == Interruption.REBIND) {
            p.attach(id);
            long surface = p.host.created(id, p);
            p.host.changed(id, surface, SCREEN);
        }
        if (interruption == Interruption.FOCUS) p.host.focus(id, true);
        else p.host.resume(id);
        p.loop.drain();
        List<String> edits = p.events.stream()
                .filter(event -> event.startsWith("edit") || event.equals("endIme")).toList();
        check(edits.equals(List.of("edit1", "edit2", "endIme")),
                "Wrong edit order on " + interruption + ": " + edits);
        long next = p.expectUpdate(0, SECOND);
        check(next != epoch, "Restored editor reused the old epoch");
        Edit resumed = new Edit(next, 1, SECOND, EMPTY);
        if (interruption == Interruption.REBIND) p.host.edit(p.binding, resumed);
        p.host.edit(id, resumed);
        p.loop.drain();
        check(p.expectUpdate(1, EMPTY) == next && p.failures.isEmpty(),
                "Restored editor could not edit after " + interruption);
    }

    private static final long BUTTON = 0x1_0000_0007L, FIELD = 0x2_0000_0008L;
    private static final AxSnapshot TREE = new AxSnapshot(37, 9, -1, List.of(
            new AxSnapshot.Node(BUTTON, -1, 2, 0, 0, 10, 10, "", "", 0, 0, 5),
            new AxSnapshot.Node(FIELD, -1, 3, 0, 10, 10, 10, "", "", 0, 0, 9)));

    private static final class AxProbe extends EditorProbe implements WindowHost.AxRuntime,
            WindowHost.AxClient {
        Consumer<AxSnapshot> receiver;
        Geometry published;
        int publications, clears, actions;

        AxProbe() { this(false); }

        AxProbe(boolean childTarget) {
            super(childTarget);
            host.accessibility(binding, this);
            check(receiver == null, "AX subscribed outside the worker queue");
            layout = () -> {
                check(receiver != null, "Missing AX receiver");
                receiver.accept(TREE);
            };
        }

        public void accessibility(Consumer<AxSnapshot> next) { receiver = next; }
        public void update(AxSnapshot snapshot, Geometry geometry) {
            check(TREE.equals(snapshot), "Wrong AX snapshot");
            publications++;
            published = geometry;
        }
        public void clear() {
            clears++;
            published = null;
        }
        final Queue<Long> clicked = new ArrayDeque<>();
        boolean apply = true;

        public void clicked(long packedId) { clicked.add(packedId); }

        public boolean axAction(int revision, long packedId, WindowHost.AxCommand command) {
            int kind = command.kind();
            check(revision == TREE.rev() && packedId == (command.scroll() ? 0 : kind == 1 ? BUTTON : FIELD),
                    "AX action lost its revision or packed ID");
            actions++;
            events.add("ax" + kind);
            return apply;
        }
        boolean press(long id) { return host.axAction(id, TREE.rev(), BUTTON, 1); }
    }

    private static void axPublication() {
        AxProbe p = new AxProbe();
        p.host.changed(p.binding, p.surface, KEYBOARD);
        p.beforeCompletion();
        check(p.publications == 0, "AX published outside the main queue");
        p.loop.main.remove().run();
        check(KEYBOARD.equals(p.published) && !p.input() && !p.press(p.binding),
                "First AX tree lost or actionable before frame completion");
        p.loop.drain();
        check(p.input() && p.publications == 1, "AX completion changed the first tree");

        var receiver = p.receiver;
        int clears = p.clears;
        p.host.focus(p.binding, false);
        p.frame();
        check(receiver == p.receiver && p.publications == 2 && p.clears == clears,
                "Focus loss interrupted AX publication");
        check(!p.host.axAction(p.binding, TREE.rev(), FIELD, 3)
                && !p.host.axAction(p.binding, TREE.rev(), FIELD, 2),
                "Disconnected editor accepted an AX keyboard or focus request");
        p.host.focus(p.binding, true);
        check(p.host.axAction(p.binding, TREE.rev(), FIELD, 3), "Editor did not reconnect");
        p.loop.drain();
        check(p.clicked.size() == 1 && p.clicked.remove() == FIELD, "Reconnected click lost");
        p.host.pause(p.binding);
        check(p.published == null && p.clears == clears + 1 && !p.press(p.binding),
                "Hidden window retained AX targets");
        p.loop.drain();
        check(p.receiver == null, "Hidden window retained AX subscription");
        p.host.resume(p.binding);
        p.frame();
        check(p.publications == 3 && KEYBOARD.equals(p.published), "Resume lost AX");
    }

    private enum AxChange { GEOMETRY, DISABLE, REBIND }

    private static void staleAx(AxChange change) {
        AxProbe p = new AxProbe();
        long id = p.binding;
        p.frame();
        p.host.requestFrame(id);
        p.beforeCompletion();
        check(p.press(id), "AX action was not queued");
        // Leave a publication on main and an action on the worker across the change.
        switch (change) {
            case GEOMETRY -> p.host.changed(id, p.surface, KEYBOARD);
            case DISABLE -> {
                p.host.accessibility(id, null);
                check(p.published == null && !p.press(id), "Disabled AX still active");
                p.host.accessibility(id, p);
            }
            case REBIND -> {
                id = p.host.bind();
                check(p.published == null, "Rebind retained AX targets");
                p.host.accessibility(id, p);
                p.host.changed(id, p.host.created(id, p), SCREEN);
                p.host.resume(id);
                p.host.accessibility(p.binding, null);
            }
        }
        p.loop.drain();
        check(p.publications == 1 && p.actions == 0 && p.clicked.isEmpty(), "Stale AX work survived " + change);
        p.frame();
        Geometry expected = change == AxChange.GEOMETRY ? KEYBOARD : SCREEN;
        check(p.publications == 2 && expected.equals(p.published), "Missing tree after " + change);
        if (change == AxChange.REBIND) check(!p.press(p.binding), "Old binding queued AX");
        check(p.press(id), "Current AX action rejected after " + change);
        p.loop.drain();
        check(p.actions == 1 && p.failures.isEmpty(), "AX did not recover after " + change);
    }

    private static void axActions() {
        AxProbe p = new AxProbe();
        p.frame();
        long id = p.binding;
        p.batch = new Edit(p.expectUpdate(0, EMPTY), 1, EMPTY, FIRST);
        check(!p.host.axAction(id, 0, BUTTON, 1) && !p.host.axAction(id, TREE.rev(), 0, 1)
                && !p.host.axAction(id, TREE.rev(), FIELD, 4) && p.batch != null,
                "Invalid AX action queued or flushed the editor");
        check(p.press(id) && p.host.axAction(id, TREE.rev(), FIELD, 2)
                && p.host.axAction(id, TREE.rev(), FIELD, 3), "Valid AX action rejected");
        check(p.actions == 0 && p.batch == null, "AX bypassed the worker or left an open batch");
        p.loop.drain();
        p.expect("edit1", "ax1", "ax2", "ax3");
        check(p.clicked.size() == 2 && p.clicked.remove() == BUTTON && p.clicked.remove() == FIELD,
                "Expected one confirmation per click, none for focus");
        check(p.actions == 3 && p.disconnects == 0, "AX duplicated an action or detached IME");
        p.expectUpdate(1, FIRST);
        p.apply = false;
        check(p.press(id), "Failed to queue rejected action");
        p.loop.drain();
        check(p.clicked.isEmpty(), "Refused action emitted click");
    }

    private static void editsAndPages() {
        AxProbe p = new AxProbe();
        p.frame();
        long id = p.binding;
        int rev = TREE.rev();
        check(!p.host.axAction(id, rev, FIELD, new WindowHost.AxCommand(4, "\ud800", 0, 0))
                && !p.host.axAction(id, rev, FIELD, new WindowHost.AxCommand(5, null, 2, 1))
                && !p.host.axAction(id, rev, FIELD, 6), "Invalid AX payload");
        check(p.host.axAction(id, rev, FIELD, new WindowHost.AxCommand(4, "今日", 0, 0))
                && p.host.axAction(id, rev, FIELD, new WindowHost.AxCommand(5, null, 1, 2)),
                "Valid AX edits refused");
        p.loop.drain();
        p.expect("ax4", "ax5");
        p.host.focus(id, false);
        p.loop.drain();
        check(p.host.axAction(id, rev, 0, 6) && p.host.axAction(id, rev, 0, 7),
                "Scrolling depends on IME");
        p.loop.drain();
        check(p.actions == 4 && p.clicked.isEmpty(), "Scroll or edit reported a click");
    }

    private static void floatingDuringAx() {
        AxProbe p = new AxProbe(true);
        p.frame();
        long generation = p.generation;
        var receiver = p.receiver;
        Geometry floating = new Geometry(800, 600, 2, 0, 0, 24, 0, 12, true, 0);
        check(p.host.axAction(p.binding, TREE.rev(), FIELD, 3), "Click not queued");
        p.host.changed(p.binding, p.surface, floating);
        p.frame();
        check(p.actions == 1 && p.clicked.remove() == FIELD && p.published.equals(floating)
                && p.receiver == receiver && p.generation == generation, "IME lost queued AX input");
        p.host.changed(p.binding, p.surface, SCREEN);
        p.loop.drain();
        check(p.input() && p.receiver == receiver && p.disconnects == 0
                && !p.events.contains("cancel"), "Floating keyboard dismissal invalidated input");
        p.host.changed(p.binding, p.surface, KEYBOARD);
        check(!p.input(), "Docking retained stale hit targets");
        p.frame();
        check(p.input() && p.generation != generation && p.disconnects == 0, "Docking lost IME");
    }

    private static void lateTransformDuringAx() {
        AxProbe p = new AxProbe(true);
        p.frame();
        long generation = p.generation;
        p.events.clear();
        p.child.readiness = Readiness.REPAINT;
        p.host.requestFrame(p.binding);
        p.loop.tick();
        check(p.host.axAction(p.binding, TREE.rev(), FIELD, 2), "Focus not queued");
        p.loop.drain();
        check(p.actions == 1 && p.input() && p.generation == generation
                && !p.events.contains("cancel"), "Transform-only repaint dropped editor focus");
        p.expect("prepare", "expose", "step", "child present", "ax2");
        p.child.readiness = Readiness.READY;
        check(p.host.axAction(p.binding, TREE.rev(), FIELD, 3), "Keyboard click not queued");
        p.loop.drain();
        check(p.actions == 2 && p.clicked.remove() == FIELD, "Missing field click");
    }

    private static void rebuildDuringAx() {
        AxProbe p = new AxProbe();
        p.frame();
        p.answer = Status.REBUILD;
        p.host.requestFrame(p.binding);
        p.loop.tick();
        check(p.press(p.binding), "AX action not queued behind pending frame");
        p.loop.drain();
        check(p.actions == 0 && !p.press(p.binding), "Rebuild admitted AX action");
        p.answer = Status.ACCEPTED;
        p.frame();
        check(p.press(p.binding), "Rebuild permanently blocked AX");
        p.loop.drain();
        check(p.actions == 1, "AX action lost after rebuild");
    }

    public static void main(String[] args) throws Exception {
        axPublication();
        for (AxChange change : AxChange.values()) staleAx(change);
        axActions();
        editsAndPages();
        floatingDuringAx();
        lateTransformDuringAx();
        rebuildDuringAx();
        touchAdmission();
        touchQueueOverflow();
        for (Interruption interruption : Interruption.values()) queuedTouch(interruption);
        rebuildDuringTouch(false);
        rebuildDuringTouch(true);
        removeDuringLayout();
        removeDuringAccess();
        keyboardGeometry();
        editorInsets();
        editorInterruption(Interruption.FOCUS);
        editorInterruption(Interruption.PAUSE);
        editorInterruption(Interruption.REBIND);
        replaceSurface();
        activityHandoff();
        redrawBuckets();
        redrawAcrossGeometry(false);
        redrawAcrossGeometry(true);
        presentException(true);
        presentException(false);
        redrawOutcomes();
        acceptanceRequiresSubmission();
        idleWakeup();
        hiddenDispatch();
        hiddenRetryWithoutDeadline();
        for (Stop stop : Stop.values()) revokeChild(stop, false);
        revokeChild(Stop.AFTER_SUBMIT, true);
        childLifetime(false);
        childLifetime(true);
        busyChild();
        rebuildChild(true, false);
        rebuildChild(false, false);
        rebuildChild(false, true);
        System.out.println("WindowHostTest passed");
    }
}
