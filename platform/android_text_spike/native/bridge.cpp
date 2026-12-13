#include <android/bitmap.h>
#include <jni.h>

#include <cstddef>
#include <cstdint>
#include <cstring>

namespace {
constexpr size_t kLineRecordBytes = 32;
constexpr jsize kPixelStats = 5;

uint8_t* direct_bytes(JNIEnv* env, jobject buffer, size_t needed) {
  const jlong capacity = env->GetDirectBufferCapacity(buffer);
  if (capacity < 0 || static_cast<uint64_t>(capacity) < needed) {
    return nullptr;
  }
  return static_cast<uint8_t*>(env->GetDirectBufferAddress(buffer));
}
}

extern "C" JNIEXPORT jlong JNICALL
Java_dev_nativebit_textspike_NativeBench_lineMetrics(
    JNIEnv* env, jclass, jobject records, jint first, jint count) {
  if (first < 0 || count <= 0) {
    return -1;
  }
  const size_t begin = static_cast<size_t>(first) * kLineRecordBytes;
  const size_t end = begin + static_cast<size_t>(count) * kLineRecordBytes;
  const uint8_t* bytes = direct_bytes(env, records, end);
  if (bytes == nullptr) {
    return -1;
  }
  jlong sum = 0;
  for (size_t pos = begin; pos < end; pos += sizeof(uint32_t)) {
    uint32_t word;
    std::memcpy(&word, bytes + pos, sizeof(word));
    sum += word;
  }
  return sum;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_dev_nativebit_textspike_NativeBench_stagePixels(
    JNIEnv* env, jclass, jobject bitmap, jobject stage, jint first_row, jint end_row) {
  AndroidBitmapInfo info{};
  if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS
      || first_row < 0 || end_row < first_row || static_cast<uint32_t>(end_row) > info.height) {
    return JNI_FALSE;
  }
  const bool gray = info.format == ANDROID_BITMAP_FORMAT_A_8;
  if (!gray && info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) {
    return JNI_FALSE;
  }
  const size_t row_bytes = static_cast<size_t>(info.width) * (gray ? 1 : 4);
  uint8_t* dst = direct_bytes(env, stage, row_bytes * end_row);
  void* pixels = nullptr;
  if (dst == nullptr || info.stride < row_bytes
      || AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) {
    return JNI_FALSE;
  }
  for (size_t y = first_row; y < static_cast<size_t>(end_row); ++y) {
    const auto* src = static_cast<const uint8_t*>(pixels) + y * info.stride;
    auto* row = dst + y * row_bytes;
    if (gray) {
      std::memcpy(row, src, row_bytes);
      continue;
    }
    for (size_t x = 0; x < row_bytes; x += 4) {
      row[x] = src[x + 2];
      row[x + 1] = src[x + 1];
      row[x + 2] = src[x];
      row[x + 3] = src[x + 3];
    }
  }
  return AndroidBitmap_unlockPixels(env, bitmap) == ANDROID_BITMAP_RESULT_SUCCESS;
}

