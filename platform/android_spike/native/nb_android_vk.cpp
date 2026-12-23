// Thin Vulkan 1.1 NBFP v1 renderer for the P4.5 Android spike
// (`docs/phase4-spec.md` §4.3). Loads libvulkan.so at run time and resolves every entry point
// through vkGetInstanceProcAddr / vkGetDeviceProcAddr; shaders are SPIR-V compiled at build time
// by NDK glslc. Mirrors the D3D11 WARP probe: linear premultiplied blending into an sRGB target,
// rounded-rect SDF with soft/hard outer shadows, and a 64-deep scissor clip stack.

#define VK_USE_PLATFORM_ANDROID_KHR
#define VK_NO_PROTOTYPES
#include "nb_android_vk.h"
#include "nb_android_spike.h"

#include <vulkan/vulkan.h>

#include <android/native_window.h>
#include <dlfcn.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>

namespace nb_android {
namespace {

constexpr size_t kMaxClipDepth = 64;
constexpr uint64_t kFenceTimeoutNs = 10ULL * 1000 * 1000 * 1000;

const uint32_t kVertSpv[] = {
#include "nb_quad_vert.spv.inc"
};
const uint32_t kFragSpv[] = {
#include "nb_quad_frag.spv.inc"
};

struct QuadConstants {
  NbQuad quad;
  float viewport[2];
  float padding[2];
};
static_assert(sizeof(QuadConstants) == 80, "Must match the GLSL push_constant block");

#define NB_VK_GLOBAL_FNS(X)                                                                        \
  X(vkCreateInstance)                                                                              \
  X(vkEnumerateInstanceVersion)

#define NB_VK_INSTANCE_FNS(X)                                                                      \
  X(vkDestroyInstance)                                                                             \
  X(vkEnumeratePhysicalDevices)                                                                    \
  X(vkGetPhysicalDeviceProperties)                                                                 \
  X(vkGetPhysicalDeviceQueueFamilyProperties)                                                      \
  X(vkGetPhysicalDeviceFormatProperties)                                                           \
  X(vkGetPhysicalDeviceMemoryProperties)                                                           \
  X(vkCreateDevice)                                                                                \
  X(vkGetDeviceProcAddr)

#define NB_VK_DEVICE_FNS(X)                                                                        \
  X(vkDestroyDevice)                                                                               \
  X(vkGetDeviceQueue)                                                                              \
  X(vkCreateCommandPool)                                                                           \
  X(vkDestroyCommandPool)                                                                          \
  X(vkAllocateCommandBuffers)                                                                      \
  X(vkFreeCommandBuffers)                                                                          \
  X(vkBeginCommandBuffer)                                                                          \
  X(vkEndCommandBuffer)                                                                            \
  X(vkQueueSubmit)                                                                                 \
  X(vkCreateFence)                                                                                 \
  X(vkDestroyFence)                                                                                \
  X(vkResetFences)                                                                                 \
  X(vkWaitForFences)                                                                               \
  X(vkCreateImage)                                                                                 \
  X(vkDestroyImage)                                                                                \
  X(vkGetImageMemoryRequirements)                                                                  \
  X(vkBindImageMemory)                                                                             \
  X(vkCreateImageView)                                                                             \
  X(vkDestroyImageView)                                                                            \
  X(vkCreateBuffer)                                                                                \
  X(vkDestroyBuffer)                                                                               \
  X(vkGetBufferMemoryRequirements)                                                                 \
  X(vkBindBufferMemory)                                                                            \
  X(vkAllocateMemory)                                                                              \
  X(vkFreeMemory)                                                                                  \
  X(vkMapMemory)                                                                                   \
  X(vkUnmapMemory)                                                                                 \
  X(vkInvalidateMappedMemoryRanges)                                                                \
  X(vkCreateRenderPass)                                                                            \
  X(vkDestroyRenderPass)                                                                           \
  X(vkCreateFramebuffer)                                                                           \
  X(vkDestroyFramebuffer)                                                                          \
  X(vkCreateShaderModule)                                                                          \
  X(vkDestroyShaderModule)                                                                         \
  X(vkCreatePipelineLayout)                                                                        \
  X(vkDestroyPipelineLayout)                                                                       \
  X(vkCreateGraphicsPipelines)                                                                     \
  X(vkDestroyPipeline)                                                                             \
  X(vkCmdBeginRenderPass)                                                                          \
  X(vkCmdEndRenderPass)                                                                            \
  X(vkCmdBindPipeline)                                                                             \
  X(vkCmdSetViewport)                                                                              \
  X(vkCmdSetScissor)                                                                               \
  X(vkCmdPushConstants)                                                                            \
  X(vkCmdDraw)                                                                                     \
  X(vkCmdCopyImageToBuffer)                                                                        \
  X(vkCmdPipelineBarrier)                                                                          \
  X(vkCreateQueryPool)                                                                             \
  X(vkDestroyQueryPool)                                                                            \
  X(vkCmdResetQueryPool)                                                                           \
  X(vkCmdWriteTimestamp)                                                                           \
  X(vkGetQueryPoolResults)

#define NB_VK_SURFACE_FNS(X)                                                                      \
  X(vkCreateAndroidSurfaceKHR)                                                                    \
  X(vkDestroySurfaceKHR)                                                                          \
  X(vkGetPhysicalDeviceSurfaceSupportKHR)                                                         \
  X(vkGetPhysicalDeviceSurfaceCapabilitiesKHR)                                                    \
  X(vkGetPhysicalDeviceSurfaceFormatsKHR)

#define NB_VK_SWAPCHAIN_FNS(X)                                                                    \
  X(vkCreateSwapchainKHR)                                                                         \
  X(vkDestroySwapchainKHR)                                                                        \
  X(vkGetSwapchainImagesKHR)                                                                      \
  X(vkAcquireNextImageKHR)                                                                        \
  X(vkQueuePresentKHR)                                                                            \
  X(vkQueueWaitIdle)                                                                              \
  X(vkCreateSemaphore)                                                                            \
  X(vkDestroySemaphore)                                                                           \
  X(vkCmdCopyImage)

struct Context {
#define NB_VK_DECLARE(name) PFN_##name name = nullptr;
  PFN_vkGetInstanceProcAddr vkGetInstanceProcAddr = nullptr;
  NB_VK_GLOBAL_FNS(NB_VK_DECLARE)
  NB_VK_INSTANCE_FNS(NB_VK_DECLARE)
  NB_VK_DEVICE_FNS(NB_VK_DECLARE)
  NB_VK_SURFACE_FNS(NB_VK_DECLARE)
  NB_VK_SWAPCHAIN_FNS(NB_VK_DECLARE)
#undef NB_VK_DECLARE

  void *library = nullptr;
  VkInstance instance = VK_NULL_HANDLE;
  VkPhysicalDevice physical = VK_NULL_HANDLE;
  VkPhysicalDeviceMemoryProperties memory{};
  uint32_t max_dimension = 0;
  VkDevice device = VK_NULL_HANDLE;
  uint32_t queue_family = 0;
  VkQueue queue = VK_NULL_HANDLE;
  VkFormat format = VK_FORMAT_UNDEFINED;
  bool bgra = false;
  VkCommandPool pool = VK_NULL_HANDLE;
  VkFence fence = VK_NULL_HANDLE;
  VkRenderPass render_pass = VK_NULL_HANDLE;
  VkPipelineLayout layout = VK_NULL_HANDLE;
  VkPipeline pipeline = VK_NULL_HANDLE;
  VkQueryPool timestamps = VK_NULL_HANDLE; // two queries, only when timestamp_bits > 0

