// Apple-shared layer smoke suite (`docs/phase4-spec.md` §3.2).
// Links ONLY platform/apple/native/*.m + nb_apple_test_stubs.m, so it builds and runs unchanged on
// macOS and the iOS simulator: NBFP/NBEX offscreen rendering, CoreText paragraphs + R8/BGRA8 dual
// atlas, ImageIO PNG round-trip, and the lock-free background GPU submission gate.

#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#include <stdio.h>
#include "platform/common/nb_box_fill.h"
#include "platform/common/tests/backdrop_blur_pixels.h"
#include "platform/common/tests/line_end_blanks.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#import "platform/apple/native/nb_apple_internal.h"
#include "platform/common/tests/turn_pixels.h"
#include "platform/common/tests/shadow_pixels.h"
#include "platform/common/tests/group_pixels.h"
#include "platform/common/tests/curve_pixels.h"
#include "platform/common/tests/ink_pixels.h"
#include "platform/common/tests/matrix_pixels.h"
#include "platform/common/tests/damage_pixels.h"

static uint64_t nb_dt_area(int64_t target) {
  return ((__bridge NbOffscreenTarget *)(void *)(uintptr_t)target).damage.paintedPixels;
}


extern int32_t g_nb_test_stub_surface_notifications;
extern int32_t g_nb_test_stub_cleanup_calls;

static int g_checks = 0;

#define CHECK(cond)                                                                   \
  do {                                                                                \
    if (!(cond)) {                                                                    \
      fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);                \
      exit(1);                                                                        \
    }                                                                                 \
    g_checks++;                                                                       \
  } while (0)

#define VIEW_W 96U
#define VIEW_H 48U

typedef struct {
  NbCmdWire cmds[8];
  uint32_t cmd_count;
  NbQuad quads[8];
  uint32_t quad_count;
} NbTestFrame;

static void frame_add_quad(NbTestFrame *f, float x, float y, float w, float h, uint32_t rgba) {
  NbQuad q;
  memset(&q, 0, sizeof(q));
  q.x = x;
  q.y = y;
  q.w = w;
  q.h = h;
  q.fill_rgba = rgba;
  NbCmdWire c;
  memset(&c, 0, sizeof(c));
  c.tag = NB_CMD_DRAW_QUAD_RANGE;
  c.w1 = f->quad_count;
  c.w2 = 1U;
  f->quads[f->quad_count++] = q;
  f->cmds[f->cmd_count++] = c;
}

static void frame_add_shape(
    NbTestFrame *f, uint32_t shape_id, uint32_t line_count, float ox, float oy, uint32_t rgba) {
  NbCmdWire c;
  memset(&c, 0, sizeof(c));
  c.tag = NB_CMD_DRAW_SHAPE;
  c.w1 = shape_id;
  c.w2 = 0U;
  c.w3 = line_count;
  memcpy(&c.w4, &ox, sizeof(float));
  memcpy(&c.w5, &oy, sizeof(float));
  c.w6 = rgba;
  c.w7 = 65535U;
  f->cmds[f->cmd_count++] = c;
}

static NSData *frame_encode(const NbTestFrame *f, uint32_t frame_id, uint32_t clear_rgba) {
  NbFrameHeader hdr;
  memset(&hdr, 0, sizeof(hdr));
  hdr.magic = NB_FRAME_MAGIC;
  hdr.version = NB_FRAME_VERSION;
  hdr.flags = 1U;
  hdr.frame_id = frame_id;
  hdr.clear_rgba = clear_rgba;
  hdr.viewport_w_px = VIEW_W;
  hdr.viewport_h_px = VIEW_H;
  hdr.scale_factor = 1.0f;
  hdr.cmd_count = f->cmd_count;
  hdr.quad_count = f->quad_count;
  hdr.cmd_offset = (uint32_t)sizeof(NbFrameHeader);
  hdr.quad_offset = hdr.cmd_offset + f->cmd_count * (uint32_t)sizeof(NbCmdWire);
  hdr.total_bytes = hdr.quad_offset + f->quad_count * (uint32_t)sizeof(NbQuad);
  NSMutableData *out = [NSMutableData dataWithBytes:&hdr length:sizeof(hdr)];
  [out appendBytes:f->cmds length:f->cmd_count * sizeof(NbCmdWire)];
  [out appendBytes:f->quads length:f->quad_count * sizeof(NbQuad)];
  return out;
}

static int32_t submit(int64_t target, NSData *base, NSData *sidecar) {
  return nb_host_offscreen_submit_ext(
      target,
      (const uint8_t *)base.bytes,
      (int32_t)base.length,
      sidecar != nil ? (const uint8_t *)sidecar.bytes : NULL,
      sidecar != nil ? (int32_t)sidecar.length : 0);
}

static const uint8_t *px_at(const uint8_t *rgba, uint32_t x, uint32_t y) {
  return rgba + ((size_t)y * VIEW_W + x) * 4U;
}

static BOOL near_u8(uint8_t v, int want, int tol) {
  int d = (int)v - want;
  return d >= -tol && d <= tol;
}

static NSData *simple_quad_frame(uint32_t frame_id) {
  NbTestFrame f;
  memset(&f, 0, sizeof(f));
  frame_add_quad(&f, 0.0f, 0.0f, 16.0f, 16.0f, 0xFF0000FFU);
  return frame_encode(&f, frame_id, 0xFFFFFFFFU);
}

static BOOL wait_in_flight_zero(int64_t appH) {
  for (int spin = 0; spin < 2000; spin++) {
    if (nb_apple_app_in_flight_cb_count(appH) == 0) {
      return YES;
    }
    usleep(1000);
  }
  return NO;
}

enum {
  FACE_BOLD = 3U,
  FACE_ITALIC = 4U,
  FACE_MONO = 8U,
  STYLE_NOWRAP = 0x10U,
  STYLE_ELLIPSIS = 0x20U,
  RUN_COLORED = 0x10U,
  SCALE_ONE = 0x3F800000U,
};

static const uint32_t kMono[] = {FACE_MONO, 0U};

static void test_mark_edges(int64_t appH) {
  for (NSString *text in @[@"x̂q̃x̂q̃ link", @"ที่นี่", @"हिन्दी", @"שָלוֹם", @"مُحَمَد"]) {
    uint16_t buf[64];
    int32_t n = (int32_t)text.length;
    [text getCharacters:buf range:NSMakeRange(0, text.length)];
    for (int gap = 0; gap <= 4; gap += gap ? 3 : 1) {
      const uint32_t words[] = {64, 0, gap == 1 ? SCALE_ONE : 0x40800000U};
      uint32_t meta[4];
      float size[2], a, b, spans[8];
      uint32_t sid = nb_host_shape_styled(appH, buf, n, 16, -1, gap ? words : NULL, gap ? 3 : 0,
                                          0, meta, size);
      CHECK(sid && nb_host_shape_caret_x(appH, sid, 0, 0, &a));
      CHECK(nb_host_shape_caret_x(appH, sid, 0, n, &b));
      CHECK(fabsf(fabsf(a - b) - size[0]) < 0.05f);
      CHECK(nb_host_shape_line_spans(appH, sid, 0, 0, n, spans, 4) == 1);
      CHECK(fabsf(spans[1] - spans[0] - size[0]) < 0.05f);
      if ([text hasSuffix:@"link"]) {
        CTLineRef line = nb_resolve_domain(appH).shapeTable[@(sid)].lines[0].ct_line;
        double link = -1;
        for (id object in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
          CTRunRef run = (__bridge CTRunRef)object;
          for (CFIndex i = 0; i < CTRunGetGlyphCount(run); ++i) {
            CFIndex index;
            CTRunGetStringIndices(run, CFRangeMake(i, 1), &index);
            if (index == n - 4) {
              CGPoint point;
              CTRunGetPositions(run, CFRangeMake(i, 1), &point);
              link = point.x;
            }
          }
        }
        CHECK(nb_host_shape_line_spans(appH, sid, 0, n - 4, n, spans, 4) == 1);
        CHECK(link >= 0 && fabs(spans[0] - link) < 0.05);
      }
      for (float x = 0; x <= size[0]; x += 0.25f) {
        int32_t at;
        CHECK(nb_host_shape_utf16_for_x(appH, sid, 0, x, &at));
        CHECK(at == n || [text rangeOfComposedCharacterSequenceAtIndex:at].location == (NSUInteger)at);
      }
      nb_host_release_shape(appH, sid);
    }
  }
}

