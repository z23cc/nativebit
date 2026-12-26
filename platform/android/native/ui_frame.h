#pragma once
#include "nb_wire.h"
#include "rotation.h"
#include <vector>

namespace nb {
struct UiConstants {
  NbQuad quad;
  float viewport[2];
  uint32_t turns, kind; // quad, R8, R8 plus premultiplied BGRA8
  uint32_t mask, color;
  float opacity;
};
static_assert(sizeof(UiConstants) == 92);

struct Draw {
  UiConstants data{};
  Rect clip;
};

struct UiFrame {
  NbFrameHeader header{};
  std::vector<Draw> draws;
  std::vector<uint32_t> atlas;
};

// Non-null only during the native -> Java -> Vulkan synchronous submit.
const UiFrame *submittedFrame();
} // namespace nb
