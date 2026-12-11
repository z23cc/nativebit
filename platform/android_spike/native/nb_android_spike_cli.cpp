// Native CLI front end (`adb push` to /data/local/tmp): prints exactly one
// `ANDROID_VULKAN_CLI_OK ...` or `ANDROID_VULKAN_CLI_FAIL ...` line.

#include "nb_android_spike.h"

#include <cstdio>

int main() {
  char summary[4096];
  const int32_t code = nb_android_spike_selftest(summary, sizeof(summary));
  std::printf("%s %s\n", code == 0 ? "ANDROID_VULKAN_CLI_OK" : "ANDROID_VULKAN_CLI_FAIL",
              summary);
  return code == 0 ? 0 : 1;
}