static void test_mono_without_runs(int64_t appH) {
  const uint16_t narrow[] = {'i', 'i', 'i', 'i'};
  const uint16_t wide[] = {'M', 'M', 'M', 'M'};
  uint32_t meta[4] = {0};
  float narrow_size[2] = {0.0f};
  float wide_size[2] = {0.0f};
  uint32_t narrow_id =
      nb_host_shape_styled(appH, narrow, 4, 20.0f, -1.0f, kMono, 2, 0U, meta, narrow_size);
  uint32_t wide_id =
      nb_host_shape_styled(appH, wide, 4, 20.0f, -1.0f, kMono, 2, 0U, meta, wide_size);
  CHECK(narrow_id != 0U && wide_id != 0U);
  CHECK(narrow_size[0] > 0.0f && narrow_size[0] == wide_size[0]);
  const uint32_t tracked[] = {FACE_MONO | 64U, 0U, SCALE_ONE, 1U, 3U, FACE_MONO,
                              SCALE_ONE, 0U, 0x40000000U};
  float spaced[2] = {0};
  uint32_t id = nb_host_shape_styled(appH, narrow, 4, 20.0f, -1.0f, tracked, 9, 0U, meta, spaced);
  CHECK(id != 0U && fabsf(spaced[0] - narrow_size[0] - 6.0f) < 0.05f);
  float caret = 0.0f, spans[4] = {0};
  CHECK(nb_host_shape_caret_x(appH, id, 0, 2, &caret) == 1);
  CHECK(fabsf(caret - narrow_size[0] / 2 - 3.0f) < 0.05f);
  CHECK(nb_host_shape_line_spans(appH, id, 0, 0, 4, spans, 2) == 1);
  CHECK(fabsf(spans[1] - spans[0] - spaced[0]) < 0.05f);
  const uint32_t mixed[] = {FACE_MONO | 64U, 0U, 0U, 0U, 2U, FACE_MONO, SCALE_ONE, 0U, 0x40800000U};
  uint32_t boundary = nb_host_shape_styled(appH, narrow, 4, 20, -1, mixed, 9, 0, meta, spaced);
  CHECK(nb_host_shape_caret_x(appH, boundary, 0, 2, &caret) == 1);
  CHECK(fabsf(caret - narrow_size[0] / 2 - 8.0f) < 0.05f);
  nb_host_release_shape(appH, boundary);
  const uint16_t clusters[] = {'e', 0x0301, 0xD83D, 0xDC69, 0x200D, 0xD83D, 0xDCBB};
  float before[2], after[2];
  const uint32_t spacing[] = {64U, 0U, 0x40000000U};
  uint32_t a = nb_host_shape_paragraph(appH, clusters, 7, 20.0f, -1.0f, meta, before);
  uint32_t b = nb_host_shape_styled(appH, clusters, 7, 20.0f, -1.0f, spacing, 3, 0U, meta, after);
  CHECK(a && b && fabsf(after[0] - before[0] - 4.0f) < 0.05f);
  nb_host_release_shape(appH, a);
  nb_host_release_shape(appH, b);
  nb_host_release_shape(appH, id);
  nb_host_release_shape(appH, narrow_id);
  nb_host_release_shape(appH, wide_id);

  narrow_id = nb_host_shape_paragraph(appH, narrow, 4, 20.0f, -1.0f, meta, narrow_size);
  wide_id = nb_host_shape_paragraph(appH, wide, 4, 20.0f, -1.0f, meta, wide_size);
  CHECK(narrow_id != 0U && wide_id != 0U);
  CHECK(narrow_size[0] > 0.0f && narrow_size[0] < wide_size[0]);
  nb_host_release_shape(appH, narrow_id);
  nb_host_release_shape(appH, wide_id);
}

static void test_wrap_and_caret_with_out_of_range_runs(int64_t appH) {
  const uint16_t text[] = {'M', 'M', ' ', 'M', 'M'};
  const uint32_t face = FACE_MONO | FACE_BOLD | RUN_COLORED;
  const uint32_t words[] = {
      FACE_MONO, 0U,
      (uint32_t)-3, 2U, face, SCALE_ONE, 0xFF0000FFU,
      3U, 99U, face, SCALE_ONE, 0xFF0000FFU,
      4U, 3U, face, SCALE_ONE, 0xFF0000FFU,
      99U, 100U, face, SCALE_ONE, 0xFF0000FFU,
      2U, 2U, face, SCALE_ONE, 0xFF0000FFU,
  };
  uint32_t meta[4] = {0};
  float size2[2] = {0.0f};
  uint32_t sid =
      nb_host_shape_styled(appH, text, 5, 20.0f, 30.0f, words, 27, 0U, meta, size2);
  CHECK(sid != 0U && meta[0] == sid);
  CHECK(meta[2] >= 2U);
  float caret = -1.0f;
  CHECK(nb_host_shape_caret_x(appH, sid, 0, 1, &caret) == 1 && caret > 0.0f);
  nb_host_release_shape(appH, sid);
}

// `Hello world` in a width that holds only a part of it, then cut by `max_lines`.
static void test_ellipsis_and_queries(int64_t appH) {
  const uint16_t text[] = {'H', 'e', 'l', 'l', 'o', ' ', 'w', 'o', 'r', 'l', 'd'};
  const uint32_t cut[] = {STYLE_NOWRAP | STYLE_ELLIPSIS, 0U};
  const uint32_t two_lines[] = {STYLE_ELLIPSIS, 1U};
  uint32_t meta[4] = {0};
  float full[2] = {0.0f};
  float size2[2] = {0.0f};
  int32_t ints[6] = {0};
  float floats[18] = {0.0f};
  uint32_t sid = nb_host_shape_styled(appH, text, 11, 20.0f, 1000.0f, cut, 2, 0U, meta, full);
  CHECK(sid != 0U);
  CHECK(nb_host_shape_read_lines(appH, sid, ints, floats, 2) == 1 && ints[1] == 11);
  CHECK(ints[2] == NB_LINE_WHOLE);
  nb_host_release_shape(appH, sid);

  for (int pass = 0; pass < 2; pass++) {
    float width = full[0] * 0.7f;
    sid = nb_host_shape_styled(
        appH, text, 11, 20.0f, width, pass == 0 ? cut : two_lines, 2, 0U, meta, size2);
    CHECK(sid != 0U && meta[2] == 1U && size2[0] <= width);
    CHECK(nb_host_shape_read_lines(appH, sid, ints, floats, 2) == 1);
    CHECK(ints[0] == 0 && ints[1] > 2 && ints[1] < 11 && text[ints[1] - 1] != ' ');
    CHECK(ints[2] == NB_LINE_DOTTED);
    int32_t hit = -1;
    CHECK(nb_host_shape_utf16_for_x(appH, sid, 0, 5000.0f, &hit) == 1 && hit == ints[1]);
    CHECK(nb_host_shape_glyph_utf16_for_x(appH, sid, 0, size2[0] - 1.0f, &hit) == 1);
    CHECK(hit == ints[1] - 1);
    float caret = -1.0f;
    CHECK(nb_host_shape_caret_x(appH, sid, 0, ints[1], &caret) == 1);
    // The `…` is wider than nothing and sits after the last caret.
    CHECK(caret > 0.0f && caret < size2[0] - 1.0f);
    nb_host_release_shape(appH, sid);
  }

  // Two of three lines: only the second one hides text, and an empty line can do so as well.
  const uint16_t lines3[] = {'a', '\n', '\n', 'b'};
  const uint32_t no_dots[] = {0U, 2U};
  sid = nb_host_shape_styled(appH, lines3, 4, 20.0f, -1.0f, no_dots, 2, 0U, meta, size2);
  CHECK(nb_host_shape_read_lines(appH, sid, ints, floats, 2) == 2);
  CHECK(ints[2] == NB_LINE_WHOLE && ints[4] == 0 && ints[5] == NB_LINE_HIDDEN);
  nb_host_release_shape(appH, sid);
}