// Segment record, 8 native-order int32: kind (0 tintable R8, 1 color BGRA8), UTF-16 start/end,
// ink rect x0/y0/x1/y1 in bitmap pixels and the byte offset of its packed rows in the stage.
extern "C" JNIEXPORT jlong JNICALL
Java_dev_nativebit_textspike_NativeBench_stageRects(
    JNIEnv* env, jclass, jobject bitmap, jobject records, jint first, jint count, jobject stage) {
  AndroidBitmapInfo info{};
  if (first < 0 || count <= 0
      || AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) {
    return -1;
  }
  const bool gray = info.format == ANDROID_BITMAP_FORMAT_A_8;
  if (!gray && info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) {
    return -1;
  }
  const int32_t kind = gray ? 0 : 1;
  const size_t channels = gray ? 1 : 4;
  const size_t begin = static_cast<size_t>(first) * kLineRecordBytes;
  const uint8_t* bytes = direct_bytes(env, records, begin + static_cast<size_t>(count) * kLineRecordBytes);
  const jlong capacity = env->GetDirectBufferCapacity(stage);
  auto* dst = static_cast<uint8_t*>(env->GetDirectBufferAddress(stage));
  if (bytes == nullptr || dst == nullptr || capacity < 0) {
    return -1;
  }
  int32_t fields[8];
  for (jint i = 0; i < count; ++i) {
    std::memcpy(fields, bytes + begin + i * kLineRecordBytes, sizeof(fields));
    const auto [record_kind, start, end, x0, y0, x1, y1, offset] = fields;
    if (record_kind != kind || start < 0 || end <= start || x0 < 0 || y0 < 0 || x1 <= x0 || y1 <= y0
        || static_cast<uint32_t>(x1) > info.width || static_cast<uint32_t>(y1) > info.height || offset < 0
        || static_cast<uint64_t>(offset) + static_cast<uint64_t>(x1 - x0) * (y1 - y0) * channels
            > static_cast<uint64_t>(capacity)) {
      return -1;
    }
  }
  void* pixels = nullptr;
  if (info.stride < info.width * channels
      || AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) {
    return -1;
  }
  jlong staged = 0;
  for (jint i = 0; i < count; ++i) {
    std::memcpy(fields, bytes + begin + i * kLineRecordBytes, sizeof(fields));
    const auto [record_kind, start, end, x0, y0, x1, y1, offset] = fields;
    const size_t row_bytes = static_cast<size_t>(x1 - x0) * channels;
    uint8_t* out = dst + offset;
    for (int32_t y = y0; y < y1; ++y, out += row_bytes) {
      const auto* src = static_cast<const uint8_t*>(pixels) + y * info.stride + x0 * channels;
      if (gray) {
        std::memcpy(out, src, row_bytes);
        continue;
      }
      for (size_t x = 0; x < row_bytes; x += 4) {
        out[x] = src[x + 2];
        out[x + 1] = src[x + 1];
        out[x + 2] = src[x];
        out[x + 3] = src[x + 3];
      }
    }
    staged += static_cast<jlong>(row_bytes) * (y1 - y0);
  }
  return AndroidBitmap_unlockPixels(env, bitmap) == ANDROID_BITMAP_RESULT_SUCCESS ? staged : -1;
}

extern "C" JNIEXPORT void JNICALL
Java_dev_nativebit_textspike_NativeBench_inspectPixels(
    JNIEnv* env, jclass, jobject stage, jint width, jint height, jint channels, jlongArray out) {
  if (width <= 0 || height <= 0 || (channels != 1 && channels != 4)
      || env->GetArrayLength(out) < kPixelStats) {
    return;
  }
  const size_t end = static_cast<size_t>(width) * height * channels;
  const uint8_t* bytes = direct_bytes(env, stage, end);
  if (bytes == nullptr) {
    return;
  }
  jlong stats[kPixelStats]{};
  uint64_t hash = 14695981039346656037ULL;
  for (size_t pos = 0; pos < end; pos += channels) {
    const uint8_t alpha = bytes[pos + channels - 1];
    stats[0] += alpha != 0;
    if (channels == 4) {
      const uint8_t b = bytes[pos];
      const uint8_t g = bytes[pos + 1];
      const uint8_t r = bytes[pos + 2];
      stats[1] += alpha != 0 && (r != g || g != b);
      stats[2] += alpha == 0 && (b != 0 || g != 0 || r != 0);
      stats[3] += b > alpha || g > alpha || r > alpha;
    }
    for (int i = 0; i < channels; ++i) {
      hash = (hash ^ bytes[pos + i]) * 1099511628211ULL;
    }
  }
  std::memcpy(&stats[4], &hash, sizeof(hash));
  env->SetLongArrayRegion(out, 0, kPixelStats, stats);
}