  VkDeviceInfo info;
  RenderStats last;
  std::string error;
  bool window_enabled = false;
  bool attempted = false;
  bool ready = false;
};

Context &ctx() {
  static Context context;
  return context;
}

std::mutex &ctx_mutex() {
  static std::mutex mutex;
  return mutex;
}

bool fail(const char *format, ...) {
  char buffer[256];
  va_list args;
  va_start(args, format);
  std::vsnprintf(buffer, sizeof(buffer), format, args);
  va_end(args);
  ctx().error = buffer;
  return false;
}

bool vk_ok(VkResult result, const char *operation) {
  return result == VK_SUCCESS || fail("%s failed (VkResult %d)", operation, result);
}

template <typename T> T read_record(const void *bytes) {
  T result;
  std::memcpy(&result, bytes, sizeof(result));
  return result;
}

template <typename T> T read_record(const uint8_t *bytes, uint32_t index) {
  return read_record<T>(bytes + static_cast<size_t>(index) * sizeof(T));
}

const char *device_type_name(VkPhysicalDeviceType type) {
  switch (type) {
  case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU:
    return "integrated";
  case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:
    return "discrete";
  case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:
    return "virtual";
  case VK_PHYSICAL_DEVICE_TYPE_CPU:
    return "cpu";
  default:
    return "other";
  }
}

int device_type_rank(VkPhysicalDeviceType type) {
  switch (type) {
  case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:
    return 4;
  case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU:
    return 3;
  case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:
    return 2;
  case VK_PHYSICAL_DEVICE_TYPE_CPU:
    return 1;
  default:
    return 0;
  }
}

bool load_library(Context &c) {
  c.library = dlopen("libvulkan.so", RTLD_NOW | RTLD_LOCAL);
  if (!c.library) {
    const char *reason = dlerror();
    return fail("dlopen(libvulkan.so) failed: %s", reason ? reason : "unknown");
  }
  c.vkGetInstanceProcAddr =
      reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(c.library, "vkGetInstanceProcAddr"));
  if (!c.vkGetInstanceProcAddr) {
    return fail("libvulkan.so exports no vkGetInstanceProcAddr");
  }
#define NB_VK_LOAD(name)                                                                           \
  c.name = reinterpret_cast<PFN_##name>(c.vkGetInstanceProcAddr(VK_NULL_HANDLE, #name));
  NB_VK_GLOBAL_FNS(NB_VK_LOAD)
#undef NB_VK_LOAD
  if (!c.vkCreateInstance) {
    return fail("vkGetInstanceProcAddr(vkCreateInstance) returned null");
  }
  // vkEnumerateInstanceVersion only exists on Vulkan 1.1+ loaders.
  c.info.instance_version = VK_API_VERSION_1_0;
  if (c.vkEnumerateInstanceVersion &&
      !vk_ok(c.vkEnumerateInstanceVersion(&c.info.instance_version),
             "vkEnumerateInstanceVersion")) {
    return false;
  }
  if (c.info.instance_version < VK_API_VERSION_1_1) {
    return fail("Vulkan loader is %u.%u, need 1.1", VK_API_VERSION_MAJOR(c.info.instance_version),
                VK_API_VERSION_MINOR(c.info.instance_version));
  }
  return true;
}

bool create_instance(Context &c) {
  VkApplicationInfo app{};
  app.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
  app.pApplicationName = "NativeBitAndroidSpike";
  app.applicationVersion = 1;
  app.pEngineName = "NativeBit";
  app.engineVersion = 1;
  app.apiVersion = VK_API_VERSION_1_1;
  VkInstanceCreateInfo info{};
  info.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
  info.pApplicationInfo = &app;
  const char *extensions[] = {VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_ANDROID_SURFACE_EXTENSION_NAME};
  if (c.window_enabled) {
    info.enabledExtensionCount = 2;
    info.ppEnabledExtensionNames = extensions;
  }
  if (!vk_ok(c.vkCreateInstance(&info, nullptr, &c.instance), "vkCreateInstance")) {
    return false;
  }
#define NB_VK_LOAD(name)                                                                           \
  c.name = reinterpret_cast<PFN_##name>(c.vkGetInstanceProcAddr(c.instance, #name));               \
  if (!c.name) {                                                                                   \
    return fail("vkGetInstanceProcAddr(%s) returned null", #name);                                 \
  }
  NB_VK_INSTANCE_FNS(NB_VK_LOAD)
  if (c.window_enabled) {
    NB_VK_SURFACE_FNS(NB_VK_LOAD)
  }
#undef NB_VK_LOAD
  return true;
}

bool pick_format(Context &c, VkPhysicalDevice device, VkFormat &format, bool &bgra) {
  constexpr VkFormatFeatureFlags required = VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT |
                                            VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND_BIT |
                                            VK_FORMAT_FEATURE_TRANSFER_SRC_BIT;
  for (const VkFormat candidate : {VK_FORMAT_R8G8B8A8_SRGB, VK_FORMAT_B8G8R8A8_SRGB}) {
    VkFormatProperties props{};
    c.vkGetPhysicalDeviceFormatProperties(device, candidate, &props);
    if ((props.optimalTilingFeatures & required) == required) {
      format = candidate;
      bgra = candidate == VK_FORMAT_B8G8R8A8_SRGB;
      return true;
    }
  }
  return false;
}

bool pick_device(Context &c) {
  uint32_t count = 0;
  if (!vk_ok(c.vkEnumeratePhysicalDevices(c.instance, &count, nullptr),
             "vkEnumeratePhysicalDevices")) {
    return false;
  }
  if (count == 0) {
    return fail("no Vulkan physical devices");
  }
  std::vector<VkPhysicalDevice> devices(count);
  if (!vk_ok(c.vkEnumeratePhysicalDevices(c.instance, &count, devices.data()),
             "vkEnumeratePhysicalDevices")) {
    return false;
  }
  int best_rank = -1;
  for (VkPhysicalDevice device : devices) {
    VkPhysicalDeviceProperties props{};
    c.vkGetPhysicalDeviceProperties(device, &props);
    if (props.apiVersion < VK_API_VERSION_1_1) {
      continue;
    }
    uint32_t family_count = 0;
    c.vkGetPhysicalDeviceQueueFamilyProperties(device, &family_count, nullptr);
    std::vector<VkQueueFamilyProperties> families(family_count);
    c.vkGetPhysicalDeviceQueueFamilyProperties(device, &family_count, families.data());
    uint32_t family = UINT32_MAX;
    for (uint32_t i = 0; i < family_count; ++i) {
      if (families[i].queueCount > 0 && (families[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) != 0) {
        family = i;
        break;
      }
    }
    VkFormat format = VK_FORMAT_UNDEFINED;
    bool bgra = false;
    if (family == UINT32_MAX || !pick_format(c, device, format, bgra) ||
        device_type_rank(props.deviceType) <= best_rank) {
      continue;
    }
    best_rank = device_type_rank(props.deviceType);
    c.physical = device;
    c.queue_family = family;
    c.format = format;
    c.bgra = bgra;
    c.max_dimension = props.limits.maxImageDimension2D;
    c.info.gpu_name = props.deviceName;
    c.info.api_version = props.apiVersion;
    c.info.driver_version = props.driverVersion;
    c.info.vendor_id = props.vendorID;
    c.info.device_id = props.deviceID;
    c.info.device_type = device_type_name(props.deviceType);
    c.info.color_format = bgra ? "B8G8R8A8_SRGB" : "R8G8B8A8_SRGB";
    c.info.timestamp_bits = families[family].timestampValidBits;
    c.info.timestamp_period_ns = props.limits.timestampPeriod;
    c.info.timestamp_compute_and_graphics = props.limits.timestampComputeAndGraphics == VK_TRUE;
  }
  if (c.physical == VK_NULL_HANDLE) {
    return fail("no Vulkan 1.1 device with a graphics queue and an sRGB blendable attachment");
  }
  c.vkGetPhysicalDeviceMemoryProperties(c.physical, &c.memory);
  return true;
}

bool create_device(Context &c) {
  const float priority = 1.0f;
  VkDeviceQueueCreateInfo queue{};
  queue.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
  queue.queueFamilyIndex = c.queue_family;
  queue.queueCount = 1;
  queue.pQueuePriorities = &priority;
  VkDeviceCreateInfo info{};
  info.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
  info.queueCreateInfoCount = 1;
  info.pQueueCreateInfos = &queue;
  const char *extension = VK_KHR_SWAPCHAIN_EXTENSION_NAME;
  if (c.window_enabled) {
    info.enabledExtensionCount = 1;
    info.ppEnabledExtensionNames = &extension;
  }
  if (!vk_ok(c.vkCreateDevice(c.physical, &info, nullptr, &c.device), "vkCreateDevice")) {
    return false;
  }
#define NB_VK_LOAD(name)                                                                           \
  c.name = reinterpret_cast<PFN_##name>(c.vkGetDeviceProcAddr(c.device, #name));                   \
  if (!c.name) {                                                                                   \
    return fail("vkGetDeviceProcAddr(%s) returned null", #name);                                   \
  }
  NB_VK_DEVICE_FNS(NB_VK_LOAD)
  if (c.window_enabled) {
    NB_VK_SWAPCHAIN_FNS(NB_VK_LOAD)
  }
#undef NB_VK_LOAD
  c.vkGetDeviceQueue(c.device, c.queue_family, 0, &c.queue);

  VkCommandPoolCreateInfo pool{};
  pool.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
  pool.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
  pool.queueFamilyIndex = c.queue_family;
  VkFenceCreateInfo fence{};
  fence.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
  if (!vk_ok(c.vkCreateCommandPool(c.device, &pool, nullptr, &c.pool), "vkCreateCommandPool") ||
      !vk_ok(c.vkCreateFence(c.device, &fence, nullptr, &c.fence), "vkCreateFence")) {
    return false;
  }
  // Writing a timestamp on a queue with zero valid bits is invalid usage; such devices report NA.
  if (c.info.timestamp_bits == 0 || !(c.info.timestamp_period_ns > 0.0f)) {
    return true;
  }
  VkQueryPoolCreateInfo query{};
  query.sType = VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO;
  query.queryType = VK_QUERY_TYPE_TIMESTAMP;
  query.queryCount = 2;
  return vk_ok(c.vkCreateQueryPool(c.device, &query, nullptr, &c.timestamps),
               "vkCreateQueryPool");
}

// Vulkan 1.1 has no host query reset, so every command buffer resets the pair itself.
void begin_timestamps(Context &c, VkCommandBuffer cmd) {
  if (c.timestamps == VK_NULL_HANDLE) return;
  c.vkCmdResetQueryPool(cmd, c.timestamps, 0, 2);
  c.vkCmdWriteTimestamp(cmd, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, c.timestamps, 0);
}

void end_timestamps(Context &c, VkCommandBuffer cmd) {
  if (c.timestamps == VK_NULL_HANDLE) return;
  c.vkCmdWriteTimestamp(cmd, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, c.timestamps, 1);
}

// Call only after the submission that wrote both timestamps has completed.
void read_timestamps(Context &c, RenderStats &stats) {
  if (c.timestamps == VK_NULL_HANDLE) return;
  uint64_t ticks[2] = {};
  if (c.vkGetQueryPoolResults(c.device, c.timestamps, 0, 2, sizeof(ticks), ticks,
                              sizeof(uint64_t),
                              VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT) != VK_SUCCESS) {
    return;
  }
  const uint32_t bits = c.info.timestamp_bits;
  const uint64_t mask = bits >= 64 ? ~uint64_t{0} : (uint64_t{1} << bits) - 1U;
  const uint64_t delta = (ticks[1] - ticks[0]) & mask;
  stats.gpu_timestamp = true;
  stats.gpu_timestamp_ns = static_cast<uint64_t>(
      static_cast<double>(delta) * static_cast<double>(c.info.timestamp_period_ns));
}

bool create_render_pass(Context &c) {
  VkAttachmentDescription color{};
  color.format = c.format;
  color.samples = VK_SAMPLE_COUNT_1_BIT;
  color.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
  color.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
  color.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
  color.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
  color.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
  color.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
  VkAttachmentReference ref{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
  VkSubpassDescription subpass{};
  subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
  subpass.colorAttachmentCount = 1;
  subpass.pColorAttachments = &ref;
  VkSubpassDependency deps[2]{};
  deps[0].srcSubpass = VK_SUBPASS_EXTERNAL;
  deps[0].dstSubpass = 0;
  deps[0].srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
  deps[0].dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
  deps[0].dstAccessMask =
      VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
  deps[1].srcSubpass = 0;
  deps[1].dstSubpass = VK_SUBPASS_EXTERNAL;
  deps[1].srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
  deps[1].dstStageMask = VK_PIPELINE_STAGE_TRANSFER_BIT;
  deps[1].srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
  deps[1].dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
  VkRenderPassCreateInfo info{};
  info.sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
  info.attachmentCount = 1;
  info.pAttachments = &color;
  info.subpassCount = 1;
  info.pSubpasses = &subpass;
  info.dependencyCount = 2;
  info.pDependencies = deps;
  return vk_ok(c.vkCreateRenderPass(c.device, &info, nullptr, &c.render_pass),
               "vkCreateRenderPass");
}

bool create_shader(Context &c, const uint32_t *code, size_t bytes, VkShaderModule &module) {
  VkShaderModuleCreateInfo info{};
  info.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
  info.codeSize = bytes;
  info.pCode = code;
  return vk_ok(c.vkCreateShaderModule(c.device, &info, nullptr, &module), "vkCreateShaderModule");
}

bool create_pipeline(Context &c) {
  VkPushConstantRange range{};
  range.stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT;
  range.size = sizeof(QuadConstants);
  VkPipelineLayoutCreateInfo layout{};
  layout.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
  layout.pushConstantRangeCount = 1;
  layout.pPushConstantRanges = &range;
  if (!vk_ok(c.vkCreatePipelineLayout(c.device, &layout, nullptr, &c.layout),
             "vkCreatePipelineLayout")) {
    return false;
  }

  VkShaderModule vert = VK_NULL_HANDLE;
  VkShaderModule frag = VK_NULL_HANDLE;
  bool ok = create_shader(c, kVertSpv, sizeof(kVertSpv), vert) &&
            create_shader(c, kFragSpv, sizeof(kFragSpv), frag);
  if (ok) {
    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = vert;
    stages[0].pName = "main";
    stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = frag;
    stages[1].pName = "main";
    VkPipelineVertexInputStateCreateInfo vertex_input{};
    vertex_input.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
    VkPipelineInputAssemblyStateCreateInfo assembly{};
    assembly.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    assembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP;
    VkPipelineViewportStateCreateInfo viewport{};
    viewport.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    viewport.viewportCount = 1;
    viewport.scissorCount = 1;
    VkPipelineRasterizationStateCreateInfo raster{};
    raster.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    raster.polygonMode = VK_POLYGON_MODE_FILL;
    raster.cullMode = VK_CULL_MODE_NONE;
    raster.frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE;
    raster.lineWidth = 1.0f;
    VkPipelineMultisampleStateCreateInfo multisample{};
    multisample.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    multisample.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineColorBlendAttachmentState blend{};
    blend.blendEnable = VK_TRUE;
    blend.srcColorBlendFactor = VK_BLEND_FACTOR_ONE;
    blend.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    blend.colorBlendOp = VK_BLEND_OP_ADD;
    blend.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
    blend.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    blend.alphaBlendOp = VK_BLEND_OP_ADD;
    blend.colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT |
                           VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT;
    VkPipelineColorBlendStateCreateInfo blending{};
    blending.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    blending.attachmentCount = 1;
    blending.pAttachments = &blend;
    const VkDynamicState dynamic_states[] = {VK_DYNAMIC_STATE_VIEWPORT,
                                             VK_DYNAMIC_STATE_SCISSOR};
    VkPipelineDynamicStateCreateInfo dynamic{};
    dynamic.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dynamic.dynamicStateCount = 2;
    dynamic.pDynamicStates = dynamic_states;
    VkGraphicsPipelineCreateInfo info{};
    info.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    info.stageCount = 2;
    info.pStages = stages;
    info.pVertexInputState = &vertex_input;
    info.pInputAssemblyState = &assembly;
    info.pViewportState = &viewport;
    info.pRasterizationState = &raster;
    info.pMultisampleState = &multisample;
    info.pColorBlendState = &blending;
    info.pDynamicState = &dynamic;
    info.layout = c.layout;
    info.renderPass = c.render_pass;
    ok = vk_ok(c.vkCreateGraphicsPipelines(c.device, VK_NULL_HANDLE, 1, &info, nullptr,
                                           &c.pipeline),
               "vkCreateGraphicsPipelines");
  }
  if (frag != VK_NULL_HANDLE) {
    c.vkDestroyShaderModule(c.device, frag, nullptr);
  }
  if (vert != VK_NULL_HANDLE) {
    c.vkDestroyShaderModule(c.device, vert, nullptr);
  }
  return ok;
}

bool init_context(Context &c) {
  return load_library(c) && create_instance(c) && pick_device(c) && create_device(c) &&
         create_render_pass(c) && create_pipeline(c);
}

bool find_memory(const Context &c, uint32_t type_bits, VkMemoryPropertyFlags required,
                 VkMemoryPropertyFlags preferred, uint32_t &index, bool &coherent) {
  for (const VkMemoryPropertyFlags want : {required | preferred, required}) {
    for (uint32_t i = 0; i < c.memory.memoryTypeCount; ++i) {
      const VkMemoryPropertyFlags flags = c.memory.memoryTypes[i].propertyFlags;
      if ((type_bits & (1U << i)) != 0 && (flags & want) == want) {
        index = i;
        coherent = (flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) != 0;
        return true;
      }
    }
  }
  return false;
}

int32_t validate_packet(const uint8_t *bytes, int32_t len, uint32_t max_dimension,
                        bool skip_shapes, NbFrameHeader &header, RenderStats &stats) {
  if (!bytes || len < static_cast<int32_t>(sizeof(header))) {
    return NB_SUBMIT_RETRY;
  }
  header = read_record<NbFrameHeader>(bytes);
  const uint64_t cmd_end =
      sizeof(header) + static_cast<uint64_t>(header.cmd_count) * sizeof(NbCmdWire);
  const uint64_t quad_offset = (cmd_end + 15U) & ~uint64_t{15};
  const uint64_t total = quad_offset + static_cast<uint64_t>(header.quad_count) * sizeof(NbQuad);
  if (header.magic != NB_FRAME_MAGIC || header.version != NB_FRAME_VERSION ||
      (header.flags & ~1U) != 0U || !std::isfinite(header.scale_factor) ||
      header.scale_factor <= 0.0f || header.viewport_w_px == 0 || header.viewport_h_px == 0 ||
      header.viewport_w_px > max_dimension || header.viewport_h_px > max_dimension ||
      header.cmd_offset != sizeof(header) || header.quad_offset != quad_offset ||
      header.total_bytes != total || total != static_cast<uint64_t>(len) ||
      header.aux_offset != 0 || header.aux_bytes != 0 ||
      read_record<uint64_t>(header.reserved) != 0) {
    return NB_SUBMIT_RETRY;
  }
  for (size_t i = static_cast<size_t>(cmd_end); i < header.quad_offset; ++i) {
    if (bytes[i] != 0) {
      return NB_SUBMIT_RETRY;
    }
  }

  const auto *commands = bytes + header.cmd_offset;
  size_t clip_depth = 0;
  uint64_t next_quad = 0;
  bool needs_shapes = false;
  for (uint32_t i = 0; i < header.cmd_count; ++i) {
    const auto cmd = read_record<NbCmdWire>(commands, i);
    switch (cmd.tag) {
    case NB_CMD_PUSH_CLIP:
      if ((cmd.w5 | cmd.w6 | cmd.w7) != 0 || clip_depth == kMaxClipDepth) {
        return NB_SUBMIT_RETRY;
      }
      ++clip_depth;
      stats.max_clip_depth =
          std::max(stats.max_clip_depth, static_cast<uint32_t>(clip_depth));
      break;
    case NB_CMD_POP_CLIP:
      if ((cmd.w1 | cmd.w2 | cmd.w3 | cmd.w4 | cmd.w5 | cmd.w6 | cmd.w7) != 0 || clip_depth == 0) {
        return NB_SUBMIT_RETRY;
      }
      --clip_depth;
      break;
    case NB_CMD_DRAW_QUAD_RANGE:
      if ((cmd.w3 | cmd.w4 | cmd.w5 | cmd.w6 | cmd.w7) != 0 || cmd.w2 == 0 ||
          cmd.w1 != next_quad || next_quad + cmd.w2 > header.quad_count) {
        return NB_SUBMIT_RETRY;
      }
      next_quad += cmd.w2;
      break;
    case NB_CMD_DRAW_SHAPE: {
      float zoom = 1.0f;
      if (!nb_wire_shape_zoom(cmd.w7, &zoom) || !std::isfinite(read_record<float>(&cmd.w4)) ||
          !std::isfinite(read_record<float>(&cmd.w5))) {
        return NB_SUBMIT_RETRY;
      }
      needs_shapes = true;
      ++stats.shapes_skipped;
      break;
    }
    default:
      return NB_SUBMIT_RETRY;
    }
  }
  if (clip_depth != 0 || next_quad != header.quad_count) {
    return NB_SUBMIT_RETRY;
  }

  const auto *quads = bytes + header.quad_offset;
  for (uint32_t i = 0; i < header.quad_count; ++i) {
    const auto q = read_record<NbQuad>(quads, i);
    if (q.reserved != 0 || !std::isfinite(q.x) || !std::isfinite(q.y) || !std::isfinite(q.w) ||
        !std::isfinite(q.h) || !std::isfinite(q.r_tl) || !std::isfinite(q.r_tr) ||
        !std::isfinite(q.r_br) || !std::isfinite(q.r_bl) || !std::isfinite(q.border_width) ||
        !std::isfinite(q.shadow_blur) || !std::isfinite(q.shadow_offset_x) ||
        !std::isfinite(q.shadow_offset_y)) {
      return NB_SUBMIT_RETRY;
    }
  }
  stats.width = header.viewport_w_px;
  stats.height = header.viewport_h_px;
  stats.cmds = header.cmd_count;
  stats.quads = header.quad_count;
  return needs_shapes && !skip_shapes ? NB_SUBMIT_UNSUPPORTED_FEATURE : NB_SUBMIT_ACCEPTED;
}

VkRect2D intersect_clip(const VkRect2D &parent, const NbCmdWire &cmd) {
  const int64_t left = parent.offset.x;
  const int64_t top = parent.offset.y;
  const int64_t right = left + parent.extent.width;
  const int64_t bottom = top + parent.extent.height;
  const int64_t x = read_record<int32_t>(&cmd.w1);
  const int64_t y = read_record<int32_t>(&cmd.w2);
  const int64_t w = read_record<int32_t>(&cmd.w3);
  const int64_t h = read_record<int32_t>(&cmd.w4);
  const int64_t x0 = std::clamp<int64_t>(x, left, right);
  const int64_t y0 = std::clamp<int64_t>(y, top, bottom);
  const int64_t x1 = std::clamp<int64_t>(x + std::max<int64_t>(w, 0), left, right);
  const int64_t y1 = std::clamp<int64_t>(y + std::max<int64_t>(h, 0), top, bottom);
  return {{static_cast<int32_t>(x0), static_cast<int32_t>(y0)},
          {static_cast<uint32_t>(x1 - x0), static_cast<uint32_t>(y1 - y0)}};
}

float linear_channel(float srgb) {
  return srgb <= 0.04045f ? srgb / 12.92f : std::pow((srgb + 0.055f) / 1.055f, 2.4f);
}

float unpack_channel(uint32_t rgba, unsigned shift) {
  return static_cast<float>((rgba >> shift) & 255U) / 255.0f;
}

// Per-render resources, released in reverse order on every exit path.
struct Frame {
  Context &c;
  VkImage image = VK_NULL_HANDLE;
  VkDeviceMemory image_memory = VK_NULL_HANDLE;
  VkImageView view = VK_NULL_HANDLE;
  VkFramebuffer framebuffer = VK_NULL_HANDLE;
  VkBuffer buffer = VK_NULL_HANDLE;
  VkDeviceMemory buffer_memory = VK_NULL_HANDLE;
  bool buffer_coherent = false;
  VkCommandBuffer cmd = VK_NULL_HANDLE;

  explicit Frame(Context &context) : c(context) {}
  Frame(const Frame &) = delete;
  Frame &operator=(const Frame &) = delete;
  ~Frame() {
    if (cmd != VK_NULL_HANDLE) {
      c.vkFreeCommandBuffers(c.device, c.pool, 1, &cmd);
    }
    if (buffer != VK_NULL_HANDLE) {
      c.vkDestroyBuffer(c.device, buffer, nullptr);
    }
    if (buffer_memory != VK_NULL_HANDLE) {
      c.vkFreeMemory(c.device, buffer_memory, nullptr);
    }
    if (framebuffer != VK_NULL_HANDLE) {
      c.vkDestroyFramebuffer(c.device, framebuffer, nullptr);
    }
    if (view != VK_NULL_HANDLE) {
      c.vkDestroyImageView(c.device, view, nullptr);
    }
    if (image != VK_NULL_HANDLE) {
      c.vkDestroyImage(c.device, image, nullptr);
    }
    if (image_memory != VK_NULL_HANDLE) {
      c.vkFreeMemory(c.device, image_memory, nullptr);
    }
  }
};

bool create_frame(Frame &f, uint32_t width, uint32_t height, bool readback) {
  Context &c = f.c;
  VkImageCreateInfo image{};
  image.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
  image.imageType = VK_IMAGE_TYPE_2D;
  image.format = c.format;
  image.extent = {width, height, 1};
  image.mipLevels = 1;
  image.arrayLayers = 1;
  image.samples = VK_SAMPLE_COUNT_1_BIT;
  image.tiling = VK_IMAGE_TILING_OPTIMAL;
  image.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
  image.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
  image.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
  if (!vk_ok(c.vkCreateImage(c.device, &image, nullptr, &f.image), "vkCreateImage")) {
    return false;
  }
  VkMemoryRequirements image_req{};
  c.vkGetImageMemoryRequirements(c.device, f.image, &image_req);
  uint32_t type = 0;
  bool unused = false;
  if (!find_memory(c, image_req.memoryTypeBits, 0, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, type,
                   unused)) {
    return fail("no memory type for the color attachment");
  }
  VkMemoryAllocateInfo alloc{};
  alloc.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
  alloc.allocationSize = image_req.size;
  alloc.memoryTypeIndex = type;
  if (!vk_ok(c.vkAllocateMemory(c.device, &alloc, nullptr, &f.image_memory),
             "vkAllocateMemory(image)") ||
      !vk_ok(c.vkBindImageMemory(c.device, f.image, f.image_memory, 0), "vkBindImageMemory")) {
    return false;
  }

  VkImageViewCreateInfo view{};
  view.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
  view.image = f.image;
  view.viewType = VK_IMAGE_VIEW_TYPE_2D;
  view.format = c.format;
  view.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
  if (!vk_ok(c.vkCreateImageView(c.device, &view, nullptr, &f.view), "vkCreateImageView")) {
    return false;
  }
  VkFramebufferCreateInfo framebuffer{};
  framebuffer.sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
  framebuffer.renderPass = c.render_pass;
  framebuffer.attachmentCount = 1;
  framebuffer.pAttachments = &f.view;
  framebuffer.width = width;
  framebuffer.height = height;
  framebuffer.layers = 1;
  if (!vk_ok(c.vkCreateFramebuffer(c.device, &framebuffer, nullptr, &f.framebuffer),
             "vkCreateFramebuffer")) {
    return false;
  }

  VkCommandBufferAllocateInfo cmd{};
  cmd.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
  cmd.commandPool = c.pool;
  cmd.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
  cmd.commandBufferCount = 1;
  if (!vk_ok(c.vkAllocateCommandBuffers(c.device, &cmd, &f.cmd), "vkAllocateCommandBuffers")) {
    return false;
  }
  if (!readback) {
    return true;
  }
  VkBufferCreateInfo buffer{};
  buffer.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
  buffer.size = static_cast<VkDeviceSize>(width) * height * 4U;
  buffer.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
  buffer.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
  if (!vk_ok(c.vkCreateBuffer(c.device, &buffer, nullptr, &f.buffer), "vkCreateBuffer")) {
    return false;
  }
  VkMemoryRequirements buffer_req{};
  c.vkGetBufferMemoryRequirements(c.device, f.buffer, &buffer_req);
  if (!find_memory(c, buffer_req.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT,
                   VK_MEMORY_PROPERTY_HOST_CACHED_BIT, type, f.buffer_coherent)) {
    return fail("no host-visible memory type for the readback buffer");
  }
  alloc.allocationSize = buffer_req.size;
  alloc.memoryTypeIndex = type;
  if (!vk_ok(c.vkAllocateMemory(c.device, &alloc, nullptr, &f.buffer_memory),
             "vkAllocateMemory(readback)") ||
      !vk_ok(c.vkBindBufferMemory(c.device, f.buffer, f.buffer_memory, 0),
             "vkBindBufferMemory")) {
    return false;
  }
  return true;
}

void record_frame(Frame &f, const uint8_t *bytes, const NbFrameHeader &header,
                  RenderStats &stats) {
  Context &c = f.c;
  const uint32_t width = header.viewport_w_px;
  const uint32_t height = header.viewport_h_px;
  const float alpha = unpack_channel(header.clear_rgba, 24);
  VkClearValue clear{};
  // sRGB attachments take linear clear values; NBFP clear colors are straight sRGB.
  clear.color.float32[0] = linear_channel(unpack_channel(header.clear_rgba, 0)) * alpha;
  clear.color.float32[1] = linear_channel(unpack_channel(header.clear_rgba, 8)) * alpha;
  clear.color.float32[2] = linear_channel(unpack_channel(header.clear_rgba, 16)) * alpha;
  clear.color.float32[3] = alpha;
  VkRenderPassBeginInfo begin{};
  begin.sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
  begin.renderPass = c.render_pass;
  begin.framebuffer = f.framebuffer;
  begin.renderArea = {{0, 0}, {width, height}};
  begin.clearValueCount = 1;
  begin.pClearValues = &clear;
  c.vkCmdBeginRenderPass(f.cmd, &begin, VK_SUBPASS_CONTENTS_INLINE);
  c.vkCmdBindPipeline(f.cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, c.pipeline);
  const VkViewport viewport{0.0f, 0.0f, static_cast<float>(width), static_cast<float>(height),
                            0.0f, 1.0f};
  c.vkCmdSetViewport(f.cmd, 0, 1, &viewport);

  const auto *commands = bytes + header.cmd_offset;
  const auto *quads = bytes + header.quad_offset;
  VkRect2D clips[kMaxClipDepth + 1]{{{0, 0}, {width, height}}};
  size_t depth = 0;
  c.vkCmdSetScissor(f.cmd, 0, 1, &clips[depth]);
  for (uint32_t i = 0; i < header.cmd_count; ++i) {
    const auto cmd = read_record<NbCmdWire>(commands, i);
    if (cmd.tag == NB_CMD_PUSH_CLIP) {
      clips[depth + 1] = intersect_clip(clips[depth], cmd);
      c.vkCmdSetScissor(f.cmd, 0, 1, &clips[++depth]);
    } else if (cmd.tag == NB_CMD_POP_CLIP) {
      c.vkCmdSetScissor(f.cmd, 0, 1, &clips[--depth]);
    } else if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
      for (uint32_t j = 0; j < cmd.w2; ++j) {
        const auto quad = read_record<NbQuad>(quads, cmd.w1 + j);
        if (quad.w > 0.0f && quad.h > 0.0f) {
          const QuadConstants data{quad, {viewport.width, viewport.height}, {}};
          c.vkCmdPushConstants(f.cmd, c.layout,
                               VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0,
                               sizeof(data), &data);
          c.vkCmdDraw(f.cmd, 4, 1, 0, 0);
          ++stats.quads_drawn;
        }
      }
    }
  }
  c.vkCmdEndRenderPass(f.cmd);
}

void record_readback(Frame &f, uint32_t width, uint32_t height) {
  Context &c = f.c;
  VkBufferImageCopy copy{};
  copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
  copy.imageExtent = {width, height, 1};
  c.vkCmdCopyImageToBuffer(f.cmd, f.image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, f.buffer, 1,
                           &copy);
  VkBufferMemoryBarrier to_host{};
  to_host.sType = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER;
  to_host.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
  to_host.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
  to_host.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  to_host.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  to_host.buffer = f.buffer;
  to_host.size = VK_WHOLE_SIZE;
  c.vkCmdPipelineBarrier(f.cmd, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 0,
                         nullptr, 1, &to_host, 0, nullptr);
}

bool submit_and_read(Frame &f, uint32_t width, uint32_t height, std::vector<uint8_t> &rgba) {
  Context &c = f.c;
  VkSubmitInfo submit{};
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
  submit.commandBufferCount = 1;
  submit.pCommandBuffers = &f.cmd;
  if (!vk_ok(c.vkResetFences(c.device, 1, &c.fence), "vkResetFences") ||
      !vk_ok(c.vkQueueSubmit(c.queue, 1, &submit, c.fence), "vkQueueSubmit") ||
      !vk_ok(c.vkWaitForFences(c.device, 1, &c.fence, VK_TRUE, kFenceTimeoutNs),
             "vkWaitForFences")) {
    return false;
  }
  void *mapped = nullptr;
  if (!vk_ok(c.vkMapMemory(c.device, f.buffer_memory, 0, VK_WHOLE_SIZE, 0, &mapped),
             "vkMapMemory")) {
    return false;
  }
  if (!f.buffer_coherent) {
    VkMappedMemoryRange range{};
    range.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE;
    range.memory = f.buffer_memory;
    range.size = VK_WHOLE_SIZE;
    if (!vk_ok(c.vkInvalidateMappedMemoryRanges(c.device, 1, &range),
               "vkInvalidateMappedMemoryRanges")) {
      c.vkUnmapMemory(c.device, f.buffer_memory);
      return false;
    }
  }
  const size_t bytes = static_cast<size_t>(width) * height * 4U;
  rgba.resize(bytes);
  const auto *src = static_cast<const uint8_t *>(mapped);
  if (c.bgra) {
    for (size_t i = 0; i < bytes; i += 4) {
      rgba[i] = src[i + 2];
      rgba[i + 1] = src[i + 1];
      rgba[i + 2] = src[i];
      rgba[i + 3] = src[i + 3];
    }
  } else {
    std::memcpy(rgba.data(), src, bytes);
  }
  c.vkUnmapMemory(c.device, f.buffer_memory);
  return true;
}

} // namespace

// Each app window generation owns a presentation connection. Destroying the swapchain
// immediately after the second present can discard the producer's last queued buffer.
struct WindowBurst {
  Context &c;
  ANativeWindow *native;
  VkSurfaceKHR surface = VK_NULL_HANDLE;
  VkSwapchainKHR swapchain = VK_NULL_HANDLE;
  VkExtent2D extent{};
  std::vector<VkImage> images;
  uint32_t presented = 0;
  bool failed = false;
  // Surface diagnostics, captured before any capability check can fail.
  bool queried = false;
  VkSurfaceTransformFlagBitsKHR current_transform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR;
  VkSurfaceTransformFlagsKHR supported_transforms = 0;
  VkImageUsageFlags supported_usage = 0;
  VkImageUsageFlags requested_usage = 0;
  VkFormat swap_format = VK_FORMAT_UNDEFINED;
  uint32_t suboptimal_acquire = 0;
  uint32_t suboptimal_present = 0;
  RenderStats frames[NB_ANDROID_WB_TRACKED_FRAMES];

  WindowBurst(Context &context, ANativeWindow *window) : c(context), native(window) {
    ANativeWindow_acquire(native);
  }
  WindowBurst(const WindowBurst &) = delete;
  WindowBurst &operator=(const WindowBurst &) = delete;
  ~WindowBurst() {
    if (swapchain) c.vkDestroySwapchainKHR(c.device, swapchain, nullptr);
    if (surface) c.vkDestroySurfaceKHR(c.instance, surface, nullptr);
    ANativeWindow_release(native);
  }

  bool open(uint32_t width, uint32_t height) {
    VkAndroidSurfaceCreateInfoKHR android{};
    android.sType = VK_STRUCTURE_TYPE_ANDROID_SURFACE_CREATE_INFO_KHR;
    android.window = native;
    VkBool32 supported = VK_FALSE;
    VkSurfaceCapabilitiesKHR caps{};
    uint32_t count = 0;
    if (!vk_ok(c.vkCreateAndroidSurfaceKHR(c.instance, &android, nullptr, &surface),
               "vkCreateAndroidSurfaceKHR") ||
        !vk_ok(c.vkGetPhysicalDeviceSurfaceSupportKHR(c.physical, c.queue_family, surface,
                                                      &supported), "surface support") ||
        !vk_ok(c.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(c.physical, surface, &caps),
               "surface capabilities") ||
        !vk_ok(c.vkGetPhysicalDeviceSurfaceFormatsKHR(c.physical, surface, &count, nullptr),
               "surface format count")) {
      return false;
    }
    queried = true;
    current_transform = caps.currentTransform;
    supported_transforms = caps.supportedTransforms;
    supported_usage = caps.supportedUsageFlags;
    // The probe copies its attachment into the swapchain and never pre-rotates. A surface that
    // cannot be a transfer destination has no fallback path here, so it fails explicitly.
    if (!supported) return fail("present_queue_unsupported");
    if (!(caps.supportedUsageFlags & VK_IMAGE_USAGE_TRANSFER_DST_BIT)) {
      return fail("transfer_dst_unsupported usage=0x%x", caps.supportedUsageFlags);
    }
    if (!(caps.supportedTransforms & VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR)) {
      return fail("identity_transform_unsupported transforms=0x%x", caps.supportedTransforms);
    }
    if (width < caps.minImageExtent.width || width > caps.maxImageExtent.width ||
        height < caps.minImageExtent.height || height > caps.maxImageExtent.height) {
      return fail("surface extent %ux%u outside swapchain limits", width, height);
    }
    std::vector<VkSurfaceFormatKHR> formats(count);
    if (!vk_ok(c.vkGetPhysicalDeviceSurfaceFormatsKHR(c.physical, surface, &count,
                                                      formats.data()), "surface formats")) {
      return false;
    }
    // Copy bytes from the sRGB attachment. UNORM is also valid with the same channel
    // order and SRGB_NONLINEAR presentation. A blit could linearize them a second time.
    const VkFormat unorm = c.bgra ? VK_FORMAT_B8G8R8A8_UNORM : VK_FORMAT_R8G8B8A8_UNORM;
    VkSwapchainCreateInfoKHR info{};
    info.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR;
    info.surface = surface;
    for (const auto &f : formats) {
      if (f.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR &&
          (f.format == c.format || f.format == unorm)) {
        info.imageFormat = f.format;
        info.imageColorSpace = f.colorSpace;
        break;
      }
    }
    if (info.imageFormat == VK_FORMAT_UNDEFINED) return fail("surface_format_unsupported");
    swap_format = info.imageFormat;
    info.minImageCount = caps.minImageCount;
    if (!caps.maxImageCount || info.minImageCount < caps.maxImageCount) ++info.minImageCount;
    extent = {width, height};
    info.imageExtent = extent;
    info.imageArrayLayers = 1;
    // The producer copies into the image and PixelCopy samples it through HWUI.
    info.imageUsage = VK_IMAGE_USAGE_TRANSFER_DST_BIT |
                      (caps.supportedUsageFlags & VK_IMAGE_USAGE_SAMPLED_BIT);
    requested_usage = info.imageUsage;
    info.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
    info.preTransform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR;
    info.compositeAlpha = (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR)
                              ? VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR
                              : VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
    if (!(caps.supportedCompositeAlpha & info.compositeAlpha)) return fail("surface alpha mode");
    info.presentMode = VK_PRESENT_MODE_FIFO_KHR;
    // PixelCopy samples the whole buffer, including regions covered by the IME.
    info.clipped = VK_FALSE;
    if (!vk_ok(c.vkCreateSwapchainKHR(c.device, &info, nullptr, &swapchain),
               "vkCreateSwapchainKHR") ||
        !vk_ok(c.vkGetSwapchainImagesKHR(c.device, swapchain, &count, nullptr),
               "swapchain image count")) {
      return false;
    }
    images.resize(count);
    return vk_ok(c.vkGetSwapchainImagesKHR(c.device, swapchain, &count, images.data()),
                 "vkGetSwapchainImagesKHR");
  }

  bool present(Frame &f, RenderStats &stats) {
    VkSemaphoreCreateInfo sem{};
    sem.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
    VkSemaphore available = VK_NULL_HANDLE;
    VkSemaphore finished = VK_NULL_HANDLE;
    const bool ok = vk_ok(c.vkCreateSemaphore(c.device, &sem, nullptr, &available),
                          "acquire semaphore") &&
                    vk_ok(c.vkCreateSemaphore(c.device, &sem, nullptr, &finished),
                          "present semaphore") &&
                    transfer(f, available, finished);
    const bool idle = vk_ok(c.vkQueueWaitIdle(c.queue), "vkQueueWaitIdle");
    if (finished) c.vkDestroySemaphore(c.device, finished, nullptr);
    if (available) c.vkDestroySemaphore(c.device, available, nullptr);
    failed = !ok || !idle;
    if (failed) return false;
    read_timestamps(c, stats);
    if (presented < NB_ANDROID_WB_TRACKED_FRAMES) frames[presented] = stats;
    ++presented;
    return true;
  }

  bool transfer(Frame &f, VkSemaphore available, VkSemaphore finished) {
    uint32_t index = 0;
    const VkResult acquire = c.vkAcquireNextImageKHR(c.device, swapchain, 500000000ULL,
                                                      available, VK_NULL_HANDLE, &index);
    if (acquire == VK_SUBOPTIMAL_KHR) {
      ++suboptimal_acquire;
    } else if (!vk_ok(acquire, "vkAcquireNextImageKHR")) {
      return false;
    }
    VkImageMemoryBarrier barrier{};
    barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.image = images[index];
    barrier.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    barrier.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    barrier.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    barrier.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    const VkPipelineStageFlags wait = VK_PIPELINE_STAGE_TRANSFER_BIT;
    c.vkCmdPipelineBarrier(f.cmd, wait, wait, 0, 0, nullptr, 0, nullptr, 1, &barrier);
    VkImageCopy copy{};
    copy.srcSubresource = copy.dstSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    copy.extent = {extent.width, extent.height, 1};
    c.vkCmdCopyImage(f.cmd, f.image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, images[index],
                     VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &copy);
    barrier.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    barrier.newLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
    barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = 0;
    c.vkCmdPipelineBarrier(f.cmd, wait, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, nullptr,
                           0, nullptr, 1, &barrier);
    end_timestamps(c, f.cmd);
    VkSubmitInfo submit{};
    submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit.waitSemaphoreCount = 1;
    submit.pWaitSemaphores = &available;
    submit.pWaitDstStageMask = &wait;
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &f.cmd;
    submit.signalSemaphoreCount = 1;
    submit.pSignalSemaphores = &finished;
    if (!vk_ok(c.vkEndCommandBuffer(f.cmd), "end present buffer") ||
        !vk_ok(c.vkQueueSubmit(c.queue, 1, &submit, VK_NULL_HANDLE), "submit present buffer")) {
      return false;
    }
    VkPresentInfoKHR info{};
    info.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
    info.waitSemaphoreCount = 1;
    info.pWaitSemaphores = &finished;
    info.swapchainCount = 1;
    info.pSwapchains = &swapchain;
    info.pImageIndices = &index;
    const VkResult result = c.vkQueuePresentKHR(c.queue, &info);
    if (result != VK_SUBOPTIMAL_KHR) return vk_ok(result, "vkQueuePresentKHR");
    ++suboptimal_present;
    return true;
  }
};

namespace {

// The scalar MoonBit probe calls its host submit sink synchronously on this worker.
thread_local WindowBurst *active_window = nullptr;

bool ensure_context() {
  Context &c = ctx();
  if (!c.attempted) {
    c.attempted = true;
    c.ready = init_context(c);
  }
  return c.ready;
}

} // namespace

bool vk_ready(bool enable_window) {
  std::lock_guard<std::mutex> lock(ctx_mutex());
  if (!ctx().attempted) {
    ctx().window_enabled = enable_window;
  }
  return ensure_context();
}

namespace {

const char *transform_name(VkSurfaceTransformFlagBitsKHR transform) {
  switch (transform) {
  case VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR:
    return "identity";
  case VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR:
    return "rotate90";
  case VK_SURFACE_TRANSFORM_ROTATE_180_BIT_KHR:
    return "rotate180";
  case VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR:
    return "rotate270";
  default:
    return "other";
  }
}

const char *format_name(VkFormat format) {
  switch (format) {
  case VK_FORMAT_R8G8B8A8_SRGB:
    return "R8G8B8A8_SRGB";
  case VK_FORMAT_R8G8B8A8_UNORM:
    return "R8G8B8A8_UNORM";
  case VK_FORMAT_B8G8R8A8_SRGB:
    return "B8G8R8A8_SRGB";
  case VK_FORMAT_B8G8R8A8_UNORM:
    return "B8G8R8A8_UNORM";
  default:
    return "none";
  }
}

void append_evidence(std::string &out, const char *format, ...) {
  char buffer[160];
  va_list args;
  va_start(args, format);
  std::vsnprintf(buffer, sizeof(buffer), format, args);
  va_end(args);
  out += buffer;
}

// Device, generation and per-frame timings in one line, so a run's events cannot be paired with
// another device or window generation. Values never contain spaces.
std::string window_evidence(const Context &c, const WindowBurst *target, uint32_t generation) {
  std::string out;
  const VkDeviceInfo &info = c.info;
  append_evidence(out, "vk_generation=%u vk_vendor=0x%04x vk_device=0x%08x vk_type=%s ts=%s",
                  generation, info.vendor_id, info.device_id, info.device_type,
                  vk_timestamp_caps().c_str());
  if (!target) return out;
  for (uint32_t i = 0; i < NB_ANDROID_WB_TRACKED_FRAMES; ++i) {
    const RenderStats &f = target->frames[i];
    if (i >= target->presented) {
      append_evidence(out, " f%u_gpu_us=missing f%u_cpu_us=missing", i, i);
    } else if (f.gpu_timestamp) {
      append_evidence(out, " f%u_gpu_us=%.1f f%u_cpu_us=%.1f", i,
                      static_cast<double>(f.gpu_timestamp_ns) / 1e3, i,
                      static_cast<double>(f.gpu_ns) / 1e3);
    } else {
      append_evidence(out, " f%u_gpu_us=NA f%u_cpu_us=%.1f", i, i,
                      static_cast<double>(f.gpu_ns) / 1e3);
    }
  }
  if (target->queried) {
    append_evidence(out,
                    " transform=%s supported_transforms=0x%x transfer_dst=%d usage=0x%x "
                    "requested_usage=0x%x swap_format=%s",
                    transform_name(target->current_transform), target->supported_transforms,
                    (target->supported_usage & VK_IMAGE_USAGE_TRANSFER_DST_BIT) ? 1 : 0,
                    target->supported_usage, target->requested_usage, format_name(target->swap_format));
  }
  append_evidence(out, " suboptimal=%u/%u", target->suboptimal_acquire,
                  target->suboptimal_present);
  return out;
}

std::string error_token(const std::string &error) {
  std::string token = error.empty() ? "unknown" : error;
  std::replace(token.begin(), token.end(), ' ', '_');
  return token;
}

} // namespace

std::string vk_timestamp_caps() {
  const VkDeviceInfo &info = ctx().info;
  if (!ctx().ready) return "NA:no_device";
  if (info.timestamp_bits == 0) return "NA:valid_bits0";
  if (!(info.timestamp_period_ns > 0.0f)) return "NA:period0";
  char buffer[48];
  std::snprintf(buffer, sizeof(buffer), "%ub/%.3fns", info.timestamp_bits,
                static_cast<double>(info.timestamp_period_ns));
  return buffer;
}

WindowBurst *vk_present_workbench(ANativeWindow *window, uint32_t width, uint32_t height,
                                  uint32_t generation, uint64_t now_ns, uint32_t &presented,
                                  std::string &evidence) {
  Context &c = ctx();
  if (!c.ready || !c.window_enabled || active_window) {
    fail("window context unavailable");
    evidence = window_evidence(c, nullptr, generation) + " error=" + error_token(c.error);
    return nullptr;
  }
  c.error.clear();
  auto target = std::make_unique<WindowBurst>(c, window);
  if (!target->open(width, height)) {
    evidence = window_evidence(c, target.get(), generation) + " error=" + error_token(c.error);
    return nullptr;
  }
  active_window = target.get();
  // Keep the probe's fixed 2x scale, including half-point extents for odd pixel sizes.
  const int32_t result = nb_android_spike_run_workbench(
      static_cast<float>(width) / 2.0f, static_cast<float>(height) / 2.0f, 2.0f, now_ns);
  active_window = nullptr;
  presented = target->presented;
  evidence = window_evidence(c, target.get(), generation);
  if (result != 0 || presented != NB_ANDROID_WB_TRACKED_FRAMES) {
    if (c.error.empty()) fail("workbench result=%d presented=%u", result, presented);
    evidence += " error=" + error_token(c.error);
    return nullptr;
  }
  return target.release();
}

void vk_release_window(WindowBurst *target) { delete target; }

const VkDeviceInfo &vk_device_info() { return ctx().info; }

const std::string &vk_error() { return ctx().error; }

RenderStats vk_last_stats() {
  std::lock_guard<std::mutex> lock(ctx_mutex());
  return ctx().last;
}

int32_t vk_render_packet(const uint8_t *bytes, int32_t len, bool skip_shapes,
                         std::vector<uint8_t> &rgba, RenderStats &stats) {
  std::lock_guard<std::mutex> lock(ctx_mutex());
  stats = RenderStats{};
  if (!ensure_context()) {
    return NB_SUBMIT_RETRY;
  }
  Context &c = ctx();
  NbFrameHeader header;
  const int32_t status = validate_packet(bytes, len, c.max_dimension, skip_shapes, header, stats);
  if (status != NB_SUBMIT_ACCEPTED) {
    return status;
  }
  const auto start = std::chrono::steady_clock::now();
  Frame frame(c);
  WindowBurst *target = active_window;
  if (target && (target->failed || target->extent.width != header.viewport_w_px ||
                 target->extent.height != header.viewport_h_px)) {
    return NB_SUBMIT_RETRY;
  }
  if (!create_frame(frame, header.viewport_w_px, header.viewport_h_px, !target)) {
    return NB_SUBMIT_RETRY;
  }
  VkCommandBufferBeginInfo begin{};
  begin.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
  begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
  if (!vk_ok(c.vkBeginCommandBuffer(frame.cmd, &begin), "vkBeginCommandBuffer")) {
    return NB_SUBMIT_RETRY;
  }
  begin_timestamps(c, frame.cmd);
  record_frame(frame, bytes, header, stats);
  const auto wall_ns = [start] {
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
                                     std::chrono::steady_clock::now() - start)
                                     .count());
  };
  if (target) {
    if (!target->present(frame, stats)) return NB_SUBMIT_RETRY;
    stats.gpu_ns = wall_ns();
    if (target->presented <= NB_ANDROID_WB_TRACKED_FRAMES) {
      target->frames[target->presented - 1].gpu_ns = stats.gpu_ns;
    }
    return NB_SUBMIT_ACCEPTED;
  }
  record_readback(frame, header.viewport_w_px, header.viewport_h_px);
  end_timestamps(c, frame.cmd);
  if (!vk_ok(c.vkEndCommandBuffer(frame.cmd), "vkEndCommandBuffer") ||
      !submit_and_read(frame, header.viewport_w_px, header.viewport_h_px, rgba)) {
    return NB_SUBMIT_RETRY;
  }
  read_timestamps(c, stats);
  stats.gpu_ns = wall_ns();
  c.last = stats;
  return NB_SUBMIT_ACCEPTED;
}

} // namespace nb_android

extern "C" int32_t nb_android_vk_render_nbfp(const uint8_t *packet_bytes, int32_t packet_len,
                                             uint8_t *out_rgba, int32_t out_cap, int32_t *out_w,
                                             int32_t *out_h) {
  if (!out_rgba || out_cap < 0 || !out_w || !out_h) {
    return NB_SUBMIT_RETRY;
  }
  std::vector<uint8_t> rgba;
  nb_android::RenderStats stats;
  const int32_t status =
      nb_android::vk_render_packet(packet_bytes, packet_len, false, rgba, stats);
  if (status != NB_SUBMIT_ACCEPTED) {
    return status;
  }
  if (rgba.size() > static_cast<size_t>(out_cap)) {
    return NB_SUBMIT_RETRY;
  }
  std::memcpy(out_rgba, rgba.data(), rgba.size());
  *out_w = static_cast<int32_t>(stats.width);
  *out_h = static_cast<int32_t>(stats.height);
  return NB_SUBMIT_ACCEPTED;
}
