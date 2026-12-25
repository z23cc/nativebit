#include "../nb_win_render_internal.h"
#include <chrono>
#include <d3d11sdklayers.h>
#include <filesystem>
#include <fstream>
#include "../../../common/nb_strokes.h"
#include "../../../common/tests/backdrop_blur_pixels.h"
#include "../../../common/tests/line_end_blanks.h"
// WARP rounds the same blend one step up or down at another place of the target.
#define NB_TT_STEPS 1
#include "../../../common/tests/turn_pixels.h"
#include "../../../common/tests/shadow_pixels.h"
#include "../../../common/tests/group_pixels.h"
#include "../../../common/tests/curve_pixels.h"
#include "../../../common/tests/ink_pixels.h"
#include "../../../common/tests/matrix_pixels.h"
extern "C" int64_t nb_test_offscreen(int64_t, int, int, bool);
extern "C" int nb_test_float_scene(int64_t, uint16_t *);
extern "C" bool nb_test_float_pixel(int64_t, int, int, uint16_t *);
extern "C" uint64_t nb_host_linear(int64_t, int, int, const uint16_t *, int);
#include "../../../common/tests/damage_pixels.h"

#include "image_fixtures.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <memory>
#include <ole2.h>
#include <thread>

extern int32_t nb_win_test_tsf_accepts;
extern int32_t nb_win_test_uia_accepts;
extern std::atomic<int32_t> nb_win_test_surface_changes;

static uint64_t nb_dt_area(int64_t target) {
  uint64_t counts[5]{};
  return nb_win_test_damage(target, counts) ? counts[3] : 0;
}

