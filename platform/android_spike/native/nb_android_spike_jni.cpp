// JNI front end for `dev.nativebit.androidspike.SpikeActivity` (P4.5 Android spike).

#include "nb_android_spike.h"

#include <android/log.h>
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
