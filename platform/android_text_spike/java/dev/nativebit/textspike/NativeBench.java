package dev.nativebit.textspike;

import android.graphics.Bitmap;
import java.nio.ByteBuffer;

final class NativeBench {
    static {
        System.loadLibrary("nb_text_spike");
    }

    static native long lineMetrics(ByteBuffer records, int firstRecord, int count);
    static native boolean stagePixels(Bitmap bitmap, ByteBuffer stage, int firstRow, int endRow);
    static native void inspectPixels(ByteBuffer stage, int width, int height, int channels, long[] stats);
    static native long stageRects(Bitmap bitmap, ByteBuffer records, int firstRecord, int count, ByteBuffer stage);
    static native byte[] systemFonts(int api);
    static native byte[] fontTables(String path, int collectionIndex, int glyphId);

    private NativeBench() {}
}
