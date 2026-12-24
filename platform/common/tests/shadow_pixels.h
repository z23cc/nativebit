#pragma once
#include "backdrop_blur_pixels.h"

static int check_shadow_pixels(int64_t app) {
  static NbBlurShot shot;
  NbBlurTest t;
  memset(&t, 0, sizeof(t));
  int64_t target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  if (!target) return 0;
  const uint32_t red = 0xff0000ffu, blue = 0xffff0000u, green = 0xff00ff00u;
  const float spreads[] = {12, 6, 0, 8, -2};
  const uint32_t colors[] = {blue, red, 0, green, blue};
  for (int i = 0; i < 5; ++i) {
    if (i != 2) {
      NbSidecarEntry *e = nb_bt_entry(&t, NB_EXT_SHADOW, NB_CAP_SHADOW);
      e->p[0] = nb_bt_bits(spreads[i]);
      e->p[1] = i > 2;
    }
    nb_bt_quad(&t, 40, 40, 80, 80, i == 2 ? 0xffffffffu : 0);
    NbQuad *q = &t.quads[i];
    q->shadow_rgba = colors[i];
    q->border_width = 2;
    q->border_rgba = i == 2 ? red : 0;
    q->shadow_offset_x = i == 4 ? 6.0f : 0.0f;
    q->r_tl = q->r_tr = q->r_br = q->r_bl = 12;
  }
  int ok = nb_bt_draw(&t, target, &shot);
  for (int x = 0; x < 150 && ok; ++x) {
    const uint32_t want = x < 28 || x >= 132 ? 0 : x < 34 || x >= 126 ? blue :
        x < 42 || x >= 118 ? red : x < 46 ? blue : x < 50 || x >= 110 ? green : 0xffffffffu;
    uint32_t got;
    memcpy(&got, shot.px + (80 * nb_bt_w + x) * 4, 4);
    if (got != want) {
      fprintf(stderr, "shadow pixel %d: got %08x want %08x\n", x, got, want);
      ok = 0;
    }
  }
  t.entries[0].p[1] = 2;
  ok &= nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE;
  nb_host_offscreen_destroy(target);
  return ok;
}
