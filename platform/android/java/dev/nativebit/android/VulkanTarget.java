package dev.nativebit.android;

import android.os.SystemClock;
import android.util.Log;
import android.view.Surface;
import android.view.SurfaceControl;

import dev.nativebit.android.WindowHost.Geometry;
import dev.nativebit.android.WindowHost.Readiness;
import dev.nativebit.android.WindowHost.Status;

import java.util.function.BooleanSupplier;

/** One private compositor layer per SurfaceView face. Native state is worker-only. */
public final class VulkanTarget implements WindowHost.ChildTarget {
    private static final String TAG = "NativeBitVk";
    private static final int OK = 0, BUSY = 1, REBUILD = 2, SURFACE_LOST = 3, DEVICE_LOST = 4;
    static { System.loadLibrary("nativebit_vk"); }

    private SurfaceControl parent;
    private SurfaceControl child;
    private Surface surface;
    private int width, height;
    private long renderer;
    private static final int SUBOPTIMAL = 6, REPAINT = 7;
    private boolean recovered, recheck, suboptimal;
    private long stalledSince;
    private long previousPoll;

    private final Runnable afterUpload;

    public VulkanTarget(SurfaceControl parent) { this(parent, null); }

    public VulkanTarget(SurfaceControl parent, Runnable afterUpload) {
        this.parent = parent;
        this.afterUpload = afterUpload;
    }

    public void resize(Geometry g) {
        if (width == g.width() && height == g.height()) return;
        if (child == null) {
            child = new SurfaceControl.Builder().setName("NativeBit Vulkan").setParent(parent)
                    .setBufferSize(g.width(), g.height()).setOpaque(true).build();
            parent = null;
            surface = new Surface(child);
            try (var tx = new SurfaceControl.Transaction()) {
                tx.setLayer(child, 1).setVisibility(child, true).apply();
            }
        } else {
            try (var tx = new SurfaceControl.Transaction()) {
                tx.setBufferSize(child, g.width(), g.height()).apply();
            }
        }
        width = g.width();
        height = g.height();
    }

    public void retire(long id) {
        long start = SystemClock.elapsedRealtimeNanos();
        parent = null;
        if (child != null) {
            try (var tx = new SurfaceControl.Transaction()) {
                tx.setVisibility(child, false).reparent(child, null).apply();
            }
        }
        Log.i(TAG, "detach=" + id + " us=" + (SystemClock.elapsedRealtimeNanos() - start) / 1000);
    }

    public void release() {
        int status = renderer == 0 ? OK : destroy(renderer);
        if (surface != null) surface.release();
        if (child != null) child.release();
        Log.i(TAG, "released");
        if (status == DEVICE_LOST) throw new IllegalStateException("Vulkan device lost");
        if (status != OK) throw new IllegalStateException("Vulkan retirement failed");
    }

    private int recover(int code) {
        if (code != SURFACE_LOST || recovered) return code;
        recovered = true;
        int status = destroy(renderer);
        renderer = 0;
        return status == OK ? REBUILD : DEVICE_LOST;
    }

    public Readiness prepare(Geometry g) {
        if (renderer == 0) {
            long handle = create(surface);
            if (handle == -1) throw new IllegalStateException("Vulkan device lost");
            renderer = handle;
        }
        if (renderer == 0) return Readiness.FATAL;
        long now = SystemClock.elapsedRealtime();
        // Count consecutive attempts only. A paused or idle window has no GPU deadline.
        if (now - previousPoll > 1000) stalledSince = 0;
        previousPoll = now;
        if (stalledSince != 0 && now - stalledSince >= 10_000)
            throw new IllegalStateException("Vulkan stalled");
        int code = recover(poll(renderer, g.width(), g.height(), g.rotation()));
        if (code == BUSY || code == REBUILD || code == SURFACE_LOST) stalled();
        return switch (code) {
            case OK -> Readiness.READY;
            case REPAINT -> Readiness.REPAINT;
            case BUSY -> Readiness.BUSY;
            case REBUILD -> Readiness.REBUILD;
            case DEVICE_LOST -> throw new IllegalStateException("Vulkan device lost");
            default -> Readiness.FATAL;
        };
    }

    private void stalled() {
        if (stalledSince == 0) stalledSince = SystemClock.elapsedRealtime();
    }

    public boolean needsRecheck() { return recheck; }

    public Status present(long id, Geometry g, long packet, BooleanSupplier current) {
        if (!current.getAsBoolean()) return Status.RETRY;
        int code = packet == -1 ? recover(upload(renderer)) : OK;
        if (code == OK) {
            if (packet == -1 && afterUpload != null) afterUpload.run();
            // Pipeline creation and atlas writes can outlive the current lease.
            if (!current.getAsBoolean()) {
                Log.i(TAG, "revoked before acquire");
                return Status.RETRY;
            }
            code = recover(draw(renderer, packet));
        }
        if (code == BUSY || code == REBUILD || code == SURFACE_LOST) stalled();
        recheck = code == SUBOPTIMAL && !suboptimal;
        suboptimal = code == SUBOPTIMAL;
        return switch (code) {
            case OK, SUBOPTIMAL -> {
                recovered = false;
                stalledSince = 0;
                yield Status.ACCEPTED;
            }
            case BUSY -> Status.DEFERRED;
            case REBUILD -> Status.REBUILD;
            case DEVICE_LOST -> Status.DEVICE_LOST;
            default -> Status.FATAL;
        };
    }

    private static native long create(Surface surface);
    private static native int poll(long renderer, int width, int height, int rotation);
    private static native int upload(long renderer);
    private static native int draw(long renderer, long packet);
    private static native int destroy(long renderer);
}
