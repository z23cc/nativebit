// JNI front end for `dev.nativebit.androidspike.SpikeActivity` (P4.5 Android spike).

#include "nb_android_spike.h"
#include "nb_android_vk.h"

#include <android/log.h>
#include <android/native_window_jni.h>
#include <chrono>
#include <jni.h>

namespace {

constexpr const char *kTag = "NativeBitSpike";
constexpr size_t kSummaryCap = 4096;

} // namespace

extern "C" JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
  (void)vm;
  (void)reserved;
  return JNI_VERSION_1_6;
}

// Runs the native self-test once per process (cached afterwards). Returns 0 on success.
extern "C" JNIEXPORT jint JNICALL
Java_dev_nativebit_androidspike_SpikeActivity_nativeSelfTest(JNIEnv *env, jclass clazz) {
  (void)env;
  (void)clazz;
  char summary[kSummaryCap];
  // The CLI only requires offscreen Vulkan. Enable WSI before this process' first self-test.
  nb_android::vk_ready(true);
  const int32_t code = nb_android_spike_selftest(summary, sizeof(summary));
  __android_log_print(code == 0 ? ANDROID_LOG_INFO : ANDROID_LOG_ERROR, kTag,
                      "native selftest code=%d %s", code, summary);
  return code;
}

extern "C" JNIEXPORT jstring JNICALL
Java_dev_nativebit_androidspike_SpikeActivity_nativeSummary(JNIEnv *env, jclass clazz) {
  (void)clazz;
  char summary[kSummaryCap];
  nb_android_spike_selftest(summary, sizeof(summary));
  return env->NewStringUTF(summary);
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_nativebit_androidspike_SpikeActivity_nativePresent(JNIEnv *env, jclass, jobject surface,
                                                          jint width, jint height,
                                                          jint generation, jlongArray handle,
                                                          jobjectArray evidence) {
  ANativeWindow *window = ANativeWindow_fromSurface(env, surface);
  if (window == nullptr) {
    env->SetObjectArrayElement(evidence, 0, env->NewStringUTF("error=no_native_window"));
    return 0;
  }
  const auto now = std::chrono::steady_clock::now().time_since_epoch();
  const auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(now).count();
  uint32_t presented = 0;
  std::string line;
  auto *target = nb_android::vk_present_workbench(
      window, static_cast<uint32_t>(width), static_cast<uint32_t>(height),
      static_cast<uint32_t>(generation), static_cast<uint64_t>(ns), presented, line);
  ANativeWindow_release(window);
  env->SetObjectArrayElement(evidence, 0, env->NewStringUTF(line.c_str()));
  if (!target) {
    __android_log_print(ANDROID_LOG_ERROR, kTag, "window %dx%d failed: %s", width, height,
                        nb_android::vk_error().c_str());
    return 0;
  }
  const jlong value = reinterpret_cast<jlong>(target);
  env->SetLongArrayRegion(handle, 0, 1, &value);
  return static_cast<jint>(presented);
}

extern "C" JNIEXPORT void JNICALL
Java_dev_nativebit_androidspike_SpikeActivity_nativeRelease(JNIEnv *, jclass, jlong handle) {
  nb_android::vk_release_window(reinterpret_cast<nb_android::WindowBurst *>(handle));
}