namespace {

constexpr int32_t kWidth = 160;
constexpr int32_t kHeight = 120;
// WARP draws a blur it is sent, but does not offer it.
constexpr uint32_t kWarpCaps = NB_CAP_ALL & ~NB_CAP_BACKDROP_BLUR;

void require(bool value, const char *condition, int line) {
  if (!value) {
    std::fprintf(stderr, "WIN_RENDER_DWRITE_TEST_FAIL line=%d %s\n", line, condition);
    std::exit(EXIT_FAILURE);
  }
}

#define CHECK(condition) require((condition), #condition, __LINE__)

constexpr uint32_t rgba(uint32_t r, uint32_t g, uint32_t b, uint32_t a = 255) {
  return r | (g << 8U) | (b << 16U) | (a << 24U);
}

uint32_t bits(float f) {
  uint32_t result;
  std::memcpy(&result, &f, sizeof(result));
  return result;
}

void pixel(int64_t target, int32_t x, int32_t y, uint32_t expected) {
  uint32_t actual = nb_host_offscreen_read_pixel(target, x, y);
  if (actual == expected) {
    return;
  }
  uint32_t reference = expected;
  for (int i = 0; i < 4; ++i) {
    const int delta = static_cast<int>(actual & 255U) - static_cast<int>(reference & 255U);
    if (std::abs(delta) > 2) {
      std::fprintf(stderr, "pixel (%d,%d) got %08X expected %08X\n", x, y,
                   static_cast<unsigned>(nb_host_offscreen_read_pixel(target, x, y)),
                   static_cast<unsigned>(expected));
      CHECK(std::abs(delta) <= 2);
    }
    actual >>= 8U;
    reference >>= 8U;
  }
}

template <typename T> void append(std::vector<uint8_t> &out, const T &value) {
  const size_t offset = out.size();
  out.resize(offset + sizeof(value));
  std::memcpy(out.data() + offset, &value, sizeof(value));
}

std::vector<uint8_t> base_packet(uint32_t clear, std::initializer_list<NbCmdWire> commands,
                                 std::initializer_list<NbQuad> quads, float scale = 1.0f) {
  NbFrameHeader h{};
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1;
  h.frame_id = 42;
  h.clear_rgba = clear;
  h.viewport_w_px = kWidth;
  h.viewport_h_px = kHeight;
  h.scale_factor = scale;
  h.cmd_count = static_cast<uint32_t>(commands.size());
  h.quad_count = static_cast<uint32_t>(quads.size());
  h.cmd_offset = static_cast<uint32_t>(sizeof(h));
  h.quad_offset = h.cmd_offset + h.cmd_count * static_cast<uint32_t>(sizeof(NbCmdWire));
  h.total_bytes = h.quad_offset + h.quad_count * static_cast<uint32_t>(sizeof(NbQuad));
  std::vector<uint8_t> packet;
  append(packet, h);
  for (const auto &cmd : commands) {
    append(packet, cmd);
  }
  for (const auto &quad : quads) {
    append(packet, quad);
  }
  return packet;
}

std::vector<uint8_t> sidecar(uint32_t caps, uint32_t epoch,
                             std::initializer_list<NbSidecarEntry> entries) {
  NbSidecarHeader h{};
  h.magic = NB_SIDECAR_MAGIC;
  h.version = NB_SIDECAR_VERSION;
  h.frame_id = 42;
  h.required_caps = caps;
  h.icon_epoch = epoch;
  h.entry_count = static_cast<uint32_t>(entries.size());
  h.total_bytes = static_cast<uint32_t>(sizeof(h) + entries.size() * sizeof(NbSidecarEntry));
  std::vector<uint8_t> extra;
  append(extra, h);
  for (const auto &entry : entries) {
    append(extra, entry);
  }
  return extra;
}

int32_t length(const std::vector<uint8_t> &bytes) { return static_cast<int32_t>(bytes.size()); }

int32_t submit(int64_t target, const std::vector<uint8_t> &bytes) {
  return nb_host_offscreen_submit(target, bytes.data(), length(bytes));
}

int32_t submit(int64_t target, const std::vector<uint8_t> &bytes,
               const std::vector<uint8_t> &extra) {
  return nb_host_offscreen_submit_ext(target, bytes.data(), length(bytes), extra.data(),
                                      length(extra));
}

NbQuad quad(float x, float y, float w, float h, uint32_t color, float radius = 0.0f) {
  NbQuad q{};
  q.x = x;
  q.y = y;
  q.w = w;
  q.h = h;
  q.fill_rgba = color;
  q.r_tl = q.r_tr = q.r_br = q.r_bl = radius;
  return q;
}

NbCmdWire draw_quads(uint32_t start, uint32_t count = 1) {
  return {NB_CMD_DRAW_QUAD_RANGE, start, count, 0, 0, 0, 0, 0};
}

NbCmdWire push_clip(uint32_t x, uint32_t y, uint32_t w, uint32_t h) {
  return {NB_CMD_PUSH_CLIP, x, y, w, h, 0, 0, 0};
}

NbCmdWire pop_clip() { return {NB_CMD_POP_CLIP, 0, 0, 0, 0, 0, 0, 0}; }

std::vector<uint8_t> fixture() {
  auto rounded = quad(16, 16, 64, 40, rgba(220, 88, 40), 12);
  rounded.shadow_rgba = rgba(0, 0, 0, 128);
  rounded.shadow_blur = 4;
  rounded.shadow_offset_x = 6;
  auto blend = quad(48, 36, 48, 32, rgba(16, 144, 240, 128));
  blend.shadow_rgba = rgba(0, 0, 0, 128);
  blend.shadow_offset_y = 4.5f;
  return base_packet(
      rgba(34, 54, 78),
      {draw_quads(0, 2), push_clip(16, 80, 36, 20), draw_quads(2), pop_clip(), draw_quads(3)},
      {rounded, blend, quad(16, 80, 60, 20, rgba(40, 180, 100)),
       quad(16, 104, 16, 12, rgba(200, 170, 30))});
}

void test_nbfp(int64_t target) {
  const auto bytes = fixture();
  CHECK(submit(target, bytes) == NB_SUBMIT_ACCEPTED);
  pixel(target, 150, 110, rgba(34, 54, 78));
  pixel(target, 32, 30, rgba(220, 88, 40));
  pixel(target, 16, 16, rgba(34, 54, 78));
  pixel(target, 56, 44, rgba(162, 120, 178));
  pixel(target, 86, 30, rgba(29, 47, 69));
  pixel(target, 95, 72, rgba(29, 46, 68));
  pixel(target, 51, 88, rgba(40, 180, 100));
  pixel(target, 52, 88, rgba(34, 54, 78));
  pixel(target, 20, 108, rgba(200, 170, 30));

  auto malformed = bytes;
  malformed[offsetof(NbFrameHeader, reserved)] = 1;
  CHECK(submit(target, malformed) == NB_SUBMIT_RETRY);
  pixel(target, 32, 30, rgba(220, 88, 40));

  const auto edge =
      base_packet(0, {draw_quads(0)}, {quad(24.5f, 24, 20, 20, rgba(255, 0, 0, 128))});
  CHECK(submit(target, edge) == NB_SUBMIT_ACCEPTED);
  pixel(target, 23, 30, 0);
  pixel(target, 24, 30, rgba(137, 0, 0, 64));
  pixel(target, 25, 30, rgba(188, 0, 0, 128));
}

void test_png(int64_t target) {
  wchar_t directory[MAX_PATH]{};
  wchar_t filename[MAX_PATH]{};
  const DWORD size = GetTempPathW(MAX_PATH, directory);
  CHECK(size != 0 && size < MAX_PATH);
  CHECK(GetTempFileNameW(directory, L"nbw", 0, filename) != 0);
  std::array<char, MAX_PATH * 4> path{};
  const int chars = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, filename, -1, path.data(),
                                        static_cast<int>(path.size()), nullptr, nullptr);
  const int32_t saved =
      chars > 1 ? nb_host_offscreen_save_png(target, reinterpret_cast<const uint8_t *>(path.data()),
                                             chars - 1)
                : 0;
  const HANDLE file = CreateFileW(filename, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
  std::array<uint8_t, 8> signature{};
  DWORD read = 0;
  if (file != INVALID_HANDLE_VALUE) {
    ReadFile(file, signature.data(), static_cast<DWORD>(signature.size()), &read, nullptr);
    CloseHandle(file);
  }
  DeleteFileW(filename);
  constexpr std::array<uint8_t, 8> png{137, 'P', 'N', 'G', 13, 10, 26, 10};
  CHECK(saved == 1 && read == signature.size() && signature == png);
}

std::vector<uint8_t> fill_sidecar(const NbSidecarEntry &entry,
                                  const std::vector<NbSidecarStop> &stops,
                                  uint32_t caps = NB_CAP_BOX_FILL) {
  auto extra = sidecar(caps, 0, {entry});
  for (const auto &stop : stops) {
    append(extra, stop);
  }
  NbSidecarHeader header{};
  std::memcpy(&header, extra.data(), sizeof(header));
  header.stop_count = static_cast<uint32_t>(stops.size());
  header.total_bytes = static_cast<uint32_t>(extra.size());
  std::memcpy(extra.data(), &header, sizeof(header));
  return extra;
}

// Two stops at one place are a jump, alone, first or last. The same list is in
// `metal_tests/box_fill_wbtest.mbt` and `bench/web/render.mjs`.
void test_fill_jumps(int64_t target) {
  const auto base = base_packet(0xffffffffU, {draw_quads(0)}, {quad(8, 8, 32, 32, 0)});
  const uint32_t red = rgba(255, 0, 0), green = rgba(0, 255, 0), blue = rgba(0, 0, 255);
  const std::vector<NbSidecarStop> jumps[] = {
      {{0.5f, red}, {0.5f, blue}},
      {{0.5f, red}, {0.5f, blue}, {1.0f, green}},
      {{0.0f, green}, {0.5f, red}, {0.5f, blue}},
  };
  const NbSidecarEntry shapes[] = {
      {0, NB_EXT_FILL_QUAD, {NB_FILL_LINEAR, 0, bits(0.5f), bits(1.0f / 32)}},
      {0, NB_EXT_FILL_QUAD, {NB_FILL_RADIAL, 0, 0, 0, 0, bits(1.0f / 16), bits(1.0f / 16)}},
      {0, NB_EXT_FILL_QUAD, {NB_FILL_CONIC, 0, 0}},
  };
  const int points[][2] = {{2, 9}, {14, 9}, {17, 9}, {29, 9}, {20, 22}, {11, 22}};
  for (auto entry : shapes) {
    const uint32_t shape = entry.p[0];
    for (int n = 0; n < 3; ++n) {
      entry.p[0] = shape | static_cast<uint32_t>(jumps[n].size()) << 8U;
      CHECK(submit(target, base, fill_sidecar(entry, jumps[n])) == NB_SUBMIT_ACCEPTED);
      for (const auto &point : points) {
        const double dx = point[0] - 15.5, dy = point[1] - 15.5;
        double t = 0.5 + dx / 32;
        if (shape == NB_FILL_RADIAL) {
          t = std::hypot(dx, dy) / 16;
        } else if (shape == NB_FILL_CONIC) {
          t = std::atan2(dx, -dy) / (2 * std::acos(-1.0));
          t -= std::floor(t);
        }
        const auto level = [](double v) {
          return static_cast<uint32_t>(std::round(255 * std::clamp(v, 0.0, 1.0)));
        };
        const uint32_t after = n == 1 ? rgba(0, level(2 * t - 1), level(2 - 2 * t)) : blue;
        const uint32_t before = n == 2 ? rgba(level(2 * t), level(1 - 2 * t), 0) : red;
        pixel(target, 8 + point[0], 8 + point[1], t >= 0.5 ? after : before);
      }
    }
  }
}

void test_box_fill(int64_t target) {
  const auto base = base_packet(0xffffffffU, {draw_quads(0)}, {quad(8, 8, 32, 32, 0, 10)});
  const NbSidecarEntry entries[] = {
      {0, NB_EXT_FILL_QUAD, {0x200U | NB_FILL_LINEAR, 0, bits(0.5f), bits(1.0f / 32)}},
      {0, NB_EXT_FILL_QUAD, {0x200U | NB_FILL_RADIAL, 0, 0, bits(2), bits(-2),
                             bits(1.0f / 32), bits(1.0f / 16)}},
      {0, NB_EXT_FILL_QUAD, {0x200U | NB_FILL_CONIC, 0, bits(-0.0625f)}},
      {0, NB_EXT_FILL_QUAD, {0x200U | NB_FILL_STRIPES, 0, 0, bits(3), bits(8)}},
  };
  for (const auto &entry : entries) {
    auto extra = fill_sidecar(entry, {{0.0f, rgba(255, 0, 0)}, {1.0f, rgba(0, 0, 255)}});
    CHECK(submit(target, base, extra) == NB_SUBMIT_ACCEPTED);
    pixel(target, 8, 8, 0xffffffffU);
    for (int x : {14, 17, 23, 30, 33}) {
      for (int y : {15, 21, 26, 32}) {
        const double dx = x - 23.5, dy = y - 23.5;
        double t = 0;
        switch (entry.p[0] & 255U) {
        case NB_FILL_LINEAR:
          t = 0.5 + dx / 32;
          break;
        case NB_FILL_RADIAL:
          t = std::hypot((dx - 2) / 32, (dy + 2) / 16);
          break;
        case NB_FILL_CONIC:
          t = std::atan2(dx, -dy) / (2 * std::acos(-1.0)) - 0.0625;
          t -= std::floor(t);
          break;
        case NB_FILL_STRIPES: {
          const double u = (dx + dy) / std::sqrt(2.0);
          for (double k = -16; k <= 16; k += 8)
            t += std::max(0.0, std::min(u + 0.5, k + 3) - std::max(u - 0.5, k));
          break;
        }
        }
        t = std::clamp(t, 0.0, 1.0);
        pixel(target, x, y, rgba(static_cast<uint32_t>(std::round(255 * (1 - t))), 0,
                                 static_cast<uint32_t>(std::round(255 * t))));
      }
    }
    // The header and the order of the entries answer as for every kind, a broken fill for good.
    const auto refused = [&](uint32_t at, uint32_t word, int32_t answer) {
      auto invalid = extra;
      std::memcpy(invalid.data() + at, &word, sizeof(word));
      CHECK(submit(target, base, invalid) == answer);
    };
    const uint32_t bad_header[][2] = {{12, 0}, {24, 95}, {28, 3}, {32, 1}};
    for (const auto &change : bad_header) {
      refused(change[0], change[1], NB_SUBMIT_RETRY);
    }
    const uint32_t bad_fill[][2] = {
        {40, 0x204}, {40, 0x100}, {44, 1}, {48, 0x7fc00000U}, {52, 0x7f800000U},
        {68, 1}, {80, 0x7fc00000U}, {88, bits(-1)},
    };
    for (const auto &change : bad_fill) {
      refused(change[0], change[1], NB_SUBMIT_UNSUPPORTED_FEATURE);
    }
    if ((entry.p[0] & 255U) == NB_FILL_STRIPES) {
      refused(80, bits(-1), NB_SUBMIT_UNSUPPORTED_FEATURE);
      refused(80, bits(0.5f), NB_SUBMIT_UNSUPPORTED_FEATURE);
      refused(88, bits(0.5f), NB_SUBMIT_UNSUPPORTED_FEATURE);
      refused(88, bits(2), NB_SUBMIT_UNSUPPORTED_FEATURE);
    }
    CHECK(submit(target, base,
                 fill_sidecar(entry, {{0.0f, 0}, {1.0f, 0}, {1.0f, 0}})) ==
          NB_SUBMIT_UNSUPPORTED_FEATURE);
    extra.pop_back();
    CHECK(submit(target, base, extra) == NB_SUBMIT_RETRY);
  }
}

std::vector<uint8_t> stroke_sidecar(const std::vector<NbStroke> &strokes, float x, float y,
                                    float zoom, uint32_t opacity = 65535,
                                    float zoom_y = 0) {
  auto extra = sidecar(NB_CAP_STROKES, 0,
                       {{0, NB_EXT_STROKES,
                         {static_cast<uint32_t>(strokes.size()), 0, bits(x), bits(y), bits(zoom),
                          bits(zoom_y > 0 ? zoom_y : zoom), opacity}}});
  for (const auto &stroke : strokes) {
    append(extra, stroke);
  }
  NbSidecarHeader header{};
  std::memcpy(&header, extra.data(), sizeof(header));
  header.stop_count = static_cast<uint32_t>(strokes.size()) * NB_STROKE_SLOTS;
  header.total_bytes = static_cast<uint32_t>(extra.size());
  std::memcpy(extra.data(), &header, sizeof(header));
  return extra;
}

struct StrokeSample {
  double x, y, half, along;
};

// The rows of `metal_tests/stroke_wbtest.mbt`, which says what they are.
struct StrokeShape {
  const char *name;
  float v[20];
};
const StrokeShape kStrokeShapes[] = {
  // stroke shapes begin
  {"loop", {48, 50, 18, 14, 78, 14, 48, 50, 8, 8, 0, 0, 0, 0, 34, 18, 61, 53, 416, 630}},
  {"tapered loop", {48, 50, 18, 14, 78, 14, 48, 50, 8, 0, 0, 0, 0, 0, 35, 20, 58, 53, 189, 359}},
  {"narrow bend", {40, 55, 40, -245, 50, -45, 50, 55, 4, 4, 0, 0, 0, 0, 37, 0, 52, 55, 294, 546}},
  {"flat line", {20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 0, 0, 0, 0, 18, 23, 72, 46, 494, 723}},
  {"round line", {20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 0, 0, 0, 1, 13, 23, 77, 46, 589, 852}},
  {"one long dash", {20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 1000, 1, 0, 0, 18, 23, 72, 46, 494, 721}},
  {"flat point", {40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 12, 12, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}},
  {"round point", {40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 12, 12, 0, 0, 0, 1, 33, 23, 47, 37, 87, 147}},
  {"short head", {30, 30, 31, 30.5, 32, 31.5, 33, 32, 30, 0, 0, 0, 0, 0, 22, 15, 38, 44, 30, 100}},
  // stroke shapes end
};

// Every pixel by its distance to the curve. The same scene is in `metal_tests/stroke_wbtest.mbt` and
// `bench/web/render.mjs`.
void test_strokes(int64_t target) {
  const uint32_t red = rgba(255, 0, 0), green = rgba(0, 255, 0), blue = rgba(0, 0, 255);
  const uint32_t white = 0xffffffffU;
  const auto width = static_cast<float>(kWidth), height = static_cast<float>(kHeight);
  const auto base = base_packet(white, {draw_quads(0)}, {quad(0, 0, width, height, 0)});
  const std::vector<NbStroke> strokes{
      {{10, 14, 50, 14, 50, 58, 80, 58}, {3, 3}, 0, 0, 0, blue, 0, 0},
      {{80, 58, 83, 58, 86, 58, 89, 58}, {10, 0}, 0, 0, 0, blue, 0, 0},
      {{10, 62, 10, 40, 24, 30, 40, 40}, {2, 9}, 0, 0, 0, green, 0, 0},
      {{50, 8, 62, 8, 74, 8, 86, 8}, {4, 4}, 6, 5, 2, red, 0, 0},
      {{66, 26, 78, 20, 90, 24, 86, 36}, {8, 8}, 0, 0, 0, green, NB_STROKE_ROUND_ENDS, 0},
  };
  constexpr int kSamples = 600;
  std::vector<uint8_t> image(static_cast<size_t>(kWidth) * kHeight * 4);
  const auto read = [&] {
    const auto size = static_cast<int32_t>(image.size());
    CHECK(nb_host_offscreen_read_rgba(target, image.data(), size) == size);
  };
  const float views[][3] = {
      {1, 0, 0}, {0.25f, 20, 10}, {8, -300, -200}, {8, -560, -400}, {8, -400, -20}};
  for (const auto &view : views) {
    const double zoom = static_cast<double>(view[0]);
    CHECK(submit(target, base, stroke_sidecar(strokes, view[1], view[2], view[0])) ==
          NB_SUBMIT_ACCEPTED);
    read();
    std::vector<std::vector<StrokeSample>> samples;
    for (const auto &s : strokes) {
      std::vector<StrokeSample> list;
      double along = 0, last_x = 0, last_y = 0;
      for (int i = 0; i <= kSamples; ++i) {
        const double t = static_cast<double>(i) / kSamples, u = 1 - t;
        const auto at = [&](int k) {
          return u * u * u * static_cast<double>(s.p[k]) +
                 3 * u * u * t * static_cast<double>(s.p[k + 2]) +
                 3 * u * t * t * static_cast<double>(s.p[k + 4]) +
                 t * t * t * static_cast<double>(s.p[k + 6]);
        };
        const double x = at(0), y = at(1);
        along += i == 0 ? 0.0 : std::hypot(x - last_x, y - last_y);
        last_x = x;
        last_y = y;
        const double half = zoom / 2 * (static_cast<double>(s.width[0]) * u +
                                        static_cast<double>(s.width[1]) * t);
        list.push_back({x * zoom + static_cast<double>(view[1]),
                        y * zoom + static_cast<double>(view[2]),
                        s.width[0] == s.width[1] ? std::max(half, 0.5) : half, along});
      }
      samples.push_back(std::move(list));
    }
    size_t inside = 0, ink = 0;
    for (int py = 0; py < kHeight; ++py) {
      for (int px = 0; px < kWidth; ++px) {
        uint32_t got = 0;
        std::memcpy(&got, image.data() + static_cast<size_t>(py * kWidth + px) * 4, 4);
        ink += got != white ? 1U : 0U;
        uint32_t want = white;
        bool sure = true;
        for (size_t n = 0; n < strokes.size(); ++n) {
          const auto &s = strokes[n];
          double best = 1e9;
          int near_to = 0;
          for (int i = 0; i <= kSamples; ++i) {
            const auto &p = samples[n][static_cast<size_t>(i)];
            const double d = std::hypot(p.x - px - 0.5, p.y - py - 0.5) - p.half;
            if (d < best) {
              best = d;
              near_to = i;
            }
          }
          // The circles of a taper reach a little over its slanted sides.
          const double margin =
              1 + 0.08 * std::abs(static_cast<double>(s.width[0] - s.width[1])) * zoom;
          if (best > margin) {
            continue;
          }
          const bool flat = s.ends != NB_STROKE_ROUND_ENDS;
          if (best > -margin || (flat && (near_to < 18 || near_to > kSamples - 18))) {
            sure = false;
            continue;
          }
          if (s.dash > 0) {
            const double dash = static_cast<double>(s.dash);
            const double period = dash + static_cast<double>(s.gap);
            const double u = std::fmod(samples[n][static_cast<size_t>(near_to)].along +
                                           static_cast<double>(s.phase), period);
            if (std::min({u, std::abs(u - dash), period - u}) * zoom < 1.2) {
              sure = false;
              continue;
            }
            if (u > dash) {
              continue;
            }
          }
          want = s.rgba;
          sure = true;
        }
        if (sure) {
          inside += want != white ? 1U : 0U;
          for (unsigned shift = 0; shift < 32; shift += 8) {
            const int delta = static_cast<int>(got >> shift & 255U) -
                              static_cast<int>(want >> shift & 255U);
            if (std::abs(delta) > 2) {
              std::fprintf(stderr, "stroke at zoom %g (%d,%d) got %08X expected %08X\n", zoom, px,
                           py, static_cast<unsigned>(got), static_cast<unsigned>(want));
              CHECK(std::abs(delta) <= 2);
            }
          }
        }
      }
    }
    CHECK(ink > 20 && (zoom < 1 || inside > 20));
  }

  // The seam of two joined strokes in the middle of a pixel is covered once.
  const uint32_t half = rgba(0, 0, 0, 128);
  const auto line = [&](float x0, float x1, uint32_t ends) {
    const float third = (x1 - x0) / 3;
    return NbStroke{{x0, 20, x0 + third, 20, x1 - third, 20, x1, 20}, {8, 8}, 0, 0, 0, half, ends, 0};
  };
  CHECK(submit(target, base, stroke_sidecar({line(10, 40.5f, 2), line(40.5f, 80, 1)}, 0, 0, 1)) ==
        NB_SUBMIT_ACCEPTED);
  for (int x = 11; x < 79; ++x) {
    pixel(target, x, 20, rgba(187, 187, 187));
  }
  CHECK(submit(target, base, stroke_sidecar({line(10, 40, 0)}, 0, 0, 1, 32768)) ==
        NB_SUBMIT_ACCEPTED);
  pixel(target, 20, 20, rgba(225, 225, 225));

  const uint32_t black = rgba(0, 0, 0);
  for (const auto &shape : kStrokeShapes) {
    const float *v = shape.v;
    const NbStroke stroke{{v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]}, {v[8], v[9]}, v[10],
                          v[11], v[12], black, v[13] == 1 ? NB_STROKE_ROUND_ENDS : 0U, 0};
    CHECK(submit(target, base, stroke_sidecar({stroke}, 0, 0, 1)) == NB_SUBMIT_ACCEPTED);
    read();
    int full = 0, ink = 0;
    bool inside = true;
    for (int y = 0; y < kHeight; ++y) {
      for (int x = 0; x < kWidth; ++x) {
        const int got = image[static_cast<size_t>(y * kWidth + x) * 4];
        full += got == 0 ? 1 : 0;
        if (got < 250) {
          ++ink;
          const auto px = static_cast<float>(x), py = static_cast<float>(y);
          inside = inside && px >= v[14] && py >= v[15] && px <= v[16] && py <= v[17];
        }
      }
    }
    const bool good =
        inside && static_cast<float>(full) >= v[18] && static_cast<float>(ink) <= v[19];
    if (!good) {
      std::fprintf(stderr, "stroke shape %s: %d black, %d with ink, %s its box\n", shape.name, full,
                   ink, inside ? "within" : "outside of");
    }
    CHECK(good);
  }
  // Dashes are lengths in units: twice as wide is twice as long, in one piece and in two.
  const auto dashed = [&](float x0, float x1, float phase, uint32_t ends) {
    const float third = (x1 - x0) / 3;
    return NbStroke{{x0, 20, x0 + third, 20, x1 - third, 20, x1, 20}, {4, 4}, 6, 4, phase, black,
                    ends, 0};
  };
  for (const auto &list : {std::vector<NbStroke>{dashed(0, 40, 0, 0)},
                           std::vector<NbStroke>{dashed(0, 15, 0, 2), dashed(15, 40, 5, 1)}}) {
    CHECK(submit(target, base, stroke_sidecar(list, 0, 0, 2, 65535, 1)) == NB_SUBMIT_ACCEPTED);
    for (int x = 1; x < 79; ++x) {
      pixel(target, x, 20, x % 20 < 12 ? black : white);
    }
  }

