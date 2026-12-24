#ifndef NB_TEST_VIDEO_PIXELS_H
#define NB_TEST_VIDEO_PIXELS_H

#include "../nb_host_core.h"
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Exercise the submitted SurfaceQuad as well as decode and texture upload.
static int check_video_pixels(int64_t app, const uint32_t ref[2], const int samples[][5], int count) {
  struct Packet { NbFrameHeader h; NbCmdWire cmd; NbQuad quad; } packet;
  struct Extra { NbSidecarHeader h; NbSidecarEntry draw; } extra;
  memset(&packet, 0, sizeof(packet));
  memset(&extra, 0, sizeof(extra));
  packet.h.magic = NB_FRAME_MAGIC;
  packet.h.version = NB_FRAME_VERSION;
  packet.h.flags = 1;
  packet.h.frame_id = 1;
  packet.h.viewport_w_px = 320;
  packet.h.viewport_h_px = 180;
  packet.h.scale_factor = 1.0f;
  packet.h.cmd_count = packet.h.quad_count = 1;
  packet.h.cmd_offset = (uint32_t)offsetof(struct Packet, cmd);
  packet.h.quad_offset = (uint32_t)offsetof(struct Packet, quad);
  packet.h.total_bytes = (uint32_t)sizeof(packet);
  packet.cmd.tag = NB_CMD_DRAW_QUAD_RANGE;
  packet.cmd.w2 = 1;
  packet.quad.w = 320.0f;
  packet.quad.h = 180.0f;
  extra.h.magic = NB_SIDECAR_MAGIC;
  extra.h.version = NB_SIDECAR_VERSION;
  extra.h.frame_id = packet.h.frame_id;
  extra.h.required_caps = NB_CAP_OFFSCREEN_SURFACE;
  extra.h.entry_count = 1;
  extra.h.total_bytes = (uint32_t)sizeof(extra);
  extra.draw.kind = NB_EXT_SURFACE_QUAD;
  extra.draw.p[0] = ref[0];
  extra.draw.p[1] = ref[1];
  extra.draw.p[2] = 65535;
  extra.draw.p[3] = 0x100;
  int64_t target = nb_host_offscreen_create(app, 320, 180);
  if (!target) return 0;
  int ok = nb_host_offscreen_submit_ext(target, (const uint8_t *)&packet, (int32_t)sizeof(packet),
      (const uint8_t *)&extra, (int32_t)sizeof(extra)) == NB_SUBMIT_ACCEPTED;
  for (int i = 0; i < count; ++i) {
    const int *s = samples[i];
    const uint32_t pixel = nb_host_offscreen_read_pixel(target, s[0], s[1]);
    fprintf(stderr, "video (%d,%d) ABGR=%08X\n", s[0], s[1], (unsigned)pixel);
    if ((pixel >> 24) != 255) ok = 0;
    for (int c = 0; c < 3; ++c) {
      if (abs((int)((pixel >> (8 * c)) & 255) - s[c + 2]) > 12) ok = 0;
    }
  }
  nb_host_offscreen_destroy(target);
  return ok;
}

static int video_pixels(int64_t app, const uint32_t ref[2]) {
  // Generated sky, moving sun and dark ridge at 1 s. Match verify_video.mjs.
  const int samples[][5] = {{30,30,246,188,137}, {130,94,255,246,201}, {60,175,35,72,92}};
  return check_video_pixels(app, ref, samples, 3);
}

#endif