// Latin, Arabic, Latin: the range over both direction changes has a gap.
static void test_line_spans_bidi(int64_t appH) {
  for (NSString *mixed in @[@"File 42 שלום", @"File 42 مرحبا"]) {
    uint16_t buf[32];
    [mixed getCharacters:buf range:NSMakeRange(0, mixed.length)];
    for (uint32_t flag = 128; flag <= 256; flag *= 2) {
      const uint32_t words[] = {flag, 0};
      uint32_t meta[4];
      float size[2], latin[4], other[4], caret;
      uint32_t id = nb_host_shape_styled(appH, buf, (int32_t)mixed.length, 20, -1, words, 2,
                                          0, meta, size);
      CHECK(id && nb_host_shape_line_spans(appH, id, 0, 0, 1, latin, 2) == 1);
      CHECK(nb_host_shape_line_spans(appH, id, 0, 8, 9, other, 2) == 1);
      CHECK((latin[0] > other[0]) == (flag == 256U));
      CHECK(nb_host_shape_caret_x(appH, id, 0, 1, &caret) && fabsf(caret - latin[1]) < 0.1f);
      CHECK(nb_host_shape_caret_x(appH, id, 0, 9, &caret) && fabsf(caret - other[0]) < 0.1f);
      nb_host_release_shape(appH, id);
    }
  }
  const uint16_t text[] = {'a', 'b', ' ', 0x0633U, 0x0644U, 0x0627U, 0x0645U, ' ', 'c', 'd'};
  uint32_t meta[4] = {0};
  float size2[2] = {0.0f};
  float spans[8] = {0.0f};
  uint32_t sid = nb_host_shape_styled(appH, text, 10, 20.0f, -1.0f, kMono, 2, 0U, meta, size2);
  CHECK(sid != 0U);
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 0, 10, spans, 4) == 1);
  CHECK(fabsf(spans[0]) < 0.1f && fabsf(spans[1] - size2[0]) < 0.1f);
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 0, 5, spans, 4) == 2);
  CHECK(spans[0] < spans[1] && spans[1] < spans[2] && spans[2] < spans[3]);
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 0, 5, spans, 1) == 2);
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 4, 4, spans, 4) == 0);
  CHECK(nb_host_shape_line_spans(appH, sid, 1, 0, 5, spans, 4) == -1);
  nb_host_release_shape(appH, sid);
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 0, 5, spans, 4) == -1);

  // In the system font a final yeh starts with its dots, right of the edge of its run.
  const uint16_t words[] = {'a', ' ', 0x0639U, 0x0631U, 0x0628U, 0x064AU, ' ', 0x0641U, 0x064AU,
                            ' ', 'b'};
  const uint32_t plain[] = {0U, 0U};
  sid = nb_host_shape_styled(appH, words, 11, 16.0f, -1.0f, plain, 2, 0U, meta, size2);
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 2, 9, spans, 4) == 1);
  float right = spans[1];
  CHECK(nb_host_shape_line_spans(appH, sid, 0, 9, 11, spans, 4) == 1);
  CHECK(fabsf(spans[0] - right) < 0.1f);
  nb_host_release_shape(appH, sid);
}

static void test_recolor_shares_lines(int64_t appH) {
  const uint16_t text[] = {'H', 'H', 'H', 'H'};
  uint32_t words[] = {FACE_MONO, 0U, 0U, 2U, FACE_MONO | RUN_COLORED, SCALE_ONE, 0xFF0000FFU};
  uint32_t meta[4] = {0};
  float size2[2] = {0.0f};
  NbResourceDomain *domain = nb_resolve_domain(appH);
  uint32_t sid = nb_host_shape_styled(appH, text, 4, 20.0f, -1.0f, words, 7, 0U, meta, size2);
  NSUInteger live = domain.shapeTable.count;
  uint64_t calls = domain.shapeCalls;
  CTLineRef line = domain.shapeTable[@(sid)].lines[0].ct_line;
  float width = size2[0];
  BOOL ok = sid != 0U && line != NULL;
  for (uint32_t i = 0; i < 1000U; i++) {
    words[6] = 0xFF000000U | i;
    uint32_t next = nb_host_shape_styled(appH, text, 4, 20.0f, -1.0f, words, 7, sid, meta, size2);
    ok = ok && next != 0U && next != sid && meta[0] == next && size2[0] == width;
    nb_host_release_shape(appH, sid);
    ok = ok && domain.shapeTable.count == live &&
         domain.shapeTable[@(next)].lines[0].ct_line == line &&
         domain.shapeTable[@(next)].colors[0].rgba == words[6];
    sid = next;
  }
  CHECK(ok);
  CHECK(domain.shapeCalls == calls);
  nb_host_release_shape(appH, sid);
  CHECK(domain.shapeTable.count == live - 1U);
  // A shape that is gone cannot be shared. The host shapes again and does not fail.
  uint32_t fresh = nb_host_shape_styled(appH, text, 4, 20.0f, -1.0f, words, 7, sid, meta, size2);
  CHECK(fresh != 0U && fresh != sid && domain.shapeCalls == calls + 1ULL);
  nb_host_release_shape(appH, fresh);
}