  // As `bad_strokes` of `stroke_test.mbt`: the dashed stroke is the fourth record.
  const auto extra = stroke_sidecar(strokes, 0, 0, 1);
  const uint32_t nan = 0x7fc00000U, minus = 0xbf800000U;
  const uint32_t refused[][2] = {
      {10, 0},     {10, 6},           {10, 65537},         {10, 0xffffffffU}, {11, 1},
      {12, nan},   {13, 0x7f800000U}, {14, 0},             {15, minus},       {16, 65536},
      {17, 1},     {18, 1},           {19, 1},             {20, nan},         {27, 0xff800000U},
      {23, 0x501502f9U},              {28, minus},         {29, 0x7f800000U}, {30, 0x3f800000U},
      {32, 0x3f800000U},              {34, 5},             {35, 1},           {78, minus},
      {79, 0},     {80, 0x41800000U}, {77, 0x3f800000U},
      {50, 4},     {82, 4},
  };
  for (const auto &change : refused) {
    auto invalid = extra;
    std::memcpy(invalid.data() + change[0] * 4, &change[1], 4);
    CHECK(submit(target, base, invalid) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  }
  for (const uint32_t slots : {31U, 33U}) {
    auto invalid = extra;
    std::memcpy(invalid.data() + 28, &slots, 4);
    CHECK(submit(target, base, invalid) == NB_SUBMIT_RETRY);
  }
}

void test_icon(int64_t app, int64_t target) {
  std::array<uint8_t, 36 * 36> coverage;
  coverage.fill(128);
  uint32_t epoch = 0;
  const uint32_t icon = nb_host_register_r8_icon(app, 36, 36, coverage.data(),
                                                 static_cast<int32_t>(coverage.size()), &epoch);
  const uint32_t second = nb_host_register_r8_icon(app, 36, 36, coverage.data(),
                                                   static_cast<int32_t>(coverage.size()), nullptr);
  CHECK(icon != 0 && second != 0 && epoch == nb_host_app_icon_epoch(app));
  const auto bytes =
      base_packet(0, {push_clip(20, 20, 32, 32), draw_quads(0), pop_clip(), draw_quads(1)},
                  {quad(20, 20, 32, 32, 0), quad(66, 20, 32, 32, 0)});
  const NbSidecarEntry clip{
      0,
      NB_EXT_ROUNDED_CLIP,
      {bits(20), bits(20), bits(32), bits(32), bits(12), bits(12), bits(12), bits(12), 0, 0}};
  const NbSidecarEntry first_draw{1, NB_EXT_ICON_QUAD, {icon, rgba(0, 255, 0), 65535}};
  const NbSidecarEntry second_draw{3, NB_EXT_ICON_QUAD, {second, rgba(255, 0, 0), 65535}};
  const auto extra =
      sidecar(NB_CAP_ROUNDED_CLIP | NB_CAP_R8_ICON_ATLAS, epoch, {clip, first_draw, second_draw});
  const auto evictions = nb_host_app_atlas_evictions(app);
  CHECK(submit(target, bytes, extra) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_app_atlas_evictions(app) > evictions);
  pixel(target, 20, 20, 0);
  pixel(target, 32, 32, rgba(0, 188, 0, 128));
  pixel(target, 78, 32, rgba(188, 0, 0, 128));

  auto unsupported = extra;
  unsupported[offsetof(NbSidecarHeader, version)] = 2;
  CHECK(submit(target, bytes, unsupported) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  auto invalid = sidecar(NB_CAP_R8_ICON_ATLAS, epoch, {first_draw, first_draw});
  CHECK(submit(target, bytes, invalid) == NB_SUBMIT_RETRY);
  CHECK(nb_host_app_bump_icon_epoch(app) != epoch);
  CHECK(submit(target, bytes, extra) == NB_SUBMIT_NEED_ICON_REFRESH);
  pixel(target, 32, 32, rgba(0, 188, 0, 128));
}

void test_surface(int64_t app, int64_t target, uint32_t (&ref)[2]) {
  CHECK(nb_host_surface_create(app, 2, 1, NB_SURFACE_STORAGE_SHARED, ref) == 1);
  const std::array<uint8_t, 8> red_edge{0, 0, 255, 255, 0, 255, 0, 0};
  const int32_t changes = nb_win_test_surface_changes.load();
  CHECK(nb_host_surface_upload_bgra8(app, ref[0], ref[1], red_edge.data(), 8, 2, 1, 8) == 1);
  CHECK(nb_win_test_surface_changes == changes + 1);
  const auto bytes = base_packet(0, {draw_quads(0)}, {quad(16, 16, 17, 16, 0)});
  const NbSidecarEntry draw{0, NB_EXT_SURFACE_QUAD, {ref[0], ref[1], 65535, 0x100}};
  const auto extra = sidecar(NB_CAP_OFFSCREEN_SURFACE, 0, {draw});
  CHECK(submit(target, bytes, extra) == NB_SUBMIT_ACCEPTED);
  pixel(target, 17, 24, rgba(255, 0, 0));
  pixel(target, 24, 24, rgba(188, 0, 0, 128));
  pixel(target, 32, 24, 0);
  pixel(target, 33, 24, 0);

  int32_t before[6]{};
  CHECK(nb_host_surface_debug_state(app, ref[0], ref[1], before) == 1);
  CHECK(before[0] >= 0 && before[0] < 3 && before[1] == -1);
  const auto revision = nb_host_surface_revision(app, ref[0], ref[1]);
  nb_win_test_set_force_surface_busy(app, ref[0], ref[1], 7);
  CHECK(nb_host_surface_upload_bgra8(app, ref[0], ref[1], red_edge.data(), 8, 2, 1, 8) == 0);
  CHECK(nb_host_surface_revision(app, ref[0], ref[1]) == revision);
  CHECK(nb_win_test_surface_changes == changes + 1);
  int32_t after[6]{};
  CHECK(nb_host_surface_debug_state(app, ref[0], ref[1], after) == 1);
  CHECK(after[0] == before[0] && after[1] == -1 && after[5] == before[5]);
  CHECK(submit(target, bytes, extra) == NB_SUBMIT_ACCEPTED);
  pixel(target, 24, 24, rgba(188, 0, 0, 128));
  nb_win_test_set_force_surface_busy(app, ref[0], ref[1], 0);
  CHECK(nb_host_surface_upload_bgra8(app, ref[0], ref[1], red_edge.data(), 8, 2, 1, 8) == 1);
  CHECK(nb_host_surface_debug_state(app, ref[0], ref[1], after) == 1 && after[0] != before[0]);
}

// A tile goes over the box again and again from its top left, pixel for pixel.
void test_surface_tile(int64_t app, int64_t target) {
  uint32_t ref[2]{};
  CHECK(nb_host_surface_create(app, 3, 2, NB_SURFACE_STORAGE_SHARED, ref) == 1);
  constexpr uint32_t colors[] = {rgba(10, 200, 30),  rgba(250, 0, 90), rgba(0, 0, 255),
                                 rgba(77, 140, 210), rgba(33, 66, 99), rgba(255, 255, 255)};
  std::array<uint8_t, 24> bgra{};
  for (size_t i = 0; i < 6; ++i) {
    for (size_t c = 0; c < 4; ++c) {
      bgra[4 * i + c] = static_cast<uint8_t>(colors[i] >> (c == 3 ? 24 : 16 - 8 * c));
    }
  }
  CHECK(nb_host_surface_upload_bgra8(app, ref[0], ref[1], bgra.data(), 24, 3, 2, 12) == 1);
  const auto bytes = base_packet(0, {draw_quads(0)}, {quad(16, 11, 17, 9, 0)});
  const auto side = [&](uint32_t fit, uint32_t caps) {
    const NbSidecarEntry draw{0, NB_EXT_SURFACE_QUAD, {ref[0], ref[1], 65535, 0x100U | fit}};
    return sidecar(caps, 0, {draw});
  };
  constexpr uint32_t caps = NB_CAP_OFFSCREEN_SURFACE | NB_CAP_SURFACE_TILE;
  CHECK(submit(target, bytes, side(NB_SURFACE_FIT_TILE, caps)) == NB_SUBMIT_ACCEPTED);
  for (int y = 11; y < 20; ++y) {
    for (int x = 16; x < 33; ++x) {
      pixel(target, x, y, colors[(y - 11) % 2 * 3 + (x - 16) % 3]);
    }
  }
  pixel(target, 33, 15, 0);
  CHECK(submit(target, bytes, side(NB_SURFACE_FIT_TILE, NB_CAP_OFFSCREEN_SURFACE)) ==
        NB_SUBMIT_RETRY);
  CHECK(submit(target, bytes, side(NB_SURFACE_FIT_STRETCH, caps)) == NB_SUBMIT_RETRY);
  CHECK(submit(target, bytes, side(3, caps)) == NB_SUBMIT_RETRY);
  nb_host_surface_destroy(app, ref[0], ref[1]);
}

void test_upload_pixels(int64_t app, int64_t target) {
  uint32_t ref[2]{};
  CHECK(nb_host_surface_create(app, 2, 1, NB_SURFACE_STORAGE_SHARED, ref) == 1);
  const auto bytes = base_packet(0, {draw_quads(0)}, {quad(16, 16, 17, 16, 0)});
  const NbSidecarEntry draw{0, NB_EXT_SURFACE_QUAD, {ref[0], ref[1], 65535, 0x100}};
  const auto extra = sidecar(NB_CAP_OFFSCREEN_SURFACE, 0, {draw});
  const auto upload = [&](const std::array<uint8_t, 4> &bgra, int32_t x) {
    return nb_host_surface_upload_pixels(app, ref[0], ref[1], bgra.data(), 4, 0, 4, x, 0, 1, 1);
  };
  // The first write of a surface leaves the pixels it does not cover transparent.
  CHECK(upload({255, 0, 0, 255}, 1) == 1);
  CHECK(submit(target, bytes, extra) == NB_SUBMIT_ACCEPTED);
  pixel(target, 17, 24, 0);
  pixel(target, 32, 24, rgba(0, 0, 255));
  // Half-covered red comes back as red at half alpha, and the other pixel keeps its color.
  CHECK(upload({0, 0, 128, 128}, 0) == 1);
  CHECK(submit(target, bytes, extra) == NB_SUBMIT_ACCEPTED);
  pixel(target, 17, 24, rgba(188, 0, 0, 128));
  pixel(target, 32, 24, rgba(0, 0, 255));
  const auto revision = nb_host_surface_revision(app, ref[0], ref[1]);
  CHECK(upload({0, 0, 0, 0}, 2) == 0 && upload({0, 0, 0, 0}, -1) == 0);
  CHECK(nb_host_surface_revision(app, ref[0], ref[1]) == revision);
  nb_host_surface_destroy(app, ref[0], ref[1]);
}

int32_t open_image(int64_t app, const std::vector<uint8_t> &file) {
  const int32_t ticket = nb_host_image_open(app, file.data(), static_cast<int32_t>(file.size()));
  CHECK(ticket > 0);
  return ticket;
}

int32_t decode_image(int64_t app, int32_t ticket, int32_t frame, int32_t max_side, int32_t *wh) {
  nb_host_image_decode(app, ticket, frame, max_side);
  for (int i = 0; i < 1000; ++i) {
    const int32_t state = nb_host_image_poll(app, ticket, wh);
    if (state != NB_IMAGE_PENDING) {
      return state;
    }
    Sleep(10);
  }
  return NB_IMAGE_PENDING;
}

void image_pixel(int64_t app, int32_t ticket, const int32_t *wh, int32_t x, int32_t y,
                 const std::array<int32_t, 4> &bgra, int32_t within) {
  std::vector<uint8_t> out(static_cast<size_t>(wh[0]) * static_cast<size_t>(wh[1]) * 4U);
  CHECK(nb_host_image_read(app, ticket, out.data(), static_cast<int32_t>(out.size())) == 1);
  const size_t at = static_cast<size_t>(y * wh[0] + x) * 4U;
  for (size_t i = 0; i < 4; ++i) {
    CHECK(std::abs(static_cast<int32_t>(out[at + i]) - bgra[i]) <= within);
  }
}

// The penultimate patch replaces the whole canvas. Earlier patches have invalid
// deflate streams but valid CRCs, so replaying even one of them will fail.
std::vector<uint8_t> seek_png() {
  std::vector<uint8_t> file(kApng.begin(), kApng.begin() + 33);
  auto word = [&](uint32_t value) {
    for (int i = 24; i >= 0; i -= 8)
      file.push_back(static_cast<uint8_t>(value >> i));
  };
  auto finish = [&](size_t n) {
    uint32_t c = ~0U;
    for (size_t i = file.size() - n - 4; i < file.size(); ++i) {
      c ^= file[i];
      for (int j = 0; j < 8; ++j)
        c = (c >> 1) ^ ((c & 1) ? 0xedb88320U : 0U);
    }
    word(~c);
  };
  word(8);
  word(0x6163544c); // acTL
  word(10000);
  word(0);
  finish(8);
  file.insert(file.end(), kApng.begin() + 53, kApng.begin() + 124);
  for (uint32_t i = 1; i < 10000; ++i) {
    word(26);
    word(0x6663544c); // fcTL
    word(i * 2 - 1);
    const auto from = kApng.begin() + (i == 9998 ? 65 : 136);
    file.insert(file.end(), from, from + 22);
    finish(26);
    const auto data = kApng.begin() + (i == 9998 ? 99 : 174);
    const uint32_t n = i == 9998 ? 21U : 25U;
    word(n + 4);
    word(0x66644154); // fdAT
    word(i * 2);
    file.insert(file.end(), data, data + n);
    if (i < 9998) file[file.size() - n] = 0;
    finish(n + 4);
  }
  file.insert(file.end(), kApng.end() - 12, kApng.end());
  return file;
}

void test_more_images(int64_t app) {
  int32_t wh[4]{};
  for (const auto *bytes : {&kApng, &kAnimatedWebp}) {
    auto padded = *bytes;
    padded.insert(padded.end(), 10, 255);
    const int id = open_image(app, padded);
    const int status = decode_image(app, id, 2, 2048, wh);
    if (status != NB_IMAGE_UNSUPPORTED || bytes != &kAnimatedWebp) {
      CHECK(status == NB_IMAGE_READY && wh[0] == 6 && wh[1] == 2);
      image_pixel(app, id, wh, 0, 0, {0, 0, 255, 255}, 0);
      image_pixel(app, id, wh, 2, 0, {0, 0, 0, 0}, 0);
      image_pixel(app, id, wh, 5, 0, {255, 0, 0, 255}, 0);
      CHECK(decode_image(app, id, 0, 2048, wh) == NB_IMAGE_READY);
      image_pixel(app, id, wh, 0, 0, {255, 0, 0, 255}, 0);
    }
    nb_host_image_close(app, id);
  }
  auto bad = kApng;
  bad[44] = 9;
  const int still = open_image(app, bad);
  CHECK(decode_image(app, still, 0, 2048, wh) == NB_IMAGE_READY);
  image_pixel(app, still, wh, 0, 0, {255, 0, 0, 255}, 0);
  nb_host_image_close(app, still);
  const int seek = open_image(app, seek_png());
  CHECK(decode_image(app, seek, 9999, 2048, wh) == NB_IMAGE_READY);
  image_pixel(app, seek, wh, 2, 0, {255, 0, 0, 255}, 0);
  nb_host_image_close(app, seek);
  for (const auto *bytes : {&kTinyJxl, &kTinyAvif}) {
    const int id = open_image(app, *bytes);
    const int status = decode_image(app, id, 0, 1, wh);
    CHECK(status == NB_IMAGE_UNSUPPORTED || (status == NB_IMAGE_READY && wh[0] == 1 && wh[1] == 1));
    nb_host_image_close(app, id);
  }
  auto broken = kTestRgb;
  const char magic[] = "acsp";
  auto signature = std::search(broken.begin(), broken.end(), magic, magic + 4);
  CHECK(signature != broken.end());
  *signature = 0;
  const int original = open_image(app, broken);
  CHECK(decode_image(app, original, 0, 8, wh) == NB_IMAGE_READY);
  image_pixel(app, original, wh, 0, 0, {60, 90, 195, 255}, 4);
  nb_host_image_close(app, original);
  const int wide = open_image(app, kTestRgb);
  CHECK(decode_image(app, wide, 0, 8, wh) == NB_IMAGE_READY);
  image_pixel(app, wide, wh, 0, 0, {45, 81, 212, 255}, 6);
  nb_host_image_close(app, wide);
  const int ink = open_image(app, kTestInk);
  CHECK(decode_image(app, ink, 0, 8, wh) == NB_IMAGE_READY);
  image_pixel(app, ink, wh, 0, 0, {132, 132, 132, 255}, 8);
  nb_host_image_close(app, ink);
  std::puts("IMAGE_SEEK_ICC_PASS");
}

int32_t shrink_image(const std::vector<uint8_t> &file, int32_t side, int32_t quality,
                     std::vector<uint8_t> &made, int32_t *info, int64_t most = 1000000) {
  uint8_t *out = nullptr;
  const int32_t code = nb_host_image_shrink(file.data(), static_cast<int32_t>(file.size()), side,
                                            quality, most, &out, info);
  CHECK((code == NB_IMAGE_READY) == (out != nullptr && info[0] > 0));
  made.assign(out, out + (out == nullptr ? 0 : info[0]));
  nb_host_image_shrink_free(out);
  return code;
}

void test_shrink(int64_t app) {
  int32_t wh[4]{};
  int32_t info[3]{};
  std::vector<uint8_t> made;
  // The eight ways a camera is held. Stored 16 by 32: red below, blue above.
  const int red[8][2] = {{4, 12}, {4, 12}, {4, 3}, {4, 3}, {12, 4}, {3, 4}, {3, 4}, {12, 4}};
  for (uint8_t turn = 0; turn < 8; ++turn) {
    auto file = kTurnedJpeg;
    file.at(49) = static_cast<uint8_t>(turn + 1);
    CHECK(shrink_image(file, 16, 85, made, info) == NB_IMAGE_READY);
    const int32_t id = open_image(app, made);
    CHECK(decode_image(app, id, 0, 2048, wh) == NB_IMAGE_READY);
    CHECK(wh[0] == (turn < 4 ? 8 : 16) && wh[1] == (turn < 4 ? 16 : 8));
    const int x = red[turn][0];
    const int y = red[turn][1];
    image_pixel(app, id, wh, x, y, {0, 0, 255, 255}, 24);
    image_pixel(app, id, wh, wh[0] - 1 - x, wh[1] - 1 - y, {255, 0, 0, 255}, 24);
    nb_host_image_close(app, id);
  }
  CHECK(shrink_image(kAlphaPng, 500, 0, made, info) == NB_IMAGE_READY);
  const int32_t clear = open_image(app, made);
  CHECK(decode_image(app, clear, 0, 2048, wh) == NB_IMAGE_READY && wh[0] == 2 && wh[1] == 1);
  image_pixel(app, clear, wh, 1, 0, {0, 0, 128, 128}, 1);
  nb_host_image_close(app, clear);
  CHECK(shrink_image(kAlphaPng, 500, 100, made, info) == NB_IMAGE_READY);
  const int32_t white = open_image(app, made);
  CHECK(decode_image(app, white, 0, 2048, wh) == NB_IMAGE_READY && wh[0] == 2 && wh[1] == 1);
  uint8_t light[8]{};
  CHECK(nb_host_image_read(app, white, light, 8) == 1 && light[5] > 0x50);
  nb_host_image_close(app, white);
  // A PNG that says 20000 by 20000 and holds the pixels of 2 by 1. WIC refuses such a BMP itself.
  auto liar = kAlphaPng;
  liar[18] = liar[22] = 0x4e;
  liar[19] = liar[23] = 0x20;
  const uint8_t sum[4] = {0xe3, 0x70, 0x46, 0x39};
  std::memcpy(&liar[29], sum, 4);
  CHECK(shrink_image(liar, 64, 85, made, info) == NB_IMAGE_TOO_LARGE);
  CHECK(info[1] == 20000 && info[2] == 20000);
  CHECK(shrink_image(kTurnedJpeg, 64, 85, made, info, 511) == NB_IMAGE_TOO_LARGE);
  // WIC does not tell a file of no kind from a broken one; the shared port does.
  CHECK(shrink_image(std::vector<uint8_t>(40, uint8_t{'n'}), 64, 85, made, info) == NB_IMAGE_CORRUPT);
  CHECK(shrink_image({kAlphaPng.begin(), kAlphaPng.begin() + 30}, 64, 85, made, info) ==
        NB_IMAGE_CORRUPT);
  std::puts("IMAGE_SHRINK_PASS");
}

// Decodes finish on pool threads, which count into `nb_win_test_surface_changes`: this runs last.
void test_images(int64_t app) {
  test_more_images(app);
  test_shrink(app);
  int32_t wh[4]{};
  const int32_t jpeg = open_image(app, kTurnedJpeg);
  CHECK(decode_image(app, jpeg, 0, 2048, wh) == NB_IMAGE_READY && wh[0] == 32 && wh[1] == 16);
  image_pixel(app, jpeg, wh, 4, 8, {0, 0, 255, 255}, 8);
  image_pixel(app, jpeg, wh, 27, 8, {255, 0, 0, 255}, 8);
  uint32_t ref[2]{};
  CHECK(nb_host_surface_create(app, 32, 16, NB_SURFACE_STORAGE_SHARED, ref) == 1);
  CHECK(nb_host_image_place(app, jpeg, ref[0], ref[1]) == 1);
  CHECK(decode_image(app, jpeg, 0, 16, wh) == NB_IMAGE_READY && wh[0] == 16 && wh[1] == 8);
  CHECK(wh[2] == 32 && wh[3] == 16);
  image_pixel(app, jpeg, wh, 2, 4, {0, 0, 255, 255}, 8);
  CHECK(nb_host_image_place(app, jpeg, ref[0], ref[1]) == 0);
  nb_host_surface_destroy(app, ref[0], ref[1]);

  const int32_t gif = open_image(app, kPartialGif);
  CHECK(decode_image(app, gif, 1, 2048, wh) == NB_IMAGE_READY && wh[0] == 8 && wh[1] == 8);
  CHECK(wh[2] == 8 && wh[3] == 8);
  image_pixel(app, gif, wh, 1, 1, {0, 0, 255, 255}, 0);
  image_pixel(app, gif, wh, 6, 6, {0, 255, 0, 255}, 0);
  CHECK(decode_image(app, gif, 0, 2048, wh) == NB_IMAGE_READY);
  image_pixel(app, gif, wh, 6, 6, {0, 0, 255, 255}, 0);

  const int32_t png = open_image(app, kAlphaPng);
  CHECK(decode_image(app, png, 0, 2048, wh) == NB_IMAGE_READY && wh[0] == 2 && wh[1] == 1);
  image_pixel(app, png, wh, 0, 0, {255, 0, 0, 255}, 0);
  image_pixel(app, png, wh, 1, 0, {0, 0, 128, 128}, 1);

  // Windows Server has no WebP codec unless the store extension is installed.
  const int32_t webp = open_image(app, kGreenWebp);
  const int32_t state = decode_image(app, webp, 0, 2048, wh);
  CHECK(state == NB_IMAGE_UNSUPPORTED || (state == NB_IMAGE_READY && wh[0] == 8 && wh[1] == 4));

  const int32_t broken = open_image(
      app, std::vector<uint8_t>(kAlphaPng.begin(), kAlphaPng.begin() + 30));
  CHECK(decode_image(app, broken, 0, 2048, wh) == NB_IMAGE_CORRUPT);
  CHECK(nb_host_image_open_count(app) == 5);
  for (const int32_t ticket : {jpeg, gif, png, webp, broken}) {
    nb_host_image_close(app, ticket);
  }
  CHECK(nb_host_image_open_count(app) == 0);
  // Closed, and torn down with the app, with decodes still running.
  for (int i = 0; i < 8; ++i) {
    const int32_t ticket = open_image(app, kTurnedJpeg);
    nb_host_image_decode(app, ticket, 0, 2048);
    if (i < 4) {
      nb_host_image_close(app, ticket);
    }
  }
}

template <size_t N>
uint32_t shape(int64_t app, const uint16_t (&text)[N], float size, uint32_t &lines) {
  uint32_t meta[4]{};
  float bounds[2]{};
  const auto id =
      nb_host_shape_paragraph(app, text, static_cast<int32_t>(N), size, -1.0f, meta, bounds);
  CHECK(id != 0 && id == meta[0] && meta[1] == nb_host_app_font_epoch(app));
  CHECK(bounds[0] > 0.0f && bounds[1] > 0.0f);
  lines = meta[2];
  return id;
}

float caret(int64_t app, uint32_t id, int32_t line, int32_t cu) {
  float x = -1.0f;
  CHECK(nb_host_shape_caret_x(app, id, line, cu, &x) == 1);
  return x;
}

NbCmdWire draw_shape(uint32_t id, uint32_t lines, float x, float y) {
  return {NB_CMD_DRAW_SHAPE, id, 0, lines, bits(x), bits(y), rgba(255, 255, 255), 65535};
}

void test_dwrite(int64_t app, int64_t target) {
  constexpr uint16_t paragraph[]{'A',  0x4E2D, ' ',    0xD83D, 0xDE00,
                                 '\n', 0x0633, 0x0644, 0x0627, 0x0645};
  uint32_t lines = 0;
  const auto id = shape(app, paragraph, 24.0f, lines);
  CHECK(lines == 2);
  int32_t ranges[6]{};
  float measures[18]{};
  CHECK(nb_host_shape_read_lines(app, id, ranges, measures, 2) == 2);
  CHECK(ranges[0] == 0 && ranges[1] == 5 && ranges[2] == NB_LINE_WHOLE);
  CHECK(ranges[3] == 6 && ranges[4] == 4 && ranges[5] == NB_LINE_WHOLE);
  CHECK(measures[0] > 0.0f && measures[1] > 0.0f && measures[4] > 0.0f);
  CHECK(measures[4] < measures[13] && measures[5] < measures[7] && measures[6] < measures[8]);

  const float left = caret(app, id, 0, 3);
  const float right = caret(app, id, 0, 5);
  CHECK(left < right);
  int32_t hit = -1;
  CHECK(nb_host_shape_utf16_for_x(app, id, 0, left + (right - left) * 0.25f, &hit) == 1 &&
        hit == 3);
  CHECK(nb_host_shape_utf16_for_x(app, id, 0, left + (right - left) * 0.75f, &hit) == 1 &&
        hit == 5);
  CHECK(nb_host_shape_glyph_utf16_for_x(app, id, 0, left + (right - left) * 0.75f, &hit) == 1 &&
        hit == 3);

  const float rtl_start = caret(app, id, 1, 6);
  const float rtl_after = caret(app, id, 1, 7);
  const float rtl_end = caret(app, id, 1, 10);
  CHECK(rtl_start > rtl_after && rtl_after >= rtl_end);
  CHECK(nb_host_shape_glyph_utf16_for_x(app, id, 1, (rtl_start + rtl_after) * 0.5f, &hit) == 1 &&
        hit == 6);

  const auto bytes = base_packet(0, {draw_shape(id, lines, 8, 8)}, {});
  uint32_t counts[5]{};
  CHECK(nb_host_app_resource_counts(app, counts) == 1);
  const uint32_t submits_before = counts[4];
  CHECK(submit(target, bytes) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_app_resource_counts(app, counts) == 1);
  CHECK(counts[0] >= 1 && counts[4] == submits_before + 1);
  std::array<uint8_t, static_cast<size_t>(kWidth * kHeight * 4)> pixels{};
  CHECK(nb_host_offscreen_read_rgba(target, pixels.data(), static_cast<int32_t>(pixels.size())) ==
        static_cast<int32_t>(pixels.size()));
  size_t gray = 0;
  size_t antialiased = 0;
  size_t color = 0;
  for (size_t i = 0; i < pixels.size(); i += 4) {
    if (pixels[i + 3] == 0) {
      continue;
    }
    if (pixels[i] == pixels[i + 1] && pixels[i] == pixels[i + 2]) {
      ++gray;
      if (pixels[i + 3] < 255) {
        ++antialiased;
      }
    } else {
      ++color;
    }
  }
  CHECK(gray > 20 && antialiased > 10 && color > 20);

  CHECK(nb_host_offscreen_submit_ext(target, nullptr, 0, nullptr, 0) == NB_SUBMIT_RETRY);
  CHECK(nb_host_app_resource_counts(app, counts) == 1 && counts[4] == submits_before + 1);
  auto wrong_viewport = bytes;
  constexpr uint32_t narrower = kWidth - 1;
  std::memcpy(wrong_viewport.data() + offsetof(NbFrameHeader, viewport_w_px), &narrower,
              sizeof(narrower));
  CHECK(submit(target, wrong_viewport) == NB_SUBMIT_NEED_FULL);
  CHECK(nb_host_app_resource_counts(app, counts) == 1 && counts[4] == submits_before + 1);
  CHECK(submit(target, bytes) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_app_resource_counts(app, counts) == 1 && counts[4] == submits_before + 2);

  const uint32_t epoch = nb_host_app_font_epoch(app);
  nb_host_release_shape_epoch(app, id, epoch + 1U);
  CHECK(nb_host_app_shape_count(app) == 1);
  CHECK(nb_host_app_bump_font_epoch(app) != epoch);
  CHECK(submit(target, bytes) == NB_SUBMIT_NEED_RESHAPE);
  CHECK(nb_host_app_resource_counts(app, counts) == 1 && counts[4] == submits_before + 2);
}

constexpr uint32_t kBold = 3;
constexpr uint32_t kMono = 8;
constexpr uint32_t kNoWrap = 0x10;
constexpr uint32_t kEllipsis = 0x20;
constexpr uint32_t kColored = 0x10;
constexpr uint32_t kBox = 0x20;

struct Styled {
  uint32_t id = 0;
  uint32_t lines = 0;
  float width = 0.0f;
  float height = 0.0f;
};

template <size_t N>
Styled shape_styled(int64_t app, const uint16_t (&text)[N], float size, float max_w,
                    std::initializer_list<uint32_t> words, uint32_t reuse = 0) {
  uint32_t meta[4]{};
  float bounds[2]{};
  const auto id =
      nb_host_shape_styled(app, text, static_cast<int32_t>(N), size, max_w, words.begin(),
                           static_cast<int32_t>(words.size()), reuse, meta, bounds);
  CHECK(id != 0 && id == meta[0] && meta[1] == nb_host_app_font_epoch(app));
  return {id, meta[2], bounds[0], bounds[1]};
}

void release(int64_t app, uint32_t id) {
  nb_host_release_shape_epoch(app, id, nb_host_app_font_epoch(app));
}

struct Ink {
  size_t gray = 0;
  size_t red = 0;
  size_t green = 0;
  size_t other = 0;
};

Ink ink_between(int64_t target, float from, float to) {
  Ink ink;
  for (int32_t y = 0; y < kHeight; ++y) {
    for (auto x = static_cast<int32_t>(from); x < static_cast<int32_t>(to); ++x) {
      const uint32_t p = nb_host_offscreen_read_pixel(target, x, y);
      const uint32_t r = p & 255U;
      const uint32_t g = (p >> 8U) & 255U;
      const uint32_t b = (p >> 16U) & 255U;
      if (p != 0) {
        ++(r == g && g == b   ? ink.gray
           : g == 0 && b == 0 ? ink.red
           : r == 0 && b == 0 ? ink.green
                              : ink.other);
      }
    }
  }
  return ink;
}

// Zoomed text is the text of a larger scale factor: same glyphs, same places, same pixels.
void test_zoom(int64_t app, int64_t target) {
  constexpr uint16_t text[]{'g', 'j', ' ', 0xD83D, 0xDE00, '\n', 'Z', 'o'};
  uint32_t lines = 0;
  const auto id = shape(app, text, 12.0f, lines);
  CHECK(lines == 2);
  using Pixels = std::array<uint8_t, static_cast<size_t>(kWidth * kHeight * 4)>;
  const auto draw = [&](float scale, uint32_t zoom_bits) {
    auto cmd = draw_shape(id, lines, 5, 7);
    cmd.w7 = 49152U | zoom_bits << 16;
    CHECK(submit(target, base_packet(0, {cmd}, {}, scale)) == NB_SUBMIT_ACCEPTED);
    auto pixels = std::make_unique<Pixels>();
    CHECK(nb_host_offscreen_read_rgba(target, pixels->data(),
                                      static_cast<int32_t>(pixels->size())) ==
          static_cast<int32_t>(pixels->size()));
    return pixels;
  };
  const auto plain = draw(1.0f, 0);
  const auto zoomed = draw(1.0f, 0x4000);
  CHECK(*plain != *zoomed);
  CHECK(*zoomed == *draw(2.0f, 0));
  CHECK(*draw(2.0f, 0x3D00) == *draw(1.0f, 0x4100));
  CHECK(*draw(1.0f, 0x3C00) == *plain);
  draw(1.0f, 0x5400);
  draw(1.0f, 0x0400);
  for (const uint32_t bad : {1U, 0x3FFU, 0x7C00U, 0x7E00U, 0x8000U, 0xC000U, 0xFFFFU}) {
    auto cmd = draw_shape(id, lines, 5, 7);
    cmd.w7 |= bad << 16;
    CHECK(submit(target, base_packet(0, {cmd}, {})) == NB_SUBMIT_RETRY);
  }
  release(app, id);
}

void test_styled_fonts(int64_t app) {
  constexpr uint16_t text[]{'i', 'i', 'M', 'M'};
  uint32_t lines = 0;
  const auto plain = shape(app, text, 20.0f, lines);
  CHECK(caret(app, plain, 0, 3) - caret(app, plain, 0, 2) >
        caret(app, plain, 0, 1) - caret(app, plain, 0, 0) + 2.0f);

  const auto mono = shape_styled(app, text, 20.0f, -1.0f, {kMono, 0});
  CHECK(std::abs((caret(app, mono.id, 0, 3) - caret(app, mono.id, 0, 2)) -
                 (caret(app, mono.id, 0, 1) - caret(app, mono.id, 0, 0))) < 0.01f);

  const auto tracked = shape_styled(app, text, 20.0f, -1.0f,
                                   {kMono | 64U, 0, bits(1.0f), 1, 3, kMono, bits(1.0f), 0,
                                    bits(2.0f)});
  CHECK(std::abs(caret(app, tracked.id, 0, 4) - caret(app, mono.id, 0, 4) - 6.0f) < 0.05f);
  CHECK(std::abs(caret(app, tracked.id, 0, 2) - caret(app, mono.id, 0, 2) - 3.0f) < 0.05f);
  release(app, tracked.id);

  const auto default_style = shape_styled(app, text, 20.0f, -1.0f, {0, 0});
  const auto bold = shape_styled(app, text, 20.0f, -1.0f, {0, 0, 2, 4, kBold, bits(1.0f), 0});
  for (int32_t cu = 0; cu <= 4; ++cu) {
    CHECK(caret(app, default_style.id, 0, cu) == caret(app, plain, 0, cu));
  }
  CHECK(caret(app, bold.id, 0, 2) == caret(app, plain, 0, 2));
  CHECK(caret(app, bold.id, 0, 4) > caret(app, plain, 0, 4));

  const auto large = shape_styled(app, text, 20.0f, -1.0f, {0, 0, 0, 2, 0, bits(2.0f), 0});
  int32_t range[3]{};
  float before[9]{};
  float after[9]{};
  CHECK(nb_host_shape_read_lines(app, plain, range, before, 1) == 1);
  CHECK(nb_host_shape_read_lines(app, large.id, range, after, 1) == 1);
  CHECK(std::abs(after[1] - before[1] * 2.0f) < 0.05f && after[4] > before[4]);
  for (const auto id : {plain, mono.id, default_style.id, bold.id, large.id}) {
    release(app, id);
  }
}

void test_styled_colors(int64_t app, int64_t target) {
  constexpr uint32_t red = rgba(255, 0, 0);
  constexpr uint32_t green = rgba(0, 255, 0);
  constexpr uint16_t text[]{'M', ' ', 'M'};
  const auto draw = [&](const Styled &s) {
    CHECK(submit(target, base_packet(0, {draw_shape(s.id, s.lines, 8, 8)}, {})) ==
          NB_SUBMIT_ACCEPTED);
  };
  auto s =
      shape_styled(app, text, 24.0f, -1.0f, {kMono, 0, 2, 3, kMono | kColored, bits(1.0f), red});
  const float middle = 8.0f + (caret(app, s.id, 0, 1) + caret(app, s.id, 0, 2)) * 0.5f;
  draw(s);
  auto left = ink_between(target, 0, middle);
  auto right = ink_between(target, middle, kWidth);
  CHECK(left.gray > 20 && left.red == 0 && left.green == 0 && left.other == 0);
  CHECK(right.red > 20 && right.gray == 0 && right.green == 0 && right.other == 0);

  const int32_t count = nb_host_app_shape_count(app);
  const float x = caret(app, s.id, 0, 3);
  for (int i = 0; i < 1000; ++i) {
    const auto next = shape_styled(app, text, 24.0f, -1.0f,
                                   {kMono, 0, 0, 1, kMono | kColored, bits(1.0f), green}, s.id);
    CHECK(next.id != s.id && next.width == s.width && next.height == s.height);
    CHECK(nb_host_app_shape_count(app) == count + 1);
    release(app, s.id);
    s = next;
  }
  CHECK(nb_host_app_shape_count(app) == count && caret(app, s.id, 0, 3) == x);
  draw(s);
  left = ink_between(target, 0, middle);
  right = ink_between(target, middle, kWidth);
  CHECK(left.green > 20 && left.gray == 0 && left.red == 0);
  CHECK(right.gray > 20 && right.green == 0 && right.red == 0);

  release(app, s.id);
  const auto fresh = shape_styled(app, text, 24.0f, -1.0f, {kMono, 0}, s.id);
  CHECK(caret(app, fresh.id, 0, 3) == x);
  release(app, fresh.id);
}

// A fill over the border of a quad and over the glyphs of a shape.
void test_ink_fill(int64_t app, int64_t target) {
  constexpr uint32_t caps = NB_CAP_BOX_FILL | NB_CAP_INK_FILL;
  constexpr uint32_t red = rgba(255, 0, 0), blue = rgba(0, 0, 255), body = rgba(51, 102, 153);
  const auto ramp = [](double t) {
    return rgba(static_cast<uint32_t>(std::round(255 * (1 - t))), 0,
                static_cast<uint32_t>(std::round(255 * t)));
  };
  const auto refuses = [&](const std::vector<uint8_t> &base, const std::vector<uint8_t> &extra,
                           size_t at, uint32_t word) {
    auto bad = extra;
    std::memcpy(bad.data() + at, &word, sizeof(word));
    CHECK(submit(target, base, bad) == NB_SUBMIT_UNSUPPORTED_FEATURE);
  };

  auto framed = quad(8, 8, 32, 32, body);
  framed.border_rgba = rgba(0, 255, 0);
  framed.border_width = 3;
  auto base = base_packet(0xffffffffU, {draw_quads(0)}, {framed});
  NbSidecarEntry entry{
      0, NB_EXT_FILL_QUAD, {0x200U | NB_FILL_LINEAR, 0, bits(0.5f), bits(1.0f / 32)}};
  entry.p[7] = NB_FILL_ON_BORDER;
  auto extra = fill_sidecar(entry, {{0.0f, red}, {1.0f, blue}}, caps);
  CHECK(submit(target, base, extra) == NB_SUBMIT_ACCEPTED);
  pixel(target, 24, 24, body);
  for (const int x : {9, 20, 30, 38}) {
    pixel(target, x, 9, ramp((x - 7.5) / 32));
    pixel(target, x, 38, ramp((x - 7.5) / 32));
  }
  refuses(base, extra, 12, NB_CAP_BOX_FILL);
  refuses(base, extra, 68, 2);

  // An emoji and a range with a color of its own, between letters that take the fill.
  constexpr uint16_t text[]{'M', 'H', 0xD83D, 0xDE00, 'M', 'H'};
  const auto s =
      shape_styled(app, text, 24.0f, -1.0f, {kMono, 0, 4, 5, kMono | kColored, bits(1.0f), red});
  const auto read = [&] {
    std::vector<uint8_t> pixels(static_cast<size_t>(kWidth * kHeight * 4));
    CHECK(nb_host_offscreen_read_rgba(target, pixels.data(), length(pixels)) == length(pixels));
    return pixels;
  };
  auto cmd = draw_shape(s.id, s.lines, 8.25f, 8);
  cmd.w7 = 40000;
  const uint32_t tints[] = {rgba(20, 40, 120), rgba(250, 230, 120, 140)};
  entry.p[7] = 0;
  for (const uint32_t tint : tints) {
    cmd.w6 = tint;
    CHECK(submit(target, base_packet(0xffffffffU, {cmd}, {})) == NB_SUBMIT_ACCEPTED);
    const auto flat = read();
    cmd.w6 = rgba(0, 0, 0);
    CHECK(submit(target, base_packet(0xffffffffU, {cmd}, {}),
                 fill_sidecar(entry, {{0.0f, tint}, {1.0f, tint}}, caps)) == NB_SUBMIT_ACCEPTED);
    const auto filled = read();
    for (size_t i = 0; i < flat.size(); ++i) {
      CHECK(std::abs(flat[i] - filled[i]) <= 1);
    }
  }

  // The emoji has white of its own. Only a pixel that is white in white text and black in black
  // text is all tint, and there the fill is all there is.
  cmd.w6 = rgba(0, 0, 0);
  cmd.w7 = 65535;
  base = base_packet(rgba(0, 0, 0), {cmd}, {});
  CHECK(submit(target, base) == NB_SUBMIT_ACCEPTED);
  const auto black = read();
  cmd.w6 = 0xffffffffU;
  base = base_packet(rgba(0, 0, 0), {cmd}, {});
  CHECK(submit(target, base) == NB_SUBMIT_ACCEPTED);
  const auto white = read();
  entry.p[2] = 0;
  entry.p[3] = bits(1.0f / 128);
  extra = fill_sidecar(entry, {{0.0f, red}, {1.0f, blue}}, caps);
  CHECK(submit(target, base, extra) == NB_SUBMIT_ACCEPTED);
  const auto filled = read();
  int covered = 0, own = 0;
  for (int y = 0; y < kHeight; ++y) {
    for (int x = 0; x < kWidth; ++x) {
      const size_t at = static_cast<size_t>(4 * (y * kWidth + x));
      const auto all = [&](const std::vector<uint8_t> &pixels, uint8_t value) {
        return pixels[at] == value && pixels[at + 1] == value && pixels[at + 2] == value;
      };
      if (all(white, 255) && all(black, 0)) {
        pixel(target, x, y, ramp((x + 0.5 - 8.25) / 128));
        ++covered;
      } else if (std::memcmp(white.data() + at, black.data() + at, 4) == 0) {
        // Neither the background, the emoji nor the range takes any of the fill.
        for (size_t c = at; c < at + 4; ++c) {
          CHECK(std::abs(filled[c] - white[c]) <= 1);
        }
        own += all(white, 0) ? 0 : 1;
      }
    }
  }
  CHECK(covered > 40 && own > 40);
  refuses(base, extra, 12, NB_CAP_BOX_FILL);
  refuses(base, extra, 68, NB_FILL_ON_BORDER);
  release(app, s.id);
}

// Strokes, a filled border, strokes again and a filled text take their records from one table.
void test_mixed_table(int64_t app, int64_t target) {
  constexpr uint32_t red = rgba(255, 0, 0), blue = rgba(0, 0, 255);
  constexpr uint32_t ink_caps = NB_CAP_BOX_FILL | NB_CAP_INK_FILL;
  constexpr uint16_t text[]{'M', 'H', 'M'};
  const auto s = shape_styled(app, text, 24.0f, -1.0f, {kMono, 0});
  const auto curve = [](float y, uint32_t color) {
    return NbStroke{{8, y, 30, y - 9, 60, y + 9, 88, y}, {3, 3}, 0, 0, 0, color, 0, 0};
  };
  std::vector<uint8_t> two, one, stops;
  append(two, curve(12, red));
  append(two, curve(17, blue));
  append(one, curve(70, blue));
  append(stops, NbSidecarStop{0.0f, red});
  append(stops, NbSidecarStop{1.0f, blue});
  const auto strokes = [](uint32_t ordinal, uint32_t count, uint32_t first) {
    return NbSidecarEntry{ordinal, NB_EXT_STROKES,
                          {count, first, 0, 0, bits(1), bits(1), 65535}};
  };
  const auto fill = [](uint32_t ordinal, uint32_t place, uint32_t first) {
    NbSidecarEntry entry{ordinal, NB_EXT_FILL_QUAD,
                         {0x200U | NB_FILL_LINEAR, first, bits(0.5f), bits(1.0f / 80)}};
    entry.p[7] = place;
    return entry;
  };
  const auto draw = [&](const std::vector<uint8_t> &base, std::vector<uint8_t> extra,
                        std::initializer_list<std::vector<uint8_t>> tables) {
    NbSidecarHeader header{};
    std::memcpy(&header, extra.data(), sizeof(header));
    for (const auto &table : tables) {
      extra.insert(extra.end(), table.begin(), table.end());
      header.stop_count += static_cast<uint32_t>(table.size() / sizeof(NbSidecarStop));
    }
    header.total_bytes = static_cast<uint32_t>(extra.size());
    std::memcpy(extra.data(), &header, sizeof(header));
    CHECK(submit(target, base, extra) == NB_SUBMIT_ACCEPTED);
    std::vector<uint8_t> pixels(static_cast<size_t>(kWidth * kHeight * 4));
    CHECK(nb_host_offscreen_read_rgba(target, pixels.data(), length(pixels)) == length(pixels));
    return pixels;
  };
  constexpr uint32_t white = 0xffffffffU;
  const auto above = quad(0, 0, 96, 28, 0), below = quad(0, 60, 96, 20, 0);
  auto framed = quad(8, 30, 80, 28, 0);
  framed.border_width = 4;
  const auto ink = draw_shape(s.id, s.lines, 8, 84);
  const std::vector<uint8_t> alone[] = {
      draw(base_packet(white, {draw_quads(0)}, {above}),
           sidecar(NB_CAP_STROKES, 0, {strokes(0, 2, 0)}), {two}),
      draw(base_packet(white, {draw_quads(0)}, {framed}),
           sidecar(ink_caps, 0, {fill(0, NB_FILL_ON_BORDER, 0)}), {stops}),
      draw(base_packet(white, {draw_quads(0)}, {below}),
           sidecar(NB_CAP_STROKES, 0, {strokes(0, 1, 0)}), {one}),
      draw(base_packet(white, {ink}, {}), sidecar(ink_caps, 0, {fill(0, 0, 0)}), {stops}),
  };
  // The parts do not touch, so together they are what each is alone.
  std::vector<uint8_t> want(static_cast<size_t>(kWidth * kHeight * 4), 255);
  for (const auto &part : alone) {
    int painted = 0;
    for (size_t i = 0; i < part.size(); ++i) {
      if (part[i] != 255) {
        want[i] = part[i];
        ++painted;
      }
    }
    CHECK(painted > 200);
  }
  const auto got =
      draw(base_packet(white, {draw_quads(0), draw_quads(1), draw_quads(2), ink},
                       {above, framed, below}),
           sidecar(ink_caps | NB_CAP_STROKES, 0,
                   {strokes(0, 2, 0), fill(1, NB_FILL_ON_BORDER, 16), strokes(2, 1, 18),
                    fill(3, 0, 26)}),
           {two, stops, one, stops});
  CHECK(got == want);
  release(app, s.id);
}

// A box is as wide as its spacing word, whatever stands beside it, and nothing is drawn for it.
void test_inline_box(int64_t app, int64_t target) {
  const auto gap = bits(60.0f);
  for (const uint16_t before : {uint16_t{'T'}, uint16_t{'V'}, uint16_t{'f'}, uint16_t{0x4E2D},
                                uint16_t{0x300D}, uint16_t{0x3002}}) {
    const uint16_t alone[]{before};
    const uint16_t text[]{before, 'I', 'x'};
    uint32_t lines = 0;
    const auto plain = shape(app, alone, 20.0f, lines);
    const auto s =
        shape_styled(app, text, 20.0f, -1.0f, {64U, 0, 0, 1, 2, kBox, bits(1.0f), 0, gap});
    const float left = caret(app, s.id, 0, 1);
    CHECK(std::abs(left - caret(app, plain, 0, 1)) < 0.05f);
    CHECK(std::abs(caret(app, s.id, 0, 2) - left - 60.0f) < 0.05f);
    int32_t hit = -1;
    CHECK(nb_host_shape_utf16_for_x(app, s.id, 0, left + 28.0f, &hit) == 1 && hit == 1);
    CHECK(nb_host_shape_utf16_for_x(app, s.id, 0, left + 32.0f, &hit) == 1 && hit == 2);
    CHECK(nb_host_shape_glyph_utf16_for_x(app, s.id, 0, left + 50.0f, &hit) == 1 && hit == 1);
    release(app, plain);
    release(app, s.id);
  }

  // A width that is no number is none.
  constexpr uint16_t letter[]{'I'};
  const auto none = shape_styled(app, letter, 20.0f, -1.0f,
                                 {64U, 0, 0, 0, 1, kBox, bits(1.0f), 0, 0x7FC00000U});
  CHECK(std::abs(none.width) < 0.05f);
  release(app, none.id);

  // The line has the height of the paragraph's font, and the comma stays with the box.
  constexpr uint16_t text[]{'a', 'a', ' ', '(', 'I', ')', ',', ' ', 'I'};
  const auto s = shape_styled(app, text, 20.0f, 95.0f,
                              {64U, 0, 0, 4, 5, kBox, bits(1.0f), 0, gap, 8, 9, kBox, bits(1.0f),
                               0, gap});
  int32_t ranges[9]{};
  float measures[27]{};
  CHECK(s.lines == 3 && nb_host_shape_read_lines(app, s.id, ranges, measures, 3) == 3);
  CHECK(ranges[3] == 3 && ranges[6] == 8);
  CHECK(std::abs(measures[1] - measures[19]) < 0.01f && std::abs(measures[18] - 60.0f) < 0.05f);
  release(app, s.id);

  // The `…` after a box is that of the paragraph.
  constexpr uint16_t cut[]{'a', 'b', 'I', 'W', 'W', 'W'};
  constexpr uint16_t mark[]{0x2026};
  uint32_t lines = 0;
  const auto dots = shape(app, mark, 20.0f, lines);
  const auto dotted = shape_styled(app, cut, 20.0f, 110.0f,
                                   {64U | kEllipsis, 1, 0, 2, 3, kBox, bits(1.0f), 0, gap});
  CHECK(nb_host_shape_read_lines(app, dotted.id, ranges, measures, 1) == 1);
  CHECK(ranges[1] == 3 && ranges[2] == NB_LINE_DOTTED);
  const float left = caret(app, dotted.id, 0, 2);
  CHECK(std::abs(dotted.width - left - 60.0f - caret(app, dots, 0, 1)) < 0.05f);
  CHECK(submit(target, base_packet(0, {draw_shape(dotted.id, 1, 4, 4)}, {})) ==
        NB_SUBMIT_ACCEPTED);
  CHECK(ink_between(target, 0, 4 + left).gray > 20);
  const Ink inside = ink_between(target, 7 + left, 61 + left);
  CHECK(inside.gray + inside.red + inside.green + inside.other == 0);
  CHECK(ink_between(target, 63 + left, kWidth).gray > 2);
  release(app, dots);
  release(app, dotted.id);
}

void test_styled_ellipsis(int64_t app) {
  constexpr uint16_t text[]{'a', 'b', 'c', 'd', ' ', 'a', 'b', 'c', 'd', ' ', 'a', 'b',
                            'c', 'd', ' ', 'a', 'b', 'c', 'd', ' ', 'a', 'b', 'c', 'd'};
  constexpr float max_w = 60.0f;
  int32_t ranges[6]{};
  float measures[18]{};
  const auto check_cut = [&](const Styled &s, int32_t line, int32_t line_start) {
    CHECK(s.lines == static_cast<uint32_t>(line) + 1U);
    CHECK(nb_host_shape_read_lines(app, s.id, ranges, measures, 2) == line + 1);
    CHECK(ranges[line * 3 + 2] == NB_LINE_DOTTED);
    const int32_t start = ranges[line * 3];
    const int32_t end = start + ranges[line * 3 + 1];
    const float width = measures[line * 9];
    CHECK(start == line_start && end > start && end < 24 && text[end - 1] != ' ');
    CHECK(width <= max_w + 0.01f && s.width <= max_w + 0.01f);
    CHECK(caret(app, s.id, line, end) < width);
    float x = 0.0f;
    CHECK(nb_host_shape_caret_x(app, s.id, line, end + 1, &x) == 0);
    int32_t hit = -1;
    CHECK(nb_host_shape_utf16_for_x(app, s.id, line, 1000.0f, &hit) == 1 && hit == end);
    CHECK(nb_host_shape_glyph_utf16_for_x(app, s.id, line, 1000.0f, &hit) == 1 && hit == end - 1);
    CHECK(nb_host_shape_utf16_for_x(app, s.id, line, 0.0f, &hit) == 1 && hit == start);
  };

  const auto full = shape_styled(app, text, 14.0f, max_w, {0, 0});
  CHECK(full.lines > 2 && nb_host_shape_read_lines(app, full.id, ranges, measures, 2) == 2);
  const int32_t second = ranges[3];
  const float two_lines =
      measures[1] + measures[2] + measures[3] + measures[10] + measures[11] + measures[12];
  const auto two = shape_styled(app, text, 14.0f, max_w, {0, 2});
  CHECK(two.lines == 2 && std::abs(two.height - two_lines) < 0.01f);
  const auto cut = shape_styled(app, text, 14.0f, max_w, {kEllipsis, 2});
  check_cut(cut, 1, second);
  const auto single = shape_styled(app, text, 14.0f, max_w, {kEllipsis | kNoWrap, 0});
  check_cut(single, 0, 0);
  const auto wide = shape_styled(app, text, 14.0f, 1000.0f, {kEllipsis | kNoWrap, 1});
  CHECK(nb_host_shape_read_lines(app, wide.id, ranges, measures, 1) == 1 && ranges[1] == 24);
  for (const auto id : {full.id, two.id, cut.id, single.id, wide.id}) {
    release(app, id);
  }
}

struct FirstLine {
  int32_t length = -1;
  int32_t cut = -1;
  float width = -1.0f;
};

template <size_t N>
FirstLine first_line(int64_t app, const uint16_t (&text)[N], float max_w,
                     std::initializer_list<uint32_t> words) {
  const auto s = shape_styled(app, text, 20.0f, max_w, words);
  int32_t range[3]{};
  float measures[9]{};
  CHECK(nb_host_shape_read_lines(app, s.id, range, measures, 1) == 1);
  CHECK(s.lines == 1 && range[0] == 0);
  release(app, s.id);
  return {range[1], range[2], measures[0]};
}

void test_styled_cut_state(int64_t app) {
  // A line break of any kind ends the line, and the text behind it is what the line hides.
  constexpr uint16_t cr_lf[]{'a', 'b', '\r', '\n', 'c', 'd'};
  constexpr uint16_t cr[]{'a', 'b', '\r', 'c', 'd'};
  constexpr uint16_t trailing[]{'a', 'b', '\r', '\n'};
  auto line = first_line(app, cr_lf, 1000.0f, {kEllipsis, 1});
  CHECK(line.length == 2 && line.cut == NB_LINE_DOTTED);
  line = first_line(app, cr, 1000.0f, {kEllipsis, 1});
  CHECK(line.length == 2 && line.cut == NB_LINE_DOTTED);
  line = first_line(app, cr_lf, 1000.0f, {0, 1});
  CHECK(line.length == 2 && line.cut == NB_LINE_HIDDEN);
  line = first_line(app, trailing, 1000.0f, {kEllipsis, 1});
  CHECK(line.length == 2 && line.cut == NB_LINE_WHOLE);

  // A box with no room keeps one character, without a `…`.
  constexpr uint16_t text[]{'a', 'b', 'c', ' ', 'd', 'e', 'f'};
  for (const uint32_t style : {kEllipsis, kEllipsis | kNoWrap, 0U}) {
    line = first_line(app, text, 0.0f, {style, 1});
    CHECK(line.length == 1 && line.cut == NB_LINE_HIDDEN && line.width > 1.0f);
  }

  // The `…` takes the size of the large `i` it follows, which leaves less room than a small one.
  constexpr uint16_t thin[]{'i', 'i', 'i', 'i', 'i', 'i', 'W', 'W', 'W', 'W'};
  for (float max_w = 10.0f; max_w < 120.0f; max_w += 3.0f) {
    line = first_line(app, thin, max_w, {kEllipsis | kNoWrap, 1, 1, 6, 0, bits(3.0f), 0});
    CHECK(line.cut == NB_LINE_DOTTED ? line.width <= max_w + 0.01f
                                     : line.cut == NB_LINE_HIDDEN && line.length >= 1);
  }
}

void test_right_to_left_cut(int64_t app) {
  constexpr uint16_t text[]{0x05D0, 0x05D1, 0x05D2, ' ', 0x05D3, 0x05D4, 0x05D5, ' ',
                            0x05D6, 0x05D7, 0x05D8, ' ', 0x05D0, 0x05D1, 0x05D2};
  const auto s = shape_styled(app, text, 20.0f, 80.0f, {kEllipsis | kNoWrap, 1});
  int32_t range[3]{};
  float measures[9]{};
  CHECK(nb_host_shape_read_lines(app, s.id, range, measures, 1) == 1);
  CHECK(range[2] == NB_LINE_DOTTED && range[1] > 0 && measures[0] <= 80.01f);
  // The text begins at the right edge and the `…` is left of all of it.
  CHECK(std::abs(caret(app, s.id, 0, 0) - measures[0]) < 0.05f);
  float spans[4]{};
  CHECK(nb_host_shape_line_spans(app, s.id, 0, 0, range[1], spans, 2) == 1);
  CHECK(spans[0] > 4.0f && std::abs(spans[1] - measures[0]) < 0.05f);
  release(app, s.id);

  // A blank at the end of a line is left of its text, which starts at 0.
  const auto wrapped = shape_styled(app, text, 20.0f, 60.0f, {0, 0});
  CHECK(wrapped.lines > 1);
  CHECK(nb_host_shape_read_lines(app, wrapped.id, range, measures, 1) == 1);
  CHECK(nb_host_shape_line_spans(app, wrapped.id, 0, 0, range[1], spans, 2) == 1);
  CHECK(text[range[1] - 1] == ' ' && spans[0] < -2.0f && std::abs(spans[1] - measures[0]) < 0.05f);
  int32_t hit = -1;
  CHECK(nb_host_shape_utf16_for_x(app, wrapped.id, 0, spans[1] - 0.5f, &hit) == 1 && hit == 0);
  release(app, wrapped.id);
}

void test_line_spans(int64_t app) {
  // "File 42" followed by shalom or marhaba. DirectWrite's range edges are the caret oracle.
  constexpr uint16_t hebrew[]{'F', 'i', 'l', 'e', ' ', '4', '2', ' ', 0x05E9, 0x05DC, 0x05D5, 0x05DD};
  constexpr uint16_t arabic[]{'F', 'i', 'l', 'e', ' ', '4', '2', ' ', 0x0645, 0x0631, 0x062D, 0x0628, 0x0627};
  for (uint32_t flag : {128U, 256U}) {
    for (auto mixed : {shape_styled(app, hebrew, 20, -1, {flag, 0U}),
                       shape_styled(app, arabic, 20, -1, {flag, 0U})}) {
      float latin[4]{}, other[4]{};
      CHECK(nb_host_shape_line_spans(app, mixed.id, 0, 0, 1, latin, 2) == 1);
      CHECK(nb_host_shape_line_spans(app, mixed.id, 0, 8, 9, other, 2) == 1);
      CHECK((latin[0] > other[0]) == (flag == 256U));
      CHECK(std::abs(caret(app, mixed.id, 0, 1) - latin[1]) < 0.1f);
      CHECK(std::abs(caret(app, mixed.id, 0, 9) - other[0]) < 0.1f);
      release(app, mixed.id);
    }
  }
  constexpr uint16_t text[]{'a', 'b', 0x05D0, 0x05D1, 'c'};
  uint32_t lines = 0;
  const auto id = shape(app, text, 20.0f, lines);
  float spans[8]{};
  CHECK(nb_host_shape_line_spans(app, id, 0, 0, 5, spans, 4) == 1);
  CHECK(std::abs(spans[0]) < 0.01f && std::abs(spans[1] - caret(app, id, 0, 5)) < 0.05f);
  // `b` and the first Hebrew letter, with the second Hebrew letter between them.
  CHECK(nb_host_shape_line_spans(app, id, 0, 1, 3, spans, 4) == 2);
  CHECK(std::abs(spans[0] - caret(app, id, 0, 1)) < 0.05f && spans[1] + 2.0f < spans[2] &&
        spans[2] < spans[3]);
  CHECK(nb_host_shape_line_spans(app, id, 0, 1, 3, spans, 0) == 2);
  CHECK(nb_host_shape_line_spans(app, id, 0, 3, 3, spans, 4) == 0);
  CHECK(nb_host_shape_line_spans(app, id, 1, 0, 5, spans, 4) == -1);
  release(app, id);
  CHECK(nb_host_shape_line_spans(app, id, 0, 0, 5, spans, 4) == -1);
}

void test_damage(int64_t app) {
  constexpr auto setting = L"NATIVEBIT_D3D11_DAMAGE";
  const DWORD saved_length = GetEnvironmentVariableW(setting, nullptr, 0);
  CHECK(saved_length != 0 || GetLastError() == ERROR_ENVVAR_NOT_FOUND);
  std::vector<wchar_t> saved_value(saved_length);
  if (saved_length != 0) {
    CHECK(GetEnvironmentVariableW(setting, saved_value.data(), saved_length) == saved_length - 1);
  }
  CHECK(SetEnvironmentVariableW(setting, L"0") != 0);
  const auto reference = nb_host_offscreen_create(app, kWidth, kHeight);
  const auto full_target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  CHECK(SetEnvironmentVariableW(setting, L"1") != 0);
  const auto retained = nb_host_offscreen_create(app, kWidth, kHeight);
  const auto partial_target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  CHECK(nb_dt_bench());
  CHECK(nb_dt_pixels(app, full_target, partial_target));
  nb_host_offscreen_destroy(full_target);
  nb_host_offscreen_destroy(partial_target);
  CHECK(SetEnvironmentVariableW(setting, saved_value.empty() ? nullptr : saved_value.data()) != 0);
  CHECK(reference != 0 && retained != 0);
  uint64_t reference_counts[5]{};
  CHECK(!nb_win_test_damage(reference, reference_counts));

  constexpr uint16_t text[]{'H', 'i'};
  uint32_t lines = 0;
  const auto shape_id = shape(app, text, 14.0f, lines);
  CHECK(lines == 1);
  auto glyphs = draw_shape(shape_id, lines, 72, 22);
  const auto underlay = quad(16, 16, 27, 19, rgba(190, 80, 36, 170));
  auto moving = quad(19.5f, 17, 16, 14, rgba(28, 94, 236, 152), 3);
  const auto overlay = quad(34, 20, 13, 14, rgba(208, 158, 42, 118));

  enum class Paint { Full, Partial, Unchanged, Rejected };
  constexpr uint64_t viewport_pixels = kWidth * kHeight;
  constexpr int32_t rgba_bytes = kWidth * kHeight * 4;
  using Pixels = std::array<uint8_t, rgba_bytes>;
  Pixels previous{};
  uint32_t frame_id = 100;
  const auto check_frame = [&](Paint expected) {
    auto bytes = base_packet(rgba(34, 54, 78, 160),
                             {draw_quads(0), push_clip(24, 12, 32, 26), draw_quads(1, 2),
                              pop_clip(), glyphs},
                             {underlay, moving, overlay});
    ++frame_id;
    std::memcpy(bytes.data() + offsetof(NbFrameHeader, frame_id), &frame_id, sizeof(frame_id));
    uint64_t before[5]{};
    CHECK(nb_win_test_damage(retained, before));
    const bool rejected = expected == Paint::Rejected;
    const int32_t status = rejected ? NB_SUBMIT_NEED_RESHAPE : NB_SUBMIT_ACCEPTED;
    CHECK(submit(reference, bytes) == status);
    CHECK(submit(retained, bytes) == status);

    Pixels direct_rgba{};
    Pixels retained_rgba{};
    CHECK(nb_host_offscreen_read_rgba(reference, direct_rgba.data(), rgba_bytes) == rgba_bytes);
    CHECK(nb_host_offscreen_read_rgba(retained, retained_rgba.data(), rgba_bytes) == rgba_bytes);
    if (direct_rgba != retained_rgba) {
      std::fprintf(stderr, "WARP damage RGBA mismatch for frame %u\n", frame_id);
    }
    CHECK(direct_rgba == retained_rgba);
    CHECK((direct_rgba == previous) == (rejected || expected == Paint::Unchanged));
    previous = direct_rgba;

    uint64_t delta[5]{};
    CHECK(nb_win_test_damage(retained, delta));
    for (size_t i = 0; i < 5; ++i) {
      delta[i] -= before[i];
    }
    const auto &[full, partial, unchanged, painted, total] = delta;
    CHECK(full == (expected == Paint::Full));
    CHECK(partial == (expected == Paint::Partial));
    CHECK(unchanged == (expected == Paint::Unchanged));
    CHECK(total == (rejected ? 0 : viewport_pixels));
    if (expected == Paint::Partial) {
      CHECK(painted > 0 && painted < viewport_pixels / 4);
    } else {
      CHECK(painted == (expected == Paint::Full ? viewport_pixels : 0));
    }
  };

  check_frame(Paint::Full);
  check_frame(Paint::Unchanged);
  moving.x = 33.5f;
  moving.fill_rgba = rgba(50, 206, 116, 130);
  check_frame(Paint::Partial);

  glyphs.w1 = 0;
  check_frame(Paint::Rejected);
  glyphs.w1 = shape_id;
  check_frame(Paint::Unchanged);
  glyphs.w6 = rgba(232, 108, 36, 220);
  check_frame(Paint::Partial);

  const auto unshadowed = moving;
  moving.shadow_rgba = rgba(0, 0, 0, 160);
  moving.shadow_blur = 3;
  moving.shadow_offset_x = 4;
  check_frame(Paint::Full);
  moving = unshadowed;
  check_frame(Paint::Full);

  nb_host_offscreen_destroy(retained);
  nb_host_offscreen_destroy(reference);
  nb_host_release_shape_epoch(app, shape_id, nb_host_app_font_epoch(app));
}

void test_logical_window(int64_t app) {
  NbWinWindowContext win;
  win.app = reinterpret_cast<NbWinAppContext *>(static_cast<intptr_t>(app));
  win.is_logical_test = true;
  win.width_px = kWidth;
  win.height_px = kHeight;
  CHECK(nb_win_d3d11_window_attach(&win));
  const auto bytes = fixture();
  win.force_next_submit_retry = true;
  CHECK(nb_win_d3d11_window_submit_ext(&win, bytes.data(), length(bytes), nullptr, 0) ==
        NB_SUBMIT_RETRY);
  CHECK(nb_win_test_tsf_accepts == 0 && nb_win_test_uia_accepts == 0);
  CHECK(nb_win_d3d11_window_submit_ext(&win, bytes.data(), length(bytes), nullptr, 0) ==
        NB_SUBMIT_ACCEPTED);
  CHECK(nb_win_test_tsf_accepts == 1 && nb_win_test_uia_accepts == 1);
  // A window that outlives its device draws again once the app has a new one.
  const int64_t survivor = nb_host_app_create_warp();
  CHECK(survivor != 0);
  NbWinWindowContext kept;
  kept.app = reinterpret_cast<NbWinAppContext *>(static_cast<intptr_t>(survivor));
  kept.is_logical_test = true;
  kept.width_px = kWidth;
  kept.height_px = kHeight;
  CHECK(nb_win_d3d11_window_attach(&kept));
  const auto draw = [&] {
    return nb_win_d3d11_window_submit_ext(&kept, bytes.data(), length(bytes), nullptr, 0);
  };
  CHECK(draw() == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_app_simulate_device_lost(survivor) == 1);
  CHECK(draw() == NB_SUBMIT_RETRY && nb_host_app_d3d11_available(survivor) == 0);
  CHECK(nb_host_app_recover_device(survivor) == 1);
  CHECK(draw() == NB_SUBMIT_ACCEPTED);
  nb_win_d3d11_window_detach(&kept);
  nb_host_app_destroy(survivor);
  nb_win_d3d11_window_detach(&win);
}

void test_recover(int64_t app, int64_t stale, const uint32_t (&ref)[2]) {
  const uint32_t generation = nb_host_app_device_gen(app);
  const uint32_t font_epoch = nb_host_app_font_epoch(app);
  const uint32_t icon_epoch = nb_host_app_icon_epoch(app);
  CHECK(nb_host_app_simulate_device_lost(app) == 1);
  CHECK(nb_host_app_caps(app) == NB_CAP_NONE);
  CHECK(nb_host_app_recover_device(app) == 1);
  CHECK(nb_host_app_device_gen(app) == generation + 1U);
  CHECK(nb_host_app_font_epoch(app) == font_epoch + 1U);
  CHECK(nb_host_app_icon_epoch(app) == icon_epoch + 1U);
  CHECK(nb_host_app_is_warp(app) == 1 && nb_host_app_caps(app) == kWarpCaps);
  CHECK(nb_host_surface_is_alive(app, ref[0], ref[1]) == 0);
  const std::array<uint8_t, 8> bytes{};
  CHECK(nb_host_surface_upload_bgra8(app, ref[0], ref[1], bytes.data(), 8, 2, 1, 8) == 0);
  CHECK(submit(stale, fixture()) == NB_SUBMIT_RETRY);
  uint32_t fresh[2]{};
  CHECK(nb_host_surface_create(app, 2, 1, NB_SURFACE_STORAGE_PRIVATE, fresh) == 1);
  CHECK(fresh[1] != ref[1]);
  CHECK(nb_host_surface_gpu_fill_rgba(app, fresh[0], fresh[1], rgba(0, 0, 255, 128)) == 1);
  const int64_t target = nb_host_offscreen_create(app, kWidth, kHeight);
  CHECK(target != 0);
  CHECK(submit(target, fixture()) == NB_SUBMIT_ACCEPTED);
  const auto frame = base_packet(0, {draw_quads(0)}, {quad(16, 16, 17, 16, 0)});
  const NbSidecarEntry draw{0, NB_EXT_SURFACE_QUAD, {fresh[0], fresh[1], 65535, 0}};
  CHECK(submit(target, frame, sidecar(NB_CAP_OFFSCREEN_SURFACE, 0, {draw})) == NB_SUBMIT_ACCEPTED);
  pixel(target, 24, 24, rgba(0, 0, 188, 128));
  nb_host_offscreen_destroy(target);
  nb_host_surface_destroy(app, fresh[0], fresh[1]);
}

int64_t blur_app = 0;

} // namespace

void test_outlines() {
  const uint16_t text[]{'I'};
  const uint16_t family[]{'A', 'r', 'i', 'a', 'l'};
  std::vector<double> n(4096);
  const auto capacity = static_cast<int32_t>(n.size());
  double span[]{1.0, 5.0, 100.0, 400.0, 0.0};
  const int32_t count = nb_host_text_outline(text, 1, family, 5, span, 5, 0, n.data(), capacity);
  CHECK(count > 20 && count <= capacity);
  CHECK(n[0] > 20.0 && n[0] < 35.0);
  CHECK(n[1] > 60.0 && n[2] > 10.0 && n[3] > 40.0 && n[4] > 0.0);
  CHECK(n[9] == 1.0 && n[10] == 0.0 && std::abs(n[11]) < 0.01 && n[14] >= 5.0 && n[15] == 0.0);
  CHECK(nb_host_text_outline(text, 1, family, 5, span, 5, 0, n.data(), 4) == count);
  span[2] = 0.0;
  CHECK(nb_host_text_outline(text, 1, family, 5, span, 5, 0, n.data(), capacity) == 0);
  // Without text it says whether the family is there.
  CHECK(nb_host_text_outline(nullptr, 0, family, 5, nullptr, 0, 0, nullptr, 0) == 1);
  CHECK(nb_host_text_outline(nullptr, 0, family, 2, nullptr, 0, 0, nullptr, 0) == 0);

  // Two letters from the right, the second in another font: it stands on the left.
  const uint16_t hebrew[]{0x5d0, 0x5d1};
  const uint16_t twice[]{'A', 'r', 'i', 'a', 'l', 'A', 'r', 'i', 'a', 'l'};
  const double spans[]{1.0, 5.0, 100.0, 400.0, 0.0, 2.0, 10.0, 50.0, 400.0, 0.0};
  CHECK(nb_host_text_outline(hebrew, 2, twice, 10, spans, 10, 1, n.data(), capacity) > 0);
  CHECK(std::abs(n[1] - 2.0 * n[9]) < 0.01);
  CHECK(n[17] == 2.0 && n[18] == 1.0);
  CHECK(nb_host_text_outline(hebrew, 2, twice, 10, spans, 5, 1, n.data(), capacity) == 0);
}

void test_private_fonts(int64_t app) {
  using Clock = std::chrono::steady_clock;
  const auto load = [](const wchar_t *path) {
    std::ifstream file(std::filesystem::path(path), std::ios::binary | std::ios::ate);
    const auto size = static_cast<std::streamoff>(file.tellg());
    CHECK(size > 0 && size <= 32 * 1024 * 1024);
    std::vector<uint8_t> data(static_cast<size_t>(size));
    file.seekg(0);
    CHECK(file.read(reinterpret_cast<char *>(data.data()), size).good());
    return data;
  };
  const auto stage = [&](uint32_t slot, const std::vector<uint8_t> &data, int lo, int hi, bool last) {
    CHECK(nb_win_stage_font(app, slot, data.data(), static_cast<int32_t>(data.size()), lo, hi,
                            0, nullptr, 0, nullptr, 0, last) == 1);
  };
  const auto wait = [&](uint32_t slot) {
    const auto end = Clock::now() + std::chrono::seconds(20);
    int status = 0;
    while ((status = nb_win_font_state(app, slot)) == 0) {
      CHECK(Clock::now() < end);
      Sleep(1);
    }
    return status;
  };
  const auto first = nb_host_app_font_epoch(app);
  const auto regular = load(L"apps/catalog/fonts/Regular.woff");
  const auto bold = load(L"apps/catalog/fonts/Bold.ttf");
  // A valid first face followed by a static file claiming variable weights.
  stage(3, regular, 400, 400, false);
  stage(3, bold, 600, 800, true);
  CHECK(wait(3) < 0);
  stage(1, regular, 400, 400, false);
  stage(1, bold, 700, 700, true);
  stage(2, load(L"apps/catalog/fonts/Variable.ttf"), 400, 700, true);
  CHECK(wait(1) == 1 && wait(2) == 1);
  constexpr wchar_t absent[] = L"\037NotNativeBit";
  CHECK(nb_win_stage_font(app, 14, nullptr, 0, 400, 400, 0, reinterpret_cast<const uint16_t *>(absent),
                          int(sizeof(absent)/2 - 1), nullptr, 0, 1) == 1 && wait(14) == 1);
  constexpr wchar_t chain[] = L"\037NotNativeBit\037Consolas\037Arial";
  CHECK(nb_win_stage_font(app, 15, nullptr, 0, 400, 400, 0, reinterpret_cast<const uint16_t *>(chain),
                          int(sizeof(chain)/2 - 1), nullptr, 0, 1) == 1 && wait(15) == 1);
  NbWinPick pick;
  CHECK(!nb_win_pick_font(app, 1, 400, false, pick));
  CHECK(nb_host_app_font_epoch(app) == first);
  nb_win_publish_fonts(app);
  CHECK(nb_host_app_font_epoch(app) == first + 1);
  CHECK(!nb_win_pick_font(app, 3, 400, false, pick));
  CHECK(nb_win_pick_font(app, 1, 400, false, pick) && pick.collection);
  auto *normal = pick.collection;
  CHECK(nb_win_pick_font(app, 1, 700, false, pick) && pick.collection != normal);
  CHECK(nb_win_pick_font(app, 2, 500, false, pick) && pick.axis == 500);
  constexpr uint16_t text[]{'i', 'M', 'i', 'M'};
  const auto boldUi = shape_styled(app, text, 20, -1, {7U, 0});
  const auto boldList = shape_styled(app, text, 20, -1, {(14U << 16) | 7U, 0});
  CHECK(boldList.width == boldUi.width);
  release(app, boldList.id);
  release(app, boldUi.id);
  const auto ordered = shape_styled(app, text, 20, -1, {15U << 16, 0});
  CHECK(std::abs(2 * caret(app, ordered.id, 0, 1) - caret(app, ordered.id, 0, 2)) < 0.05f);
  release(app, ordered.id);
  const auto mixed = shape_styled(app, text, 20, -1, {1U << 16, 0, 2, 4, 0, bits(1.0f), 0});
  const auto x = [&](int i) { return caret(app, mixed.id, 0, i); };
  CHECK(std::abs(2 * x(1) - x(2)) < 0.05f && x(4) - x(3) > x(3) - x(2) + 2);
  release(app, mixed.id);
  const uint16_t name[]{'n', 'b', '-', 'a', 'p', 'p', '-', '2'}, h[]{'H'};
  const auto path = [&](double weight) {
    double span[]{1, 8, 72, weight, 0};
    std::vector<double> result(4096);
    const int n = nb_win_app_outline(app, h, 1, name, 8, span, 5, 0, result.data(), 4096);
    CHECK(n > 16 && n <= 4096);
    result.resize(static_cast<size_t>(n));
    return result;
  };
  CHECK(path(400) != path(700));

  const auto flex = load(L"apps/catalog/fonts/Flex.woff2");
  const auto variant = [&](uint32_t slot, std::initializer_list<uint32_t> options) {
    CHECK(nb_win_stage_font(app, slot, flex.data(), length(flex), 400, 400, 0, nullptr, 0,
                            options.begin(), static_cast<int32_t>(options.size()), 1) == 1);
    CHECK(wait(slot) == 1);
  };
  constexpr uint32_t wdth = 0xf7647468, grad = 0xc7524144, liga = 0x6c696761;
  variant(5, {});
  variant(6, {wdth, bits(25)});
  variant(7, {wdth, bits(151), grad, bits(150), liga, 0});
  variant(8, {wdth, bits(-500)});
  variant(9, {0x706e756d, 1});  // pnum
  nb_win_publish_fonts(app);
  constexpr uint16_t phrase[]{'F', 'l', 'e', 'x', ' ', 'f', 'i', ' ', '1', '2'};
  const auto sample = [&](uint32_t slot) {
    return shape_styled(app, phrase, 24, -1, {slot << 16, 0});
  };
  const auto plain = sample(5), narrow = sample(6), wide = sample(7);
  const auto limit = sample(8), split = sample(9);
  std::printf("VARIANTS %.3f %.3f %.3f clamp=%.3f pnum=%.3f\n", plain.width, narrow.width,
              wide.width, limit.width, split.width);
  CHECK(narrow.width < plain.width && plain.width < wide.width);
  CHECK(std::abs(narrow.width - limit.width) < 0.01f);
  CHECK(std::abs(plain.width - split.width) > 0.01f);
  const auto mixed_width = shape_styled(app, phrase, 24, -1,
      {5U << 16, 0, 0, 4, 6U << 16, bits(1.0f), 0});
  CHECK(narrow.width < mixed_width.width && mixed_width.width < plain.width);
  const auto target = nb_host_offscreen_create(app, kWidth, kHeight);
  CHECK(submit(target, base_packet(rgba(24, 32, 48), {
      draw_shape(plain.id, 1, 8, 5), draw_shape(narrow.id, 1, 8, 45),
      draw_shape(wide.id, 1, 8, 85)}, {})) == NB_SUBMIT_ACCEPTED);
  std::vector<uint8_t> pixels(kWidth * kHeight * 4);
  CHECK(nb_host_offscreen_read_rgba(target, pixels.data(), length(pixels)) == length(pixels));
  for (size_t i = 0; i < pixels.size(); i += 4) std::swap(pixels[i], pixels[i + 2]);
  BITMAPFILEHEADER bmp{};
  BITMAPINFOHEADER info{};
  info.biSize = sizeof(info);
  info.biWidth = kWidth;
  info.biHeight = -kHeight;
  info.biPlanes = 1;
  info.biBitCount = 32;
  bmp.bfType = 0x4d42;
  bmp.bfOffBits = sizeof(bmp) + sizeof(info);
  bmp.bfSize = bmp.bfOffBits + static_cast<DWORD>(pixels.size());
  std::ofstream out("_build/windows/type.bmp", std::ios::binary);
  out.write(reinterpret_cast<const char *>(&bmp), sizeof(bmp));
  out.write(reinterpret_cast<const char *>(&info), sizeof(info));
  out.write(reinterpret_cast<const char *>(pixels.data()), length(pixels));
  CHECK(out.good());
  nb_host_offscreen_destroy(target);
  for (auto s : {plain, narrow, wide, limit, split, mixed_width}) release(app, s.id);

  wchar_t filename[MAX_PATH]{};
  const DWORD len = GetEnvironmentVariableW(L"NB_HAN_FONT", filename, MAX_PATH);
  if (len) {
    CHECK(len < MAX_PATH);
    const auto data = load(filename);
    const auto start = Clock::now();
    stage(4, data, 400, 400, true);
    const auto staged = Clock::now();
    CHECK(wait(4) == 1);
    const auto ready = Clock::now();
    nb_win_publish_fonts(app);
    const auto ms = [](Clock::duration d) { return std::chrono::duration<double, std::milli>(d).count(); };
    std::printf("HAN_FONT bytes=%zu stage_ms=%.3f ready_ms=%.3f publish_ms=%.3f\n",
                data.size(), ms(staged - start), ms(ready - start), ms(Clock::now() - ready));
  }
}

int main() {
  // Exercise thread-local destruction after the last app has released its text domain.
  std::thread([] {
    CHECK(SUCCEEDED(OleInitialize(nullptr)));
    const int64_t local = nb_host_app_create_warp();
    CHECK(local != 0);
    test_styled_fonts(local);
    test_private_fonts(local);
    nb_host_app_destroy(local);
    OleUninitialize();
  }).join();
  SetEnvironmentVariableW(L"NATIVEBIT_TEST_D3D_DEBUG",L"1");
  const int64_t app = nb_host_app_create_warp();
  SetEnvironmentVariableW(L"NATIVEBIT_TEST_D3D_DEBUG",nullptr);
  CHECK(app != 0 && nb_host_app_is_warp(app) == 1 && nb_host_app_d3d11_available(app) == 1);
  CHECK(nb_host_app_caps(app) == kWarpCaps);
  uint32_t counts[5]{};
  CHECK(nb_host_app_resource_counts(0, counts) == 0);
  CHECK(nb_host_app_resource_counts(app, nullptr) == 0);
  CHECK(nb_host_app_resource_counts(app, counts) == 1 && counts[4] == 0);
  CHECK(nb_host_app_configure_atlas(app, 64, 1) == 1);
  const int64_t target = nb_host_offscreen_create(app, kWidth, kHeight);
  CHECK(target != 0);
  test_nbfp(target);
  test_png(target);
  test_box_fill(target);
  test_fill_jumps(target);
  test_strokes(target);
  blur_app = app;
  CHECK(check_shadow_pixels(app));
  CHECK(check_group_pixels(app));
  CHECK(check_curve_pixels(app));
  CHECK(check_ink_pixels(app));
  CHECK(check_matrix_pixels(app));
  {
    auto fpTarget = nb_test_offscreen(app, nb_bt_w, nb_bt_h, true);
    CHECK(fpTarget);
    const uint16_t rgba[] = {0x4400, 0xb400, 0x3800, 0x3c00};
    CHECK(!nb_host_linear(app, 1, 1, rgba, 3));
    auto key = nb_host_linear(app, 1, 1, rgba, 4);
    CHECK(key);
    NbBlurTest test{};
    auto *entry = nb_bt_entry(&test, NB_EXT_SURFACE_QUAD, NB_CAP_OFFSCREEN_SURFACE);
    entry->p[0] = uint32_t(key);
    entry->p[1] = uint32_t(key >> 32);
    entry->p[2] = 65535;
    CHECK(!nb_win_write_gpu(app, entry->p[0], entry->p[1], 16, nullptr,
                            [](void *, ID3D11Texture2D *, ID3D11RenderTargetView *) { return true; }));
    nb_bt_quad(&test, 10, 20, 8, 8, 0);
    CHECK(nb_bt_submit(&test, fpTarget) == NB_SUBMIT_ACCEPTED);
    uint16_t got[4]{};
    CHECK(nb_test_float_pixel(fpTarget, 13, 23, got));
    CHECK(std::memcmp(got, rgba, 8) == 0);
    const uint16_t wanted[][4] = {{0x3c00,0xac00,0x3000,0x3c00},
                                 {0x3800,0,0x2f1c,0x3c00}, {0x3a6e,0,0x3176,0x3c00}};
    test.caps |= NB_CAP_VISUAL;
    test.visual_count = 2;
    test.visual[0].op = 2;
    test.visual[0].sigma = .5f;
    test.visual[1].op = 9;
    test.visual[1].sigma = -2;
    for (unsigned kind = 0; kind < 3; ++kind) {
      test.visual[1].start = kind;
      CHECK(nb_bt_submit(&test, fpTarget) == NB_SUBMIT_ACCEPTED);
      CHECK(nb_test_float_pixel(fpTarget, 13, 23, got));
      for (int k = 0; k < 4; k++) CHECK(abs((int)got[k] - wanted[kind][k]) <= 1);
    }
    test.visual[1].sigma = 25;
    CHECK(nb_bt_submit(&test, fpTarget) != NB_SUBMIT_ACCEPTED);
    Microsoft::WRL::ComPtr<ID3D11InfoQueue> messages;
    nb_win_surface_device(app).As(&messages);
    if (messages) messages->ClearStoredMessages();
    CHECK(check_wide_scene(app, fpTarget, key, nb_test_float_scene));
    if (!messages) puts("WARP debug layer unavailable");
    else {
      const auto count=messages->GetNumStoredMessages();
      bool clean=true;
      for (UINT64 i=0;i<count;++i) {
        SIZE_T bytes=0;
        CHECK(SUCCEEDED(messages->GetMessage(i,nullptr,&bytes)));
        std::vector<unsigned char> storage(bytes);
        auto *message=reinterpret_cast<D3D11_MESSAGE *>(storage.data());
        CHECK(SUCCEEDED(messages->GetMessage(i,message,&bytes)));
        std::fprintf(stderr,"WARP debug: %s\n",message->pDescription);
        if (message->Severity<=D3D11_MESSAGE_SEVERITY_WARNING) clean=false;
      }
      CHECK(clean);
      puts("WARP debug validation passed");
    }
    nb_host_surface_destroy(app, entry->p[0], entry->p[1]);
    nb_host_offscreen_destroy(fpTarget);
    puts("FLOAT_D3D11_PASS");
  }
  CHECK(check_backdrop_blur_pixels(app, [](int n) { return nb_win_test_fail_blur(blur_app, n); }));
  test_icon(app, target);
  uint32_t surface[2]{};
  test_surface(app, target, surface);
  test_surface_tile(app, target);
  test_upload_pixels(app, target);
  test_dwrite(app, target);
  test_zoom(app, target);
  test_styled_fonts(app);
  test_styled_colors(app, target);
  test_ink_fill(app, target);
  test_mixed_table(app, target);
  test_styled_ellipsis(app);
  test_inline_box(app, target);
  test_styled_cut_state(app);
  test_right_to_left_cut(app);
  test_line_spans(app);
  CHECK(check_line_end_blanks(app));
  CHECK(nb_host_app_shape_count(app) == 0);
  test_logical_window(app);
  test_recover(app, target, surface);
  test_damage(app);
  test_images(app);
  nb_host_offscreen_destroy(target);
  nb_host_app_destroy(app);
  const int64_t turned = nb_host_app_create_warp();
  CHECK(check_turn_pixels(turned));
  nb_host_app_destroy(turned);
  test_outlines();
  std::puts("WIN_RENDER_DWRITE_TEST_PASS");
  return EXIT_SUCCESS;
}
