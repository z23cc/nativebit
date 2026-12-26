#pragma once
#include "ui_frame.h"
#include <vulkan/vulkan.h>
#include <cstring>

namespace nb {
class UiPipeline {
  struct Page {
    VkBuffer buffer{};
    VkDeviceMemory memory{};
    VkDeviceSize capacity{};
    VkDescriptorSet set{};

    void release(VkDevice device) {
      vkDestroyBuffer(device, buffer, nullptr);
      vkFreeMemory(device, memory, nullptr);
      buffer = VK_NULL_HANDLE;
      memory = VK_NULL_HANDLE;
      capacity = 0;
    }
  };
  Page pages[2]{};
  VkDescriptorPool pool{};
  VkDescriptorSetLayout bindings{};
  VkPipelineLayout layout{};
  VkPipeline pipeline{};
  VkShaderModule vert{}, frag{};
  VkDeviceSize limit{};

  // Publish only successful creations, including on partial initialization.
  template<class T, class F, class I>
  static VkResult make(T &field, F create, VkDevice device, I info) {
    T value{};
    VkResult result = create(device, &info, nullptr, &value);
    if (result == VK_SUCCESS) field = value;
    return result;
  }

  static constexpr VkShaderStageFlags stages =
      VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT;

#define UI_TRY(expr) do { VkResult r_ = (expr); if (r_ != VK_SUCCESS) return r_; } while (false)
  VkResult initialize(VkPhysicalDevice gpu, VkDevice device, VkRenderPass pass) {
    VkPhysicalDeviceProperties props{};
    vkGetPhysicalDeviceProperties(gpu, &props);
    limit = props.limits.maxStorageBufferRange;
    VkDescriptorSetLayoutBinding binding{0,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,
                                         VK_SHADER_STAGE_FRAGMENT_BIT,nullptr};
    VkDescriptorSetLayoutCreateInfo bi{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    bi.bindingCount = 1;
    bi.pBindings = &binding;
    UI_TRY(make(bindings, vkCreateDescriptorSetLayout, device, bi));
    VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,2};
    VkDescriptorPoolCreateInfo pi{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    pi.maxSets = 2;
    pi.poolSizeCount = 1;
    pi.pPoolSizes = &size;
    UI_TRY(make(pool, vkCreateDescriptorPool, device, pi));
    for (auto &p : pages) {
      VkDescriptorSetAllocateInfo ai{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
      ai.descriptorPool = pool;
      ai.descriptorSetCount = 1;
      ai.pSetLayouts = &bindings;
      UI_TRY(vkAllocateDescriptorSets(device, &ai, &p.set));
    }
    VkPushConstantRange range{stages,0,sizeof(UiConstants)};
    VkPipelineLayoutCreateInfo li{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    li.setLayoutCount = li.pushConstantRangeCount = 1;
    li.pSetLayouts = &bindings;
    li.pPushConstantRanges = &range;
    UI_TRY(make(layout, vkCreatePipelineLayout, device, li));
    static const uint32_t vertex[] = {
#include "ui_vert.inc"
    };
    static const uint32_t fragment[] = {
#include "ui_frag.inc"
    };
    VkShaderModuleCreateInfo shader{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
    shader.codeSize = sizeof(vertex);
    shader.pCode = vertex;
    UI_TRY(make(vert, vkCreateShaderModule, device, shader));
    shader.codeSize = sizeof(fragment);
    shader.pCode = fragment;
    UI_TRY(make(frag, vkCreateShaderModule, device, shader));
    VkPipelineShaderStageCreateInfo shaders[2]{};
    for (int i = 0; i < 2; ++i) {
      shaders[i].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
      shaders[i].stage = i ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT;
      shaders[i].module = i ? frag : vert;
      shaders[i].pName = "main";
    }
    VkPipelineVertexInputStateCreateInfo inputs{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo assembly{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    assembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP;
    VkPipelineRasterizationStateCreateInfo raster{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    raster.lineWidth = 1;
    VkPipelineViewportStateCreateInfo view{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    view.viewportCount = view.scissorCount = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineColorBlendAttachmentState color{};
    color.blendEnable = VK_TRUE;
    color.srcColorBlendFactor = color.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
    color.dstColorBlendFactor = color.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    color.colorWriteMask = 15;
    VkPipelineColorBlendStateCreateInfo blend{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    blend.attachmentCount = 1;
    blend.pAttachments = &color;
    VkDynamicState states[] = {VK_DYNAMIC_STATE_VIEWPORT,VK_DYNAMIC_STATE_SCISSOR};
    VkPipelineDynamicStateCreateInfo dynamic{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO};
    dynamic.dynamicStateCount = 2;
    dynamic.pDynamicStates = states;
    VkGraphicsPipelineCreateInfo ci{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    ci.stageCount = 2;
    ci.pStages = shaders;
    ci.pVertexInputState = &inputs;
    ci.pInputAssemblyState = &assembly;
    ci.pViewportState = &view;
    ci.pRasterizationState = &raster;
    ci.pMultisampleState = &ms;
    ci.pColorBlendState = &blend;
    ci.pDynamicState = &dynamic;
    ci.layout = layout;
    ci.renderPass = pass;
    return vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &ci, nullptr, &pipeline);
  }

public:
  void release(VkDevice device) {
    vkDestroyPipeline(device, pipeline, nullptr);
    vkDestroyShaderModule(device, vert, nullptr);
    vkDestroyShaderModule(device, frag, nullptr);
    vkDestroyPipelineLayout(device, layout, nullptr);
    vkDestroyDescriptorPool(device, pool, nullptr);
    vkDestroyDescriptorSetLayout(device, bindings, nullptr);
    for (auto &p : pages) p.release(device);
    *this = {};
  }

  // Only the polled slot can be modified. No pointers into the Java shape cache survive.
  VkResult upload(VkPhysicalDevice gpu, VkDevice device, VkRenderPass pass, unsigned slot,
                  const UiFrame &frame) {
    if (!pipeline) UI_TRY(initialize(gpu, device, pass));
    auto &page = pages[slot];
    VkDeviceSize bytes = frame.atlas.size() * sizeof(uint32_t);
    if (!bytes || bytes > limit) return VK_ERROR_OUT_OF_DEVICE_MEMORY;
    if (page.capacity < bytes) {
      page.release(device);
      VkBufferCreateInfo bi{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
      bi.size = bytes;
      bi.usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;
      UI_TRY(make(page.buffer, vkCreateBuffer, device, bi));
      VkMemoryRequirements req{};
      vkGetBufferMemoryRequirements(device, page.buffer, &req);
      VkPhysicalDeviceMemoryProperties props{};
      vkGetPhysicalDeviceMemoryProperties(gpu, &props);
      VkMemoryAllocateInfo alloc{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
      alloc.allocationSize = req.size;
      constexpr auto flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
      uint32_t index = 0;
      while (index < props.memoryTypeCount &&
             (!(req.memoryTypeBits & (1u << index)) ||
              (props.memoryTypes[index].propertyFlags & flags) != flags)) ++index;
      if (index == props.memoryTypeCount) return VK_ERROR_FEATURE_NOT_PRESENT;
      alloc.memoryTypeIndex = index;
      UI_TRY(make(page.memory, vkAllocateMemory, device, alloc));
      UI_TRY(vkBindBufferMemory(device, page.buffer, page.memory, 0));
      VkDescriptorBufferInfo buffer{page.buffer,0,bytes};
      VkWriteDescriptorSet write{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};
      write.dstSet = page.set;
      write.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
      write.descriptorCount = 1;
      write.pBufferInfo = &buffer;
      vkUpdateDescriptorSets(device, 1, &write, 0, nullptr);
      page.capacity = bytes;
    }
    void *address = nullptr;
    UI_TRY(vkMapMemory(device, page.memory, 0, bytes, 0, &address));
    std::memcpy(address, frame.atlas.data(), bytes);
    vkUnmapMemory(device, page.memory);
    return VK_SUCCESS;
  }
#undef UI_TRY

  void encode(VkCommandBuffer cmd, const UiFrame &frame, VkExtent2D extent,
              unsigned turns, unsigned slot) const {
    VkViewport view{0,0,float(extent.width),float(extent.height),0,1};
    vkCmdSetViewport(cmd, 0, 1, &view);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, 1,
                            &pages[slot].set, 0, nullptr);
    int w = frame.header.viewport_w_px, h = frame.header.viewport_h_px;
    for (const Draw &draw : frame.draws) {
      Rect r = rotate(draw.clip, w, h, turns);
      VkRect2D clip{{r.x,r.y},{uint32_t(r.w),uint32_t(r.h)}};
      vkCmdSetScissor(cmd, 0, 1, &clip);
      UiConstants pc = draw.data;
      pc.viewport[0] = float(w);
      pc.viewport[1] = float(h);
      pc.turns = turns;
      vkCmdPushConstants(cmd, layout, stages, 0, sizeof(pc), &pc);
      vkCmdDraw(cmd, 4, 1, 0, 0);
    }
  }
};
} // namespace nb