static void test_faces_differ(int64_t appH) {
  const uint16_t text[] = {'M', 'a', 'x', 'i'};
  NSMutableSet<NSString *> *names = [NSMutableSet set];
  for (uint32_t face = 0U; face < 8U; face++) {
    const uint32_t words[] = {face, 0U};
    uint32_t meta[4] = {0};
    float size2[2] = {0.0f};
    uint32_t sid = nb_host_shape_styled(appH, text, 4, 20.0f, -1.0f, words, 2, 0U, meta, size2);
    CHECK(sid != 0U && size2[0] > 0.0f);
    NbHostShapedParagraph *para = nb_resolve_domain(appH).shapeTable[@(sid)];
    CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(CTLineGetGlyphRuns(para.lines[0].ct_line), 0);
    CTFontRef font =
        (CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
    [names addObject:nb_font_cache_prefix(font, 2.0f)];
    nb_host_release_shape(appH, sid);
  }
  // The glyph cache is keyed by this prefix, so two faces must not share one.
  CHECK(names.count == 8U);
}

static void test_run_color_and_gap(int64_t appH, int64_t target, uint8_t *rgba, int32_t cap) {
  const uint16_t text[] = {'H', 'H', 'H', 'H'};
  const uint32_t words[] = {
      FACE_MONO, 0U, 0U, 2U, FACE_MONO | RUN_COLORED, SCALE_ONE, 0xFF0000FFU};
  uint32_t meta[4] = {0};
  float size2[2] = {0.0f};
  uint32_t sid = nb_host_shape_styled(appH, text, 4, 20.0f, -1.0f, words, 7, 0U, meta, size2);
  CHECK(sid != 0U && meta[2] == 1U);

  NbTestFrame frame = {0};
  frame_add_shape(&frame, sid, meta[2], 2.0f, 2.0f, 0xFF000000U);
  CHECK(submit(target, frame_encode(&frame, 100U, 0xFFFFFFFFU), nil) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_offscreen_read_rgba(target, rgba, cap) == cap);

  float split_x = 2.0f + size2[0] * 0.5f;
  BOOL red_ink = NO;
  BOOL black_ink = NO;
  for (uint32_t y = 0; y < VIEW_H; y++) {
    for (uint32_t x = 0; x < VIEW_W; x++) {
      const uint8_t *p = px_at(rgba, x, y);
      if (x < split_x && p[0] > 200U && p[1] < 100U && p[2] < 100U) {
        red_ink = YES;
      }
      if (x >= split_x && p[0] < 100U && p[1] < 100U && p[2] < 100U) {
        black_ink = YES;
      }
    }
  }
  CHECK(red_ink);
  CHECK(black_ink);
  nb_host_release_shape(appH, sid);
}

// The blanks of right-to-left text that does not wrap have their place on the left of its letters.
static void test_blanks_before_ink(int64_t appH, int64_t target, uint8_t *rgba, int32_t cap) {
  const uint16_t text[] = {0x05D0U, 0x05D1U, 0x05D2U, 0x3000U, 0x3000U};
  uint32_t meta[4] = {0};
  float size2[2] = {0.0f};
  uint32_t sid = nb_host_shape_styled(appH, text, 5, 16.0f, -1.0f, kMono, 2, 0U, meta, size2);
  NbTestFrame frame = {0};
  frame_add_shape(&frame, sid, meta[2], 0.0f, 2.0f, 0xFF000000U);
  CHECK(submit(target, frame_encode(&frame, 102U, 0xFFFFFFFFU), nil) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_offscreen_read_rgba(target, rgba, cap) == cap);
  uint32_t left = VIEW_W, right = 0U;
  for (uint32_t i = 0; i < VIEW_W * VIEW_H; i++) {
    if (rgba[i * 4U] < 100U) {
      left = MIN(left, i % VIEW_W);
      right = MAX(right, i % VIEW_W);
    }
  }
  CHECK(left >= 30U && right > left + 10U && (float)right < size2[0]);
  nb_host_release_shape(appH, sid);
}

static void test_mono_emoji_color(int64_t appH, int64_t target, uint8_t *rgba, int32_t cap) {
  const uint16_t text[] = {'x', 0xD83DU, 0xDE00U};
  uint32_t meta[4] = {0};
  float size2[2] = {0.0f};
  uint32_t sid = nb_host_shape_styled(appH, text, 3, 24.0f, -1.0f, kMono, 2, 0U, meta, size2);
  CHECK(sid != 0U && meta[2] == 1U);

  NbTestFrame frame = {0};
  frame_add_shape(&frame, sid, meta[2], 2.0f, 2.0f, 0xFF000000U);
  CHECK(submit(target, frame_encode(&frame, 101U, 0xFFFFFFFFU), nil) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_offscreen_read_rgba(target, rgba, cap) == cap);

  BOOL emoji_ink = NO;
  for (uint32_t i = 0; i < VIEW_W * VIEW_H; i++) {
    const uint8_t *p = rgba + i * 4U;
    if (abs((int)p[0] - (int)p[2]) > 32) {
      emoji_ink = YES;
      break;
    }
  }
  CHECK(emoji_ink);
  nb_host_release_shape(appH, sid);
}

typedef enum {
  NB_TEST_PAINT_FULL,
  NB_TEST_PAINT_PARTIAL,
  NB_TEST_PAINT_UNCHANGED,
  NB_TEST_PAINT_REJECTED,
} NbTestPaint;

typedef struct {
  int64_t reference;
  int64_t retained;
  uint8_t previous_rgba[VIEW_W * VIEW_H * 4U];
} NbTestDamageTargets;

static void check_damage_frame(NbTestDamageTargets *targets, NbMetalDamage *damage,
                               const NbTestFrame *frame, uint32_t frame_id, NbTestPaint expected) {
  const uint64_t viewport_pixels = VIEW_W * VIEW_H;
  NSData *packet = frame_encode(frame, frame_id, 0x78B6522AU);
  uint64_t full = damage.full;
  uint64_t partial = damage.partial;
  uint64_t unchanged = damage.unchanged;
  uint64_t painted = damage.paintedPixels;
  uint64_t total = damage.totalPixels;
  BOOL rejected = expected == NB_TEST_PAINT_REJECTED;
  int32_t result = rejected ? NB_SUBMIT_NEED_RESHAPE : NB_SUBMIT_ACCEPTED;
  CHECK(submit(targets->reference, packet, nil) == result);
  CHECK(submit(targets->retained, packet, nil) == result);

  CHECK(damage.full == full + (expected == NB_TEST_PAINT_FULL));
  CHECK(damage.partial == partial + (expected == NB_TEST_PAINT_PARTIAL));
  CHECK(damage.unchanged == unchanged + (expected == NB_TEST_PAINT_UNCHANGED));
  CHECK(damage.totalPixels == total + (rejected ? 0U : viewport_pixels));
  uint64_t painted_delta = damage.paintedPixels - painted;
  if (expected == NB_TEST_PAINT_FULL) {
    CHECK(painted_delta == viewport_pixels);
  } else if (expected == NB_TEST_PAINT_PARTIAL) {
    CHECK(painted_delta > 0U && painted_delta <= viewport_pixels * 3U / 5U);
  } else {
    CHECK(painted_delta == 0U);
  }

  // Synchronous readback completes the accepted render before the next damage decision.
  uint8_t reference_rgba[VIEW_W * VIEW_H * 4U];
  uint8_t retained_rgba[sizeof(reference_rgba)];
  const int32_t cap = (int32_t)sizeof(reference_rgba);
  CHECK(nb_host_offscreen_read_rgba(targets->reference, reference_rgba, cap) == cap);
  CHECK(nb_host_offscreen_read_rgba(targets->retained, retained_rgba, cap) == cap);
  BOOL pixels_match = memcmp(reference_rgba, retained_rgba, sizeof(reference_rgba)) == 0;
  if (!pixels_match) {
    fprintf(stderr, "Metal damage RGBA mismatch for frame %u\n", frame_id);
  }
  CHECK(pixels_match);
  BOOL matches_previous =
      memcmp(reference_rgba, targets->previous_rgba, sizeof(reference_rgba)) == 0;
  CHECK(matches_previous == (rejected || expected == NB_TEST_PAINT_UNCHANGED));
  memcpy(targets->previous_rgba, reference_rgba, sizeof(reference_rgba));
}

static void test_box_fill(int64_t target, NbMetalDamage *damage) {
  struct {
    NbSidecarHeader header;
    NbSidecarEntry entry;
    NbSidecarStop stops[2];
  } side = {
      .header = {.magic = NB_SIDECAR_MAGIC, .version = NB_SIDECAR_VERSION,
                 .frame_id = 110U, .required_caps = NB_CAP_BOX_FILL,
                 .entry_count = 1U, .total_bytes = sizeof(side), .stop_count = 2U},
      .entry = {.kind = NB_EXT_FILL_QUAD, .p = {NB_FILL_LINEAR | (2U << 8)}},
      .stops = {{0.0f, 0x800000FFU}, {1.0f, 0xFFFF0000U}},
  };
  const float line[] = {0.5f, 1.0f / 32.0f, 0.0f};
  memcpy(side.entry.p + 2, line, sizeof(line));
  const uint8_t *bytes = (const uint8_t *)&side;
  const uint32_t quad = NB_CMD_DRAW_QUAD_RANGE;
  NbBoxFill fill;
  CHECK(nb_sidecar_expected_bytes(&side.header) == sizeof(side));
  CHECK(nb_read_box_fill(bytes, &side.header, &side.entry, quad, 0U, &fill));
  CHECK(fill.shape == NB_FILL_LINEAR && fill.count == 2U && fill.f[1] == line[1]);
  CHECK(fill.colors[0][0] == 128.0f / 255.0f && fill.colors[0][3] == fill.colors[0][0]);
  CHECK(fill.offsets[1] == 1.0f && fill.colors[1][2] == 1.0f);
  CHECK(!nb_read_box_fill(bytes, &side.header, &side.entry, quad, 1U, &fill));
  side.stops[1].offset = NAN;
  CHECK(!nb_read_box_fill(bytes, &side.header, &side.entry, quad, 0U, &fill));
  side.stops[1].offset = 1.0f;

  // A border and text need the ink bit, text has no border, and nothing else takes a fill.
  for (uint32_t ink = 0U; ink < 2U; ++ink) {
    side.header.required_caps = NB_CAP_BOX_FILL | (ink ? NB_CAP_INK_FILL : 0U);
    for (uint32_t place = 0U; place < 4U; ++place) {
      side.entry.p[7] = place;
      BOOL on_quad = place == 0U || (ink && place == NB_FILL_ON_BORDER);
      CHECK(!!nb_read_box_fill(bytes, &side.header, &side.entry, quad, 0U, &fill) == on_quad);
      CHECK(!on_quad || fill.on_border == place);
      CHECK(!!nb_read_box_fill(bytes, &side.header, &side.entry, NB_CMD_DRAW_SHAPE, 0U, &fill) ==
            (ink && place == 0U));
      CHECK(!nb_read_box_fill(bytes, &side.header, &side.entry, NB_CMD_PUSH_CLIP, 0U, &fill));
    }
  }
  side.header.required_caps = NB_CAP_BOX_FILL;
  side.entry.p[7] = 0U;

  // Stripes have their stops at 0 and 1 and nowhere else.
  NbSidecarEntry stripes = side.entry;
  const float lines[] = {0.0f, 3.0f, 8.0f};
  stripes.p[0] = NB_FILL_STRIPES | (2U << 8);
  memcpy(stripes.p + 2, lines, sizeof(lines));
  CHECK(nb_read_box_fill(bytes, &side.header, &stripes, quad, 0U, &fill));
  const float places[][2] = {{0.0f, 0.5f}, {0.0f, 2.0f}, {-1.0f, 1.0f}, {0.5f, 1.0f}};
  for (size_t i = 0; i < sizeof(places) / sizeof(places[0]); ++i) {
    side.stops[0].offset = places[i][0];
    side.stops[1].offset = places[i][1];
    CHECK(!nb_read_box_fill(bytes, &side.header, &stripes, quad, 0U, &fill));
    CHECK(nb_read_box_fill(bytes, &side.header, &side.entry, quad, 0U, &fill));
  }
  side.stops[0].offset = 0.0f;
  side.stops[1].offset = 1.0f;

  NbTestFrame frame = {0};
  frame_add_quad(&frame, 0, 0, 32, 32, 0U);
  NSData *base = frame_encode(&frame, 110U, 0xFFFFFFFFU);
  uint64_t full = damage.full, unchanged = damage.unchanged;
  for (int i = 0; i < 3; ++i) {
    if (i == 2) {
      side.stops[1].rgba = 0xFF00FF00U;
      side.entry.p[7] = NB_FILL_ON_BORDER;
      CHECK(submit(target, base, [NSData dataWithBytes:bytes length:sizeof(side)]) ==
            NB_SUBMIT_UNSUPPORTED_FEATURE);
      side.entry.p[7] = 0U;
    }
    CHECK(submit(target, base, [NSData dataWithBytes:bytes length:sizeof(side)]) == NB_SUBMIT_ACCEPTED);
    uint8_t rgba[VIEW_W * VIEW_H * 4U];
    const int32_t cap = (int32_t)sizeof(rgba);
    CHECK(nb_host_offscreen_read_rgba(target, rgba, cap) == cap);
    CHECK(px_at(rgba, 30, 16)[i == 2 ? 1 : 2] > 240U);
    CHECK(damage.full == full + 1U);
    CHECK(damage.partial == (i == 2));
    CHECK(damage.unchanged == unchanged + (i != 0));
  }
  side.entry.p[7] = NB_FILL_ON_BORDER;
  CHECK(submit(target, base, [NSData dataWithBytes:bytes length:sizeof(side)]) ==
        NB_SUBMIT_UNSUPPORTED_FEATURE);
}

static void test_metal_damage(int64_t appH) {
  NbTestDamageTargets targets = {
      .reference = nb_host_offscreen_create(appH, (int32_t)VIEW_W, (int32_t)VIEW_H),
      .retained = nb_host_offscreen_create(appH, (int32_t)VIEW_W, (int32_t)VIEW_H),
  };
  CHECK(targets.reference != 0 && targets.retained != 0);
  NbOffscreenTarget *reference = (__bridge NbOffscreenTarget *)(void *)(uintptr_t)targets.reference;
  NbOffscreenTarget *retained = (__bridge NbOffscreenTarget *)(void *)(uintptr_t)targets.retained;
  reference.damage = nil;
  NbMetalDamage *damage = [NbMetalDamage new];
  retained.damage = damage;

  const unichar text[] = {'H', 'i'};
  uint32_t meta[4] = {0};
  float size[2] = {0};
  uint32_t shape = nb_host_shape_paragraph(appH, text, 2, 12.0f, -1.0f, meta, size);
  CHECK(shape != 0U && meta[2] == 1U);

  NbTestFrame frame = {0};
  frame_add_quad(&frame, 13.0f, 12.0f, 12.0f, 13.0f, 0xA0B4C828U);
  frame.cmds[frame.cmd_count++] =
      (NbCmdWire){.tag = NB_CMD_PUSH_CLIP, .w1 = 8U, .w2 = 6U, .w3 = 34U, .w4 = 25U};
  frame.cmds[frame.cmd_count++] =
      (NbCmdWire){.tag = NB_CMD_PUSH_CLIP, .w1 = 19U, .w2 = 2U, .w3 = 30U, .w4 = 22U};
  uint32_t moving_quad = frame.quad_count;
  frame_add_quad(&frame, 12.0f, 4.0f, 18.0f, 14.0f, 0xA02040F0U);
  frame_add_quad(&frame, 24.0f, 10.0f, 14.0f, 10.0f, 0x70904030U);
  frame.cmds[frame.cmd_count++] = (NbCmdWire){.tag = NB_CMD_POP_CLIP};
  frame.cmds[frame.cmd_count++] = (NbCmdWire){.tag = NB_CMD_POP_CLIP};
  uint32_t text_cmd = frame.cmd_count;
  frame_add_shape(&frame, shape, meta[2], 57.0f, 16.0f, 0xD0D02010U);

  check_damage_frame(&targets, damage, &frame, 100U, NB_TEST_PAINT_FULL);
  frame.quads[moving_quad].x = 30.0f;
  frame.quads[moving_quad].y = 13.0f;
  check_damage_frame(&targets, damage, &frame, 101U, NB_TEST_PAINT_PARTIAL);
  frame.quads[moving_quad].fill_rgba = 0x7040E020U;
  check_damage_frame(&targets, damage, &frame, 102U, NB_TEST_PAINT_PARTIAL);

  // A missing shape fails resource preflight and leaves the accepted frame reusable.
  frame.cmds[text_cmd].w1 = 0U;
  check_damage_frame(&targets, damage, &frame, 103U, NB_TEST_PAINT_REJECTED);
  frame.cmds[text_cmd].w1 = shape;
  check_damage_frame(&targets, damage, &frame, 104U, NB_TEST_PAINT_UNCHANGED);

  frame.cmds[text_cmd].w6 = 0xB030D0E0U;
  check_damage_frame(&targets, damage, &frame, 105U, NB_TEST_PAINT_PARTIAL);

  // Expanding an unclipped quad changes the whole viewport with the same command topology.
  frame.quads[0].x = 0.0f;
  frame.quads[0].y = 0.0f;
  frame.quads[0].w = (float)VIEW_W;
  frame.quads[0].h = (float)VIEW_H;
  check_damage_frame(&targets, damage, &frame, 106U, NB_TEST_PAINT_FULL);

  // A visible shadow falls back to direct rendering and invalidates the retained image.
  frame.quads[moving_quad].shadow_rgba = 0xA0000000U;
  frame.quads[moving_quad].shadow_blur = 2.0f;
  frame.quads[moving_quad].shadow_offset_x = -4.0f;
  check_damage_frame(&targets, damage, &frame, 107U, NB_TEST_PAINT_FULL);
  frame.quads[moving_quad].shadow_rgba = 0U;
  check_damage_frame(&targets, damage, &frame, 108U, NB_TEST_PAINT_FULL);

  // Removing the final text draw changes command topology even though its ink was small.
  frame.cmd_count = text_cmd;
  check_damage_frame(&targets, damage, &frame, 109U, NB_TEST_PAINT_FULL);

  retained.damage = [NbMetalDamage new];
  test_box_fill(targets.retained, retained.damage);
  CHECK(nb_dt_bench());
  int64_t direct = nb_host_offscreen_create(appH, nb_bt_w, nb_bt_h);
  int64_t partial = nb_host_offscreen_create(appH, nb_bt_w, nb_bt_h);
  ((__bridge NbOffscreenTarget *)(void *)(uintptr_t)direct).damage = nil;
  ((__bridge NbOffscreenTarget *)(void *)(uintptr_t)partial).damage = [NbMetalDamage new];
  CHECK(nb_dt_pixels(appH, direct, partial));
  nb_host_offscreen_destroy(direct);
  nb_host_offscreen_destroy(partial);
  nb_host_offscreen_destroy(targets.retained);
  nb_host_offscreen_destroy(targets.reference);
}

// Metal makes no texture and no view while `g_fail_in` counts down to nothing.
static int g_fail_in = -1;
static BOOL g_fail_hit = NO;

typedef id (*NbNewTexture)(id, SEL, id) NS_RETURNS_RETAINED;
typedef id (*NbNewView)(id, SEL, NSUInteger) NS_RETURNS_RETAINED;
static NbNewTexture g_new_texture;
static NbNewView g_new_view;

static BOOL fails_now(void) {
  BOOL hit = g_fail_in == 0;
  if (g_fail_in >= 0) g_fail_in--;
  g_fail_hit |= hit;
  return hit;
}

static id NS_RETURNS_RETAINED new_texture(id device, SEL name, id descriptor) {
  return fails_now() ? nil : g_new_texture(device, name, descriptor);
}

static id NS_RETURNS_RETAINED new_view(id texture, SEL name, NSUInteger format) {
  return fails_now() ? nil : g_new_view(texture, name, format);
}

static int fail_blur_texture(int n) {
  int hit = g_fail_hit;
  g_fail_in = n;
  g_fail_hit = NO;
  return hit;
}

static void watch_textures(id<MTLDevice> device) {
  id<MTLTexture> texture = [device
      newTextureWithDescriptor:[MTLTextureDescriptor
                                   texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                                                width:4
                                                               height:4
                                                            mipmapped:NO]];
  Method make = class_getInstanceMethod(object_getClass(device), @selector(newTextureWithDescriptor:));
  Method view =
      class_getInstanceMethod(object_getClass(texture), @selector(newTextureViewWithPixelFormat:));
  CHECK(texture != nil && make != NULL && view != NULL);
  g_new_texture = (NbNewTexture)method_setImplementation(make, (IMP)new_texture);
  g_new_view = (NbNewView)method_setImplementation(view, (IMP)new_view);
}

static int read_float_scene(int64_t handle, uint16_t *out) {
  NbOffscreenTarget *t = (__bridge NbOffscreenTarget *)(void *)(uintptr_t)handle;
  [t.lastCB waitUntilCompleted];
  if (t.lastCB.status != MTLCommandBufferStatusCompleted) return 0;
  [t.colorTexture getBytes:out bytesPerRow:8*nb_bt_w fromRegion:MTLRegionMake2D(0,0,nb_bt_w,nb_bt_h) mipmapLevel:0];
  return 1;
}

int main(void) {
  setenv("MTL_DEBUG_LAYER","1",1);
  @autoreleasepool {
    CHECK(nb_host_arc() == 1);
    uint32_t versions[6] = {0};
    CHECK(nb_host_protocol_versions(versions) == 1);
    CHECK(versions[0] == NB_FRAME_VERSION && versions[5] == NB_WIRE_ABI_VERSION);

    int64_t appH = nb_host_app_create();
    CHECK(appH != 0);
    CHECK(nb_host_app_metal_available(appH) == 1);
    CHECK((nb_host_app_caps(appH) & NB_CAP_ALL) == NB_CAP_ALL);
    CHECK(nb_apple_app_gpu_submission_allowed(appH) == 1);
    CHECK(nb_apple_app_in_flight_cb_count(appH) == 0);
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
    NbResourceDomain *domain = nb_resolve_domain(appH);
    CHECK(domain != nil);

    int64_t target = nb_host_offscreen_create(appH, (int32_t)VIEW_W, (int32_t)VIEW_H);
    CHECK(target != 0);
    uint8_t *rgba = (uint8_t *)malloc(VIEW_W * VIEW_H * 4U);
    CHECK(rgba != NULL);
    const int32_t rgba_cap = (int32_t)(VIEW_W * VIEW_H * 4U);

    // (1) NBFP v1: opaque red quad over white clear.
    CHECK(submit(target, simple_quad_frame(1U), nil) == NB_SUBMIT_ACCEPTED);
    CHECK(nb_host_offscreen_read_rgba(target, rgba, rgba_cap) == rgba_cap);
    CHECK(near_u8(px_at(rgba, 4, 4)[0], 255, 1) && near_u8(px_at(rgba, 4, 4)[1], 0, 1));
    CHECK(near_u8(px_at(rgba, 60, 30)[0], 255, 1) && near_u8(px_at(rgba, 60, 30)[2], 255, 1));

    // (2) CoreText paragraph (wrapping, CJK + emoji) through the R8 mono + BGRA8 color atlases.
    NSString *text = @"Hello 世界 wrap 😀 shared";
    NSUInteger n = text.length;
    unichar *u16 = (unichar *)calloc(n, sizeof(unichar));
    CHECK(u16 != NULL);
    [text getCharacters:u16 range:NSMakeRange(0, n)];
    uint32_t meta[4] = {0};
    float size2[2] = {0.0f, 0.0f};
    uint32_t sid = nb_host_shape_paragraph(appH, u16, (int32_t)n, 13.0f, 70.0f, meta, size2);
    free(u16);
    CHECK(sid != 0U && meta[0] == sid);
    CHECK(meta[2] >= 2U);  // wrapped into multiple lines at 70pt
    CHECK(size2[0] > 0.0f && size2[0] <= 70.5f && size2[1] > 0.0f);
    CHECK(nb_host_app_shape_count(appH) == 1);
    float caret = -1.0f;
    CHECK(nb_host_shape_caret_x(appH, sid, 0, 1, &caret) == 1 && caret > 0.0f);

    NbTestFrame tf;
    memset(&tf, 0, sizeof(tf));
    frame_add_shape(&tf, sid, meta[2], 2.0f, 2.0f, 0xFF000000U);
    CHECK(submit(target, frame_encode(&tf, 2U, 0xFFFFFFFFU), nil) == NB_SUBMIT_ACCEPTED);
    CHECK(nb_host_offscreen_read_rgba(target, rgba, rgba_cap) == rgba_cap);
    int ink = 0;
    for (uint32_t i = 0; i < VIEW_W * VIEW_H; i++) {
      if (rgba[i * 4U + 1U] < 128U) {
        ink++;
      }
    }
    CHECK(ink > 40);
    os_unfair_lock_lock(&domain->_lock);
    NSUInteger mono_pages = domain.monoPages.count;
    NSUInteger color_pages = domain.colorPages.count;
    os_unfair_lock_unlock(&domain->_lock);
    CHECK(mono_pages >= 1U);
    CHECK(color_pages >= 1U);

    // (3) NBEX: R8 icon quad + SF Symbol hook wiring (stub reports "no such symbol").
    uint8_t alpha[8 * 8];
    memset(alpha, 0xFF, sizeof(alpha));
    uint32_t icon_epoch = 0U;
    uint32_t icon_id =
        nb_host_register_r8_icon(appH, 8, 8, alpha, (int32_t)sizeof(alpha), &icon_epoch);
    CHECK(icon_id != 0U && icon_epoch != 0U);
    const uint8_t sf_name[] = "star.fill";
    float sf_size[2] = {0.0f, 0.0f};
    CHECK(nb_host_register_sf_symbol(appH, sf_name, 9, 16.0f, 0, sf_size, NULL) == 0U);

    NbTestFrame ef;
    memset(&ef, 0, sizeof(ef));
    frame_add_quad(&ef, 40.0f, 8.0f, 16.0f, 16.0f, 0x00000000U);
    NSData *ext_base = frame_encode(&ef, 3U, 0xFFFFFFFFU);
    NbSidecarHeader sh;
    memset(&sh, 0, sizeof(sh));
    sh.magic = NB_SIDECAR_MAGIC;
    sh.version = NB_SIDECAR_VERSION;
    sh.frame_id = 3U;
    sh.required_caps = NB_CAP_R8_ICON_ATLAS;
    sh.icon_epoch = icon_epoch;
    sh.entry_count = 1U;
    sh.total_bytes = (uint32_t)(sizeof(NbSidecarHeader) + sizeof(NbSidecarEntry));
    NbSidecarEntry ent;
    memset(&ent, 0, sizeof(ent));
    ent.cmd_ordinal = 0U;
    ent.kind = NB_EXT_ICON_QUAD;
    ent.p[0] = icon_id;
    ent.p[1] = 0xFFFF0000U;  // opaque blue
    ent.p[2] = 65535U;
    NSMutableData *ext_sc = [NSMutableData dataWithBytes:&sh length:sizeof(sh)];
    [ext_sc appendBytes:&ent length:sizeof(ent)];
    CHECK(submit(target, ext_base, ext_sc) == NB_SUBMIT_ACCEPTED);
    CHECK(nb_host_offscreen_read_rgba(target, rgba, rgba_cap) == rgba_cap);
    const uint8_t *ip = px_at(rgba, 48, 16);
    CHECK(near_u8(ip[0], 0, 2) && near_u8(ip[1], 0, 2) && near_u8(ip[2], 255, 2));
    // Stale icon epoch -> NEED_ICON_REFRESH without touching the GPU gate accounting.
    sh.icon_epoch = icon_epoch + 1U;
    NSMutableData *stale_sc = [NSMutableData dataWithBytes:&sh length:sizeof(sh)];
    [stale_sc appendBytes:&ent length:sizeof(ent)];
    CHECK(submit(target, ext_base, stale_sc) == NB_SUBMIT_NEED_ICON_REFRESH);
    CHECK(wait_in_flight_zero(appH));

    // (4) ImageIO PNG: opaque red | 50% green | fully transparent, decoded back via CGImageSource.
    NbTestFrame pf;
    memset(&pf, 0, sizeof(pf));
    frame_add_quad(&pf, 0.0f, 0.0f, 32.0f, (float)VIEW_H, 0xFF0000FFU);
    frame_add_quad(&pf, 32.0f, 0.0f, 32.0f, (float)VIEW_H, 0x8000FF00U);
    CHECK(submit(target, frame_encode(&pf, 4U, 0x00000000U), nil) == NB_SUBMIT_ACCEPTED);
    NSString *png_path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"nb_apple_smoke_%d.png", getpid()]];
    const char *png_c = png_path.fileSystemRepresentation;
    CHECK(nb_host_offscreen_save_png(target, (const uint8_t *)png_c, (int32_t)strlen(png_c)) == 1);
    NSData *png = [NSData dataWithContentsOfFile:png_path];
    CHECK(png != nil && png.length > 8U);
    CHECK(memcmp(png.bytes, "\x89PNG", 4) == 0);
    CGImageSourceRef isrc = CGImageSourceCreateWithData((__bridge CFDataRef)png, NULL);
    CHECK(isrc != NULL);
    CGImageRef img = CGImageSourceCreateImageAtIndex(isrc, 0, NULL);
    CFRelease(isrc);
    CHECK(img != NULL);
    CHECK(CGImageGetWidth(img) == VIEW_W && CGImageGetHeight(img) == VIEW_H);
    CHECK(CGImageGetBitsPerComponent(img) == 8U && CGImageGetBitsPerPixel(img) == 32U);
    CGImageAlphaInfo ai = CGImageGetAlphaInfo(img);
    CHECK(ai == kCGImageAlphaLast);
    CFDataRef raw = CGDataProviderCopyData(CGImageGetDataProvider(img));
    CHECK(raw != NULL);
    const uint8_t *pb = CFDataGetBytePtr(raw);
    size_t bpr = CGImageGetBytesPerRow(img);
    const uint8_t *p_red = pb + 10U * bpr + 8U * 4U;
    const uint8_t *p_half = pb + 10U * bpr + 48U * 4U;
    const uint8_t *p_clear = pb + 10U * bpr + 80U * 4U;
    CHECK(near_u8(p_red[0], 255, 1) && near_u8(p_red[1], 0, 1) && p_red[3] == 255U);
    CHECK(near_u8(p_half[1], 255, 3) && near_u8(p_half[0], 0, 3) && near_u8(p_half[3], 128, 1));
    CHECK(p_clear[0] == 0U && p_clear[1] == 0U && p_clear[2] == 0U && p_clear[3] == 0U);
    CFRelease(raw);
    CGImageRelease(img);
    [[NSFileManager defaultManager] removeItemAtPath:png_path error:nil];

    // (5) Background GPU submission gate.
    CHECK(wait_in_flight_zero(appH));
    // 5a: drain tracking - stall the queue behind a shared event so an accepted CB stays in flight.
    id<MTLSharedEvent> fence = [app.device newSharedEvent];
    CHECK(fence != nil);
    id<MTLCommandBuffer> blocker = [app.commandQueue commandBuffer];
    CHECK(blocker != nil);
    [blocker encodeWaitForEvent:fence value:1ULL];
    [blocker commit];
    CHECK(submit(target, simple_quad_frame(5U), nil) == NB_SUBMIT_ACCEPTED);
    CHECK(nb_apple_app_in_flight_cb_count(appH) == 1);

    // 5b: entering background blocks every new CB immediately; the in-flight one is still counted.
    nb_apple_app_set_gpu_submission_allowed(appH, 0);
    CHECK(nb_apple_app_gpu_submission_allowed(appH) == 0);
    CHECK(submit(target, simple_quad_frame(6U), nil) == NB_SUBMIT_RETRY);
    CHECK(nb_apple_app_in_flight_cb_count(appH) == 1);
    uint32_t sref[2] = {0U, 0U};
    CHECK(nb_host_surface_create(appH, 8, 8, NB_SURFACE_STORAGE_PRIVATE, sref) == 1);
    int32_t dbg[6] = {0};
    CHECK(nb_host_surface_debug_state(appH, sref[0], sref[1], dbg) == 1);
    int32_t pub_before = dbg[0];
    CHECK(nb_host_surface_gpu_fill_rgba(appH, sref[0], sref[1], 0xFF00FF00U) == 0);
    CHECK(nb_host_surface_debug_state(appH, sref[0], sref[1], dbg) == 1);
    CHECK(dbg[0] == pub_before && dbg[1] == -1);  // no publish, no leaked producer lease
    CHECK(nb_apple_app_in_flight_cb_count(appH) == 1);

    // 5c: the stalled CB completes -> in-flight drains to 0 lock-free.
    fence.signaledValue = 1ULL;
    CHECK(wait_in_flight_zero(appH));
    // Readback is gated too while in background.
    CHECK(nb_host_offscreen_read_rgba(target, rgba, rgba_cap) == 0);
    CHECK(nb_apple_app_in_flight_cb_count(appH) == 0);

    // 5d: back to foreground -> submissions resume; more frames than upload-ring slots proves no leak.
    nb_apple_app_set_gpu_submission_allowed(appH, 1);
    CHECK(nb_apple_app_gpu_submission_allowed(appH) == 1);
    for (uint32_t i = 0; i < 2U * NB_UPLOAD_RING_SLOTS; i++) {
      CHECK(submit(target, simple_quad_frame(10U + i), nil) == NB_SUBMIT_ACCEPTED);
      CHECK(nb_host_offscreen_read_rgba(target, rgba, rgba_cap) == rgba_cap);
    }
    CHECK(near_u8(px_at(rgba, 4, 4)[0], 255, 1) && near_u8(px_at(rgba, 4, 4)[1], 0, 1));
    int32_t notes_before = g_nb_test_stub_surface_notifications;
    CHECK(nb_host_surface_gpu_fill_rgba(appH, sref[0], sref[1], 0xFF00FF00U) == 1);
    CHECK(g_nb_test_stub_surface_notifications == notes_before + 1);
    CHECK(wait_in_flight_zero(appH));
    os_unfair_lock_lock(&domain->_lock);
    BOOL ring_free = YES;
    for (NbUploadSlot *slot in domain.uploadRing) {
      if (slot.inUse) {
        ring_free = NO;
      }
    }
    os_unfair_lock_unlock(&domain->_lock);
    CHECK(ring_free);

    test_mark_edges(appH);
    test_mono_without_runs(appH);
    test_wrap_and_caret_with_out_of_range_runs(appH);
    test_ellipsis_and_queries(appH);
    test_line_spans_bidi(appH);
    CHECK(check_line_end_blanks(appH));
    test_blanks_before_ink(appH, target, rgba, rgba_cap);
    test_recolor_shares_lines(appH);
    test_faces_differ(appH);
    test_run_color_and_gap(appH, target, rgba, rgba_cap);
    test_mono_emoji_color(appH, target, rgba, rgba_cap);
    test_metal_damage(appH);
    watch_textures(app.device);
    CHECK(check_shadow_pixels(appH));
    CHECK(check_group_pixels(appH));
    CHECK(check_curve_pixels(appH));
    CHECK(check_ink_pixels(appH));
    CHECK(check_matrix_pixels(appH));
    {
      NbAppContext *a = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
      CHECK(nb_metal_wide(a));
      int64_t off = nb_host_offscreen_create(appH, nb_bt_w, nb_bt_h);
      NbOffscreenTarget *t = (__bridge NbOffscreenTarget *)(void *)(uintptr_t)off;
      t.damage = nil;
      MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
          width:nb_bt_w height:nb_bt_h mipmapped:NO];
      desc.storageMode = MTLStorageModeShared;
      desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
      t.colorTexture = [a.device newTextureWithDescriptor:desc];
      CHECK(t.colorTexture);
      const uint16_t rgba[] = {0x4400, 0xb400, 0x3800, 0x3c00};
      CHECK(!nb_host_linear(appH, 1, 1, rgba, 3));
      uint64_t key = nb_host_linear(appH, 1, 1, rgba, 4);
      CHECK(key);
      NbBlurTest test = {0};
      NbSidecarEntry *e = nb_bt_entry(&test, NB_EXT_SURFACE_QUAD, NB_CAP_OFFSCREEN_SURFACE);
      e->p[0] = (uint32_t)key;
      e->p[1] = key >> 32;
      e->p[2] = 65535;
      nb_bt_quad(&test, 10, 20, 8, 8, 0);
      CHECK(nb_bt_submit(&test, off) == NB_SUBMIT_ACCEPTED);
      [t.lastCB waitUntilCompleted];
      uint16_t got[4] = {0};
      [t.colorTexture getBytes:got bytesPerRow:8 fromRegion:MTLRegionMake2D(13,23,1,1) mipmapLevel:0];
      CHECK(memcmp(got, rgba, 8) == 0);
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
        CHECK(nb_bt_submit(&test, off) == NB_SUBMIT_ACCEPTED);
        [t.lastCB waitUntilCompleted];
        [t.colorTexture getBytes:got bytesPerRow:8 fromRegion:MTLRegionMake2D(13,23,1,1) mipmapLevel:0];
        for (int k = 0; k < 4; k++) CHECK(abs((int)got[k] - wanted[kind][k]) <= 1);
      }
      test.visual[1].sigma = 25;
      CHECK(nb_bt_submit(&test, off) != NB_SUBMIT_ACCEPTED);
      CHECK(check_wide_scene(appH, off, key, read_float_scene));
      nb_host_surface_destroy(appH,e->p[0],e->p[1]);
      nb_host_offscreen_destroy(off);
      puts("FLOAT_METAL_PASS");
    }
    CHECK(check_backdrop_blur_pixels(appH, fail_blur_texture));
    CHECK(check_turn_pixels(appH));

    nb_host_surface_destroy(appH, sref[0], sref[1]);
    nb_host_offscreen_destroy(target);
    free(rgba);
    int32_t cleanup_before = g_nb_test_stub_cleanup_calls;
    nb_host_app_destroy(appH);
    CHECK(g_nb_test_stub_cleanup_calls == cleanup_before + 1);

    printf("APPLE_SHARED_SMOKE_PASS (%d checks)\n", g_checks);
    return 0;
  }
}
