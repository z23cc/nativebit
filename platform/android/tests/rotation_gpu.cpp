// Exercise the packaged UI shaders without WSI, SurfaceFlinger or screenshot conversion.
#include "ui_pipeline.h"
#include <cstdio>
#include <cstdlib>

namespace {
using namespace nb;
#define VK(call) do { VkResult result = (call); if (result != VK_SUCCESS) { \
  std::fprintf(stderr, "%s: %d\n", #call, result); std::exit(2); } } while (false)

struct Probe {
  VkInstance instance{};
  VkPhysicalDevice gpu{};
  VkDevice device{};
  VkQueue queue{};
  VkCommandPool pool{};
  VkRenderPass pass{};
  UiPipeline ui;
  static constexpr VkFormat format = VK_FORMAT_R8G8B8A8_SRGB;

  Probe() {
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    app.apiVersion = VK_API_VERSION_1_1;
    VkInstanceCreateInfo ic{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    ic.pApplicationInfo = &app;
    VK(vkCreateInstance(&ic, nullptr, &instance));
    uint32_t count = 0;
    VK(vkEnumeratePhysicalDevices(instance, &count, nullptr));
    std::vector<VkPhysicalDevice> devices(count);
    VK(vkEnumeratePhysicalDevices(instance, &count, devices.data()));
    uint32_t family = 0;
    for (auto candidate : devices) {
      vkGetPhysicalDeviceQueueFamilyProperties(candidate, &count, nullptr);
      std::vector<VkQueueFamilyProperties> queues(count);
      vkGetPhysicalDeviceQueueFamilyProperties(candidate, &count, queues.data());
      for (family = 0; family < count; ++family) {
        if (queues[family].queueFlags & VK_QUEUE_GRAPHICS_BIT) {
          gpu = candidate;
          break;
        }
      }
      if (gpu) break;
    }
    if (!gpu) std::exit(2);
    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(gpu, &props);
    std::printf("GPU %s\n", props.deviceName);
    float priority = 1;
    VkDeviceQueueCreateInfo qc{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
    qc.queueFamilyIndex = family;
    qc.queueCount = 1;
    qc.pQueuePriorities = &priority;
    VkDeviceCreateInfo dc{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
    dc.queueCreateInfoCount = 1;
    dc.pQueueCreateInfos = &qc;
    VK(vkCreateDevice(gpu, &dc, nullptr, &device));
    vkGetDeviceQueue(device, family, 0, &queue);
    VkCommandPoolCreateInfo pc{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
    pc.queueFamilyIndex = family;
    VK(vkCreateCommandPool(device, &pc, nullptr, &pool));

    VkAttachmentDescription color{};
    color.format = format;
    color.samples = VK_SAMPLE_COUNT_1_BIT;
    color.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
    color.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    color.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    VkAttachmentReference ref{0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sub{};
    sub.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    sub.colorAttachmentCount = 1;
    sub.pColorAttachments = &ref;
    VkSubpassDependency copy{0, VK_SUBPASS_EXTERNAL, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT};
    VkRenderPassCreateInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
    rp.attachmentCount = rp.subpassCount = rp.dependencyCount = 1;
    rp.pAttachments = &color;
    rp.pSubpasses = &sub;
    rp.pDependencies = &copy;
    VK(vkCreateRenderPass(device, &rp, nullptr, &pass));
  }

  ~Probe() {
    ui.release(device);
    vkDestroyRenderPass(device, pass, nullptr);
    vkDestroyCommandPool(device, pool, nullptr);
    vkDestroyDevice(device, nullptr);
    vkDestroyInstance(instance, nullptr);
  }

  VkDeviceMemory allocate(VkMemoryRequirements req, VkMemoryPropertyFlags flags) {
    VkPhysicalDeviceMemoryProperties props;
    vkGetPhysicalDeviceMemoryProperties(gpu, &props);
    for (uint32_t i = 0; i < props.memoryTypeCount; ++i) {
      if ((req.memoryTypeBits & (1u << i)) &&
          (props.memoryTypes[i].propertyFlags & flags) == flags) {
        VkDeviceMemory memory;
        VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        alloc.allocationSize = req.size;
        alloc.memoryTypeIndex = i;
        VK(vkAllocateMemory(device, &alloc, nullptr, &memory));
        return memory;
      }
    }
    std::fprintf(stderr, "no suitable memory type\n");
    std::exit(2);
  }

  std::vector<uint32_t> render(const UiFrame &frame, unsigned turns) {
    const int w = frame.header.viewport_w_px, h = frame.header.viewport_h_px;
    const uint32_t width = turns & 1 ? h : w, height = turns & 1 ? w : h;
    const unsigned slot = turns % 2;
    VK(ui.upload(gpu, device, pass, slot, frame));
    VkImageCreateInfo target{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
    target.imageType = VK_IMAGE_TYPE_2D;
    target.format = format;
    target.extent = {width, height, 1};
    target.arrayLayers = target.mipLevels = 1;
    target.samples = VK_SAMPLE_COUNT_1_BIT;
    target.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
    VkImage image;
    VK(vkCreateImage(device, &target, nullptr, &image));
    VkMemoryRequirements req;
    vkGetImageMemoryRequirements(device, image, &req);
    auto memory = allocate(req, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    VK(vkBindImageMemory(device, image, memory, 0));
    VkImageViewCreateInfo vi{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
    vi.viewType = VK_IMAGE_VIEW_TYPE_2D;
    vi.image = image;
    vi.format = format;
    vi.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkImageView view;
    VK(vkCreateImageView(device, &vi, nullptr, &view));
    VkFramebufferCreateInfo fb{VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO};
    fb.renderPass = pass;
    fb.attachmentCount = fb.layers = 1;
    fb.pAttachments = &view;
    fb.width = width;
    fb.height = height;
    VkFramebuffer framebuffer;
    VK(vkCreateFramebuffer(device, &fb, nullptr, &framebuffer));

    VkBufferCreateInfo bi{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    bi.size = width * height * 4;
    bi.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    VkBuffer staging;
    VK(vkCreateBuffer(device, &bi, nullptr, &staging));
    vkGetBufferMemoryRequirements(device, staging, &req);
    auto host = allocate(req, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    VK(vkBindBufferMemory(device, staging, host, 0));

    VkCommandBufferAllocateInfo ci{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
    ci.commandPool = pool;
    ci.commandBufferCount = 1;
    VkCommandBuffer cmd;
    VK(vkAllocateCommandBuffers(device, &ci, &cmd));
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    VK(vkBeginCommandBuffer(cmd, &begin));
    VkRenderPassBeginInfo rp{VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO};
    rp.framebuffer = framebuffer;
    rp.renderPass = pass;
    rp.renderArea.extent = {width, height};
    VkClearValue clear{};
    rp.pClearValues = &clear;
    rp.clearValueCount = 1;
    vkCmdBeginRenderPass(cmd, &rp, VK_SUBPASS_CONTENTS_INLINE);
    ui.encode(cmd, frame, rp.renderArea.extent, turns, slot);
    vkCmdEndRenderPass(cmd);
    VkBufferImageCopy copy{};
    copy.imageExtent = target.extent;
    copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
    vkCmdCopyImageToBuffer(cmd, image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, staging, 1, &copy);
    VkMemoryBarrier barrier{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
    barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT,
                         0, 1, &barrier, 0, nullptr, 0, nullptr);
    VK(vkEndCommandBuffer(cmd));
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    submit.commandBufferCount = 1;
    submit.pCommandBuffers = &cmd;
    VK(vkQueueSubmit(queue, 1, &submit, VK_NULL_HANDLE));
    VK(vkQueueWaitIdle(queue));
    void *data;
    VK(vkMapMemory(device, host, 0, bi.size, 0, &data));
    auto pixels = static_cast<const uint32_t *>(data);
    std::vector<uint32_t> logical(w*h);
    for (int y = 0; y < h; ++y) {
      for (int x = 0; x < w; ++x) {
        Rect p = rotate({x, y, 1, 1}, w, h, turns);
        logical[y*w+x] = pixels[p.y*width+p.x];
      }
    }
    vkUnmapMemory(device, host);
    vkFreeCommandBuffers(device, pool, 1, &cmd);
    vkDestroyBuffer(device, staging, nullptr);
    vkFreeMemory(device, host, nullptr);
    vkDestroyFramebuffer(device, framebuffer, nullptr);
    vkDestroyImageView(device, view, nullptr);
    vkDestroyImage(device, image, nullptr);
    vkFreeMemory(device, memory, nullptr);
    return logical;
  }
};

UiFrame sample(int w, int h) {
  UiFrame frame{};
  frame.header.viewport_w_px = w;
  frame.header.viewport_h_px = h;
  auto quad = [&](NbQuad q) -> Draw & {
    Draw draw{};
    draw.data.quad = q;
    draw.clip = {0, 0, w, h};
    frame.draws.push_back(draw);
    return frame.draws.back();
  };
  quad({0, 0, float(w), float(h), 0,0,0,0, 0xffeff7f8});
  quad({47, 186, 426, 546, 0,0,0,0, 0xff44480c});
  quad({75, 487, 370, 21, 0,0,0,0, 0x80d1f0b0});
  quad({127.125f, 234.625f, 255.75f, 98.375f, 12,4,24,7, 0xdd164982,
        0xcff4e6dc, 1.75f, 4.5f, 0x93000000, 3.25f, -1.125f}).clip = {134, 219, 280, 142};
  // Non-uniform coverage and color planes expose even a single shifted atlas sample.
  frame.atlas = {0xff008040, 0x40ff0080, 0x8000ff00, 0x00ff40ff};
  frame.atlas.resize(20, 0);
  frame.atlas[5] = 0xffdb7621;
  for (unsigned kind : {1u, 2u}) {
    auto &t = quad({float(80 + kind*12), 210, 4, 4, 0,0,0,0, 0xffffffff});
    t.data.kind = kind;
    t.data.color = 4;
    t.data.opacity = 1;
  }
  return frame;
}
} // namespace

int main() {
  Probe probe;
  bool passed = true;
  for (const auto &frame : {sample(1240,2772), sample(2772,1240), sample(513,769)}) {
    const auto base = probe.render(frame, 0);
    const int w = frame.header.viewport_w_px;
    if (base[0] == base[200*w+60] || base[210*w+92] == base[210*w+93] ||
        base[210*w+105] == base[210*w+93]) {
      std::fprintf(stderr, "missing quad or atlas content\n");
      return 2;
    }
    for (unsigned turns = 1; turns < 4; ++turns) {
      const auto rotated = probe.render(frame, turns);
      size_t changed = 0;
      for (size_t i = 0; i < base.size(); ++i) changed += base[i] != rotated[i];
      std::printf("%dx%d turns=%u different=%zu\n", w, int(frame.header.viewport_h_px), turns, changed);
      passed &= changed == 0;
    }
  }
  return passed ? 0 : 1;
}
