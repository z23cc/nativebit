#define VK_USE_PLATFORM_ANDROID_KHR
#include <vulkan/vulkan.h>
#include <android/log.h>
#include <android/native_window_jni.h>
#include <algorithm>
#include <chrono>
#include <memory>
#include <vector>
#include "rotation.h"
#include "ui_pipeline.h"
#include <cmath>

#ifdef NB_VULKAN_PROBE
#include <unistd.h>
#endif

#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "NativeBitVk", __VA_ARGS__)
#define CHECK(call) do { VkResult result_ = (call); if (result_ != VK_SUCCESS) \
  return error(result_, #call); } while (false)

namespace nb {
namespace {
enum Outcome { Ok, Busy, Rebuild, SurfaceLost, DeviceLost, Fatal, Suboptimal, Repaint };
using Clock = std::chrono::steady_clock;

// A failed Vulkan constructor may write an undefined value to its output.
template<class Handle, class Create, class... Args>
VkResult createOwned(Handle &owner, Create create, Args... args) {
  Handle value{};
  VkResult status = create(args..., nullptr, &value);
  if (status == VK_SUCCESS) owner = value;
  return status;
}

struct Slot {
  VkCommandPool pool{};
  VkCommandBuffer commands{};
  VkSemaphore available{};
  VkFence acquired{}, rendered{};
  bool acquiring{}, submitted{};
};

struct Image {
  VkImageView view{};
  VkFramebuffer framebuffer{};
  VkSemaphore done{};
};

struct Renderer {
  VkInstance instance{};
  VkSurfaceKHR surface{};
  VkPhysicalDevice gpu{};
  VkDevice device{};
  VkQueue queue{};
  uint32_t family{};
  VkSwapchainKHR chain{};
  VkRenderPass pass{};
  VkExtent2D extent{};
  VkSurfaceTransformFlagBitsKHR transform{};
  VkFormat format{};
  int width{}, height{};
  unsigned turns{}, next{};
  Slot slots[2]{};
  UiPipeline ui;
  std::vector<Image> images;
  bool outdated{}, lost{}, failed{}, inspect = true;
  int rotation = -1;
  unsigned frames{}, suboptimal{}, builds{};
#ifdef NB_VULKAN_PROBE
  bool loseOnRelease{};
#endif

  Outcome error(VkResult r, const char *op) {
    __android_log_print(ANDROID_LOG_ERROR, "NativeBitVk", "%s result=%d", op, r);
    if (r == VK_ERROR_DEVICE_LOST) lost = true;
    if (lost) return DeviceLost;
    if (r == VK_ERROR_SURFACE_LOST_KHR) return SurfaceLost;
    if (r == VK_ERROR_OUT_OF_DATE_KHR) {
      outdated = true;
      return Rebuild;
    }
    failed = true;
    return Fatal;
  }

  Outcome open(ANativeWindow *window) {
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    app.apiVersion = VK_API_VERSION_1_1;
    const char *extensions[] = {VK_KHR_SURFACE_EXTENSION_NAME, VK_KHR_ANDROID_SURFACE_EXTENSION_NAME};
    VkInstanceCreateInfo info{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    info.pApplicationInfo = &app;
    info.enabledExtensionCount = 2;
    info.ppEnabledExtensionNames = extensions;
    CHECK(createOwned(instance, vkCreateInstance, &info));
    VkAndroidSurfaceCreateInfoKHR android{VK_STRUCTURE_TYPE_ANDROID_SURFACE_CREATE_INFO_KHR};
    android.window = window;
    CHECK(createOwned(surface, vkCreateAndroidSurfaceKHR, instance, &android));
    uint32_t count = 0;
    CHECK(vkEnumeratePhysicalDevices(instance, &count, nullptr));
    std::vector<VkPhysicalDevice> devices(count);
    CHECK(vkEnumeratePhysicalDevices(instance, &count, devices.data()));
    for (auto candidate : devices) {
      VkPhysicalDeviceProperties props{};
      vkGetPhysicalDeviceProperties(candidate, &props);
      if (props.apiVersion < VK_API_VERSION_1_1) continue;
      vkGetPhysicalDeviceQueueFamilyProperties(candidate, &count, nullptr);
      std::vector<VkQueueFamilyProperties> families(count);
      vkGetPhysicalDeviceQueueFamilyProperties(candidate, &count, families.data());
      for (family = 0; family < count; ++family) {
        VkBool32 present = VK_FALSE;
        CHECK(vkGetPhysicalDeviceSurfaceSupportKHR(candidate, family, surface, &present));
        if (present && (families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT)) {
          gpu = candidate;
          LOG("gpu=%s vendor=0x%x", props.deviceName, props.vendorID);
          break;
        }
      }
      if (gpu) break;
    }
    if (!gpu) return error(VK_ERROR_FEATURE_NOT_PRESENT, "graphics + present");
    float priority = 1;
    VkDeviceQueueCreateInfo q{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
    q.queueFamilyIndex = family;
    q.queueCount = 1;
    q.pQueuePriorities = &priority;
    const char *swap = VK_KHR_SWAPCHAIN_EXTENSION_NAME;
    VkDeviceCreateInfo di{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
    di.queueCreateInfoCount = 1;
    di.pQueueCreateInfos = &q;
    di.enabledExtensionCount = 1;
    di.ppEnabledExtensionNames = &swap;
    CHECK(createOwned(device, vkCreateDevice, gpu, &di));
    vkGetDeviceQueue(device, family, 0, &queue);
    VkFenceCreateInfo fence{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    VkSemaphoreCreateInfo sem{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
    VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
    pool.queueFamilyIndex = family;
    for (auto &s : slots) {
      CHECK(createOwned(s.rendered, vkCreateFence, device, &fence));
      CHECK(createOwned(s.acquired, vkCreateFence, device, &fence));
      CHECK(createOwned(s.available, vkCreateSemaphore, device, &sem));
      CHECK(createOwned(s.pool, vkCreateCommandPool, device, &pool));
      VkCommandBufferAllocateInfo alloc{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
      alloc.commandPool = s.pool;
      alloc.commandBufferCount = 1;
      alloc.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
      CHECK(vkAllocateCommandBuffers(device, &alloc, &s.commands));
    }
    return Ok;
  }

  // Android queues a release operation on present. This retirement rule is Android-only.
  Outcome drain() {
    // Device loss on present does not retire prior submissions. Even a lost
    // device must return from indefinite waits. Only these two results retire work.
    auto waited = [this](VkResult r) {
      if (r == VK_ERROR_DEVICE_LOST) lost = true;
      return r == VK_SUCCESS || r == VK_ERROR_DEVICE_LOST;
    };
    for (auto &s : slots) {
      // Acquire can signal independently of the queue even when submit failed.
      if (s.acquiring && !waited(vkWaitForFences(device, 1, &s.acquired, VK_TRUE, UINT64_MAX)))
        return Fatal;
      if (s.submitted && !waited(vkWaitForFences(device, 1, &s.rendered, VK_TRUE, UINT64_MAX)))
        return Fatal;
    }
    if (!waited(vkQueueWaitIdle(queue))) return Fatal;
    return lost ? DeviceLost : Ok;
  }

  void clearImages() {
    ui.release(device);
    for (auto &i : images) {
      vkDestroyFramebuffer(device, i.framebuffer, nullptr);
      vkDestroyImageView(device, i.view, nullptr);
      vkDestroySemaphore(device, i.done, nullptr);
    }
    images.clear();
    vkDestroyRenderPass(device, pass, nullptr);
    pass = VK_NULL_HANDLE;
  }

  Outcome close() {
    if (device) {
      if (chain && drain() == Fatal) {
        // No proof of completion. Quarantine the handles until process exit.
        LOG("retirement failed, retaining Vulkan objects");
        return Fatal;
      }
#ifdef NB_VULKAN_PROBE
      if (loseOnRelease) lost = true;
#endif
      clearImages();
      vkDestroySwapchainKHR(device, chain, nullptr);
      for (auto &s : slots) {
        vkDestroyCommandPool(device, s.pool, nullptr);
        vkDestroyFence(device, s.rendered, nullptr);
        vkDestroyFence(device, s.acquired, nullptr);
        vkDestroySemaphore(device, s.available, nullptr);
      }
      vkDestroyDevice(device, nullptr);
    }
    if (surface) vkDestroySurfaceKHR(instance, surface, nullptr);
    if (instance) vkDestroyInstance(instance, nullptr);
    LOG("closed frames=%u suboptimal=%u builds=%u", frames, suboptimal, builds);
    return lost ? DeviceLost : Ok;
  }

  Outcome rebuild(VkSurfaceCapabilitiesKHR caps, VkFormat selected, int w, int h) {
    auto start = Clock::now();
    if (chain) {
      Outcome status = drain();
      if (status != Ok) return status;
      clearImages();
    }
    switch (caps.currentTransform) {
      case VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR: turns = 0; break;
      case VK_SURFACE_TRANSFORM_ROTATE_90_BIT_KHR: turns = 1; break;
      case VK_SURFACE_TRANSFORM_ROTATE_180_BIT_KHR: turns = 2; break;
      case VK_SURFACE_TRANSFORM_ROTATE_270_BIT_KHR: turns = 3; break;
      default: return error(VK_ERROR_FEATURE_NOT_PRESENT, "rotation");
    }
    transform = caps.currentTransform;
    width = w;
    height = h;
    format = selected;
    extent = {uint32_t(turns & 1 ? h : w), uint32_t(turns & 1 ? w : h)};
    VkSwapchainCreateInfoKHR ci{VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR};
    ci.surface = surface;
    ci.oldSwapchain = chain;
    ci.minImageCount = caps.minImageCount;
    if (!caps.maxImageCount || ci.minImageCount < caps.maxImageCount) ++ci.minImageCount;
    ci.imageFormat = format;
    ci.imageColorSpace = VK_COLOR_SPACE_SRGB_NONLINEAR_KHR;
    ci.imageExtent = extent;
    ci.imageArrayLayers = 1;
    ci.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    ci.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
    ci.preTransform = transform;
    ci.compositeAlpha = (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR)
        ? VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR : VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
    ci.presentMode = VK_PRESENT_MODE_FIFO_KHR;
    if (!(caps.supportedUsageFlags & ci.imageUsage) || !(caps.supportedCompositeAlpha & ci.compositeAlpha)
        || extent.width < caps.minImageExtent.width || extent.width > caps.maxImageExtent.width
        || extent.height < caps.minImageExtent.height || extent.height > caps.maxImageExtent.height)
      return error(VK_ERROR_FEATURE_NOT_PRESENT, "surface limits");
    VkSwapchainKHR replacement{};
    VkResult created = vkCreateSwapchainKHR(device, &ci, nullptr, &replacement);
    vkDestroySwapchainKHR(device, chain, nullptr);
    chain = VK_NULL_HANDLE;
    if (created != VK_SUCCESS) return error(created, "create swapchain");
    chain = replacement;
    outdated = false;

    VkAttachmentDescription color{};
    color.format = format;
    color.samples = VK_SAMPLE_COUNT_1_BIT;
    color.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
    color.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    color.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    color.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
    color.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    color.finalLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
    VkAttachmentReference attachment{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription subpass{};
    subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    subpass.colorAttachmentCount = 1;
    subpass.pColorAttachments = &attachment;
    VkSubpassDependency dep{};
    dep.srcSubpass = VK_SUBPASS_EXTERNAL;
    dep.dstSubpass = 0;
    dep.srcStageMask = dep.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    rp.attachmentCount = rp.subpassCount = rp.dependencyCount = 1;
    rp.pAttachments = &color;
    rp.pSubpasses = &subpass;
    rp.pDependencies = &dep;
    CHECK(createOwned(pass, vkCreateRenderPass, device, &rp));
    uint32_t count = 0;
    CHECK(vkGetSwapchainImagesKHR(device, chain, &count, nullptr));
    std::vector<VkImage> raw(count);
    CHECK(vkGetSwapchainImagesKHR(device, chain, &count, raw.data()));
    images.resize(count);
    for (uint32_t index = 0; index < count; ++index) {
      auto &i = images[index];
      VkImageViewCreateInfo view{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
      view.image = raw[index];
      view.viewType = VK_IMAGE_VIEW_TYPE_2D;
      view.format = format;
      view.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
      CHECK(createOwned(i.view, vkCreateImageView, device, &view));
      VkFramebufferCreateInfo fb{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
      fb.renderPass = pass;
      fb.attachmentCount = 1;
      fb.pAttachments = &i.view;
      fb.width = extent.width;
      fb.height = extent.height;
      fb.layers = 1;
      CHECK(createOwned(i.framebuffer, vkCreateFramebuffer, device, &fb));
      VkSemaphoreCreateInfo sem{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
      CHECK(createOwned(i.done, vkCreateSemaphore, device, &sem));
    }
    auto us = std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - start).count();
    LOG("build=%u size=%dx%d extent=%ux%u turns=%u images=%u us=%lld",
        ++builds, w, h, extent.width, extent.height, turns, count, (long long)us);
    return Ok;
  }

  Outcome poll(int w, int h, int orientation) {
    if (lost) return DeviceLost;
    if (failed) return Fatal;
    auto &s = slots[next];
    for (auto fence : {s.submitted ? s.rendered : VK_NULL_HANDLE,
                       s.acquiring ? s.acquired : VK_NULL_HANDLE}) {
      if (!fence) continue;
      VkResult r = vkGetFenceStatus(device, fence);
      if (r == VK_NOT_READY) return Busy;
      if (r != VK_SUCCESS) return error(r, "slot fence");
    }
    // Android may probe hardware buffer formats on each query. Never do that
    // per frame. A change of transform can arrive after the resize callback.
    if (chain && !outdated && !inspect && w == width && h == height && rotation == orientation)
      return Ok;
    bool sameOrientation = rotation == orientation;
    rotation = orientation;
    inspect = false;
    VkSurfaceCapabilitiesKHR caps{};
    CHECK(vkGetPhysicalDeviceSurfaceCapabilitiesKHR(gpu, surface, &caps));
    uint32_t count = 0;
    CHECK(vkGetPhysicalDeviceSurfaceFormatsKHR(gpu, surface, &count, nullptr));
    std::vector<VkSurfaceFormatKHR> formats(count);
    CHECK(vkGetPhysicalDeviceSurfaceFormatsKHR(gpu, surface, &count, formats.data()));
    VkFormat selected = VK_FORMAT_UNDEFINED;
    for (auto f : formats) {
      if (f.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR &&
          (f.format == VK_FORMAT_R8G8B8A8_SRGB || f.format == VK_FORMAT_B8G8R8A8_SRGB)) {
        selected = f.format;
        break;
      }
    }
    if (selected == VK_FORMAT_UNDEFINED) return error(VK_ERROR_FORMAT_NOT_SUPPORTED, "surface format");
    if (!chain || outdated || width != w || height != h ||
        transform != caps.currentTransform || format != selected) {
      bool replacing = chain != VK_NULL_HANDLE;
      // The compositor may report pre-rotation after the first frame. Only the
      // buffer mapping changes in this case. Hit targets still use the same lease.
      bool transformOnly = replacing && !outdated && sameOrientation && width == w &&
                           height == h && format == selected && transform != caps.currentTransform;
      Outcome status = rebuild(caps, selected, w, h);
      if (status == Ok && transformOnly) return Repaint;
      if (status == Ok && replacing) return Rebuild;
      return status;
    }
    return Ok;
  }

  void mark(VkCommandBuffer cmd, Rect rect, float red, float green, float blue) {
    Rect r = rotate(rect, width, height, turns);
    VkClearAttachment a{};
    a.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    a.clearValue.color = {{red, green, blue, 1}};
    VkClearRect region{{{r.x, r.y}, {uint32_t(r.w), uint32_t(r.h)}}, 0, 1};
    vkCmdClearAttachments(cmd, 1, &a, 1, &region);
  }

  Outcome upload() {
    const UiFrame *frame = submittedFrame();
    if (!frame) return Fatal;
    if (frame->header.viewport_w_px != uint32_t(width) ||
        frame->header.viewport_h_px != uint32_t(height)) return Rebuild;
    CHECK(ui.upload(gpu, device, pass, next, *frame));
    return Ok;
  }

  Outcome draw(int64_t packet) {
    auto &s = slots[next];
    const UiFrame *frame = submittedFrame();
    if (frame ? packet != -1 : (packet < 0 || packet > 9)) return Fatal;
    CHECK(vkResetCommandPool(device, s.pool, 0));
    s.submitted = false;
    s.acquiring = false;
    CHECK(vkResetFences(device, 1, &s.acquired));
    uint32_t index = 0;
#ifdef NB_VULKAN_PROBE
    if (packet == 3) return error(VK_ERROR_OUT_OF_DATE_KHR, "probe acquire");
    if (packet == 4) return error(VK_ERROR_SURFACE_LOST_KHR, "probe surface");
#else
    (void)packet;
#endif
    VkResult got = vkAcquireNextImageKHR(device, chain, 0, s.available, s.acquired, &index);
    if (got == VK_NOT_READY || got == VK_TIMEOUT) return Busy;
    if (got != VK_SUCCESS && got != VK_SUBOPTIMAL_KHR) return error(got, "acquire");
    s.acquiring = true;
#ifdef NB_VULKAN_PROBE
    if (packet == 1) { LOG("blocked=acquired"); usleep(1500000); }
#endif
    auto &image = images[index];
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    CHECK(vkBeginCommandBuffer(s.commands, &begin));
    VkClearValue background{};
    uint32_t clear = frame ? frame->header.clear_rgba : 0xff2e1a0a;
    float alpha = float(clear >> 24) / 255;
    for (int i = 0; i < 3; ++i) {
      float c = float((clear >> (8*i)) & 255) / 255;
      background.color.float32[i] = alpha * (c <= 0.04045f ? c / 12.92f :
          std::pow((c + 0.055f) / 1.055f, 2.4f));
    }
    background.color.float32[3] = alpha;
    VkRenderPassBeginInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    rp.renderPass = pass;
    rp.framebuffer = image.framebuffer;
    rp.renderArea.extent = extent;
    rp.clearValueCount = 1;
    rp.pClearValues = &background;
    vkCmdBeginRenderPass(s.commands, &rp, VK_SUBPASS_CONTENTS_INLINE);
    int x = width / 4, y = height / 4;
    if (frame) {
      ui.encode(s.commands, *frame, extent, turns, next);
    } else if (x && y) {
      mark(s.commands, {0, 0, x, y}, 1, 0, 0);
      mark(s.commands, {width - x, 0, x, y}, 0, 1, 0);
      mark(s.commands, {0, height - y, x, y}, 0, 0, 1);
      mark(s.commands, {width - x, height - y, x, y}, 1, 1, 0);
    }
    vkCmdEndRenderPass(s.commands);
    CHECK(vkEndCommandBuffer(s.commands));
    VkPipelineStageFlags stage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.waitSemaphoreCount = submit.commandBufferCount = submit.signalSemaphoreCount = 1;
    submit.pWaitSemaphores = &s.available;
    submit.pWaitDstStageMask = &stage;
    submit.pCommandBuffers = &s.commands;
    submit.pSignalSemaphores = &image.done;
    CHECK(vkResetFences(device, 1, &s.rendered));
#ifdef NB_VULKAN_PROBE
    if (packet == 5) return error(VK_ERROR_OUT_OF_DEVICE_MEMORY, "probe submit");
#endif
    CHECK(vkQueueSubmit(queue, 1, &submit, s.rendered));
    s.submitted = true;
    next ^= 1;
#ifdef NB_VULKAN_PROBE
    if (packet == 2) { LOG("blocked=submitted"); usleep(1500000); }
#endif
    VkPresentInfoKHR pi{VK_STRUCTURE_TYPE_PRESENT_INFO_KHR};
    pi.waitSemaphoreCount = pi.swapchainCount = 1;
    pi.pWaitSemaphores = &image.done;
    pi.pSwapchains = &chain;
    pi.pImageIndices = &index;
    VkResult result = vkQueuePresentKHR(queue, &pi);
#ifdef NB_VULKAN_PROBE
    if (packet == 7 && result == VK_SUCCESS) result = VK_ERROR_OUT_OF_DATE_KHR;
    if (packet == 6 && result == VK_SUCCESS) result = VK_ERROR_DEVICE_LOST;
    if (packet == 9 && result == VK_SUCCESS) loseOnRelease = true;
#endif
    if (result != VK_SUCCESS && result != VK_SUBOPTIMAL_KHR) return error(result, "present");
    ++frames;
    if (got == VK_SUBOPTIMAL_KHR || result == VK_SUBOPTIMAL_KHR) {
      ++suboptimal;
      inspect = true;
    }
    return Ok;
  }
};
} // namespace
} // namespace nb

extern "C" JNIEXPORT jlong JNICALL
Java_dev_nativebit_android_VulkanTarget_create(JNIEnv *env, jclass, jobject surface) {
  std::unique_ptr<ANativeWindow, decltype(&ANativeWindow_release)> window(
      ANativeWindow_fromSurface(env, surface), ANativeWindow_release);
  if (!window) return 0;
  std::unique_ptr<nb::Renderer> renderer;
  nb::Outcome status;
  try {
    renderer = std::make_unique<nb::Renderer>();
    status = renderer->open(window.get());
  } catch (const std::bad_alloc &) {
    status = nb::Fatal;
  }
  if (status != nb::Ok) {
    if (renderer) renderer->close();
    return status == nb::DeviceLost ? -1 : 0;
  }
  return reinterpret_cast<jlong>(renderer.release());
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_nativebit_android_VulkanTarget_poll(JNIEnv *, jclass, jlong handle, jint w, jint h, jint rotation) {
  auto *renderer = reinterpret_cast<nb::Renderer *>(handle);
  try {
    return renderer->poll(w, h, rotation);
  } catch (const std::bad_alloc &) {
    return renderer->error(VK_ERROR_OUT_OF_HOST_MEMORY, "poll");
  }
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_nativebit_android_VulkanTarget_upload(JNIEnv *, jclass, jlong handle) {
  auto *renderer = reinterpret_cast<nb::Renderer *>(handle);
  try {
    return renderer->upload();
  } catch (const std::bad_alloc &) {
    return renderer->error(VK_ERROR_OUT_OF_HOST_MEMORY, "upload");
  }
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_nativebit_android_VulkanTarget_draw(JNIEnv *, jclass, jlong handle, jlong packet) {
  auto *renderer = reinterpret_cast<nb::Renderer *>(handle);
  try {
    auto result = renderer->draw(packet);
    return result == nb::Ok && renderer->inspect ? nb::Suboptimal : result;
  } catch (const std::bad_alloc &) {
    return renderer->error(VK_ERROR_OUT_OF_HOST_MEMORY, "draw");
  }
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_nativebit_android_VulkanTarget_destroy(JNIEnv *, jclass, jlong handle) {
  std::unique_ptr<nb::Renderer> renderer(reinterpret_cast<nb::Renderer *>(handle));
  return renderer->close();
}
