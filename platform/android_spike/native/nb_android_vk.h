#ifndef NATIVEBIT_ANDROID_VK_H
#define NATIVEBIT_ANDROID_VK_H

// Internal C++ surface of the thin Vulkan 1.1 NBFP v1 renderer (nb_android_vk.cpp).

#include "../../common/nb_wire.h"

#include <cstdint>
#include <string>
#include <vector>

struct ANativeWindow;

namespace nb_android {

struct VkDeviceInfo {
  std::string gpu_name;
  uint32_t api_version = 0;
  uint32_t driver_version = 0;
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  const char *device_type = "unknown";
  const char *color_format = "none";
  uint32_t instance_version = 0;
};

struct RenderStats {
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t cmds = 0;
  uint32_t quads = 0;
  uint32_t quads_drawn = 0;
  uint32_t shapes_skipped = 0;
  uint32_t max_clip_depth = 0;
  uint64_t gpu_ns = 0; // record + submit + fence wait + readback copy
};

// Creates the process-wide Vulkan 1.1 context on first use. Returns false (with error()) when no
// Vulkan 1.1 loader/device is usable.
bool vk_ready(bool enable_window = false);
// A burst owns one swapchain, two real WorkbenchApp packets and no CPU readback buffer.
// Keep it connected until the corresponding SurfaceView generation retires.
struct WindowBurst;
WindowBurst *vk_present_workbench(ANativeWindow *window, uint32_t width, uint32_t height,
                                  uint64_t now_ns, uint32_t &presented);
void vk_release_window(WindowBurst *target);
const VkDeviceInfo &vk_device_info();
const std::string &vk_error();
// Stats of the most recent Accepted render.
RenderStats vk_last_stats();

// Validates and renders one NBFP v1 packet into top-down sRGB RGBA8 or the active window. With skip_shapes,
// DrawShape commands are validated, counted and skipped; otherwise they make the packet
// NB_SUBMIT_UNSUPPORTED_FEATURE. Returns an NB_SUBMIT_* code.
int32_t vk_render_packet(const uint8_t *bytes, int32_t len, bool skip_shapes,
                         std::vector<uint8_t> &rgba, RenderStats &stats);

} // namespace nb_android

#endif // NATIVEBIT_ANDROID_VK_H
