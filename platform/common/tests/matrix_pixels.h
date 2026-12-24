#pragma once
#include "backdrop_blur_pixels.h"

static int check_matrix_pixels(int64_t app) {
  static NbBlurShot shot;
  NbBlurTest t;
  memset(&t, 0, sizeof(t));
  // Opaque red, half-transparent green, transparent blue.
  const uint8_t texels[12] = {0,0,255,255, 0,255,0,128, 255,0,0,0};
  uint32_t ref[2] = {0};
  if (!nb_host_surface_create(app, 3, 1, NB_SURFACE_STORAGE_SHARED, ref)) return 0;
  int64_t target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  int ok = target && nb_host_surface_upload_bgra8(app, ref[0], ref[1], texels,
                                                  (int32_t)sizeof(texels), 3, 1, 12);
  NbSidecarEntry *e = nb_bt_entry(&t, NB_EXT_SURFACE_QUAD, NB_CAP_OFFSCREEN_SURFACE | NB_CAP_PICTURE_MATRIX);
  e->p[0] = ref[0];
  e->p[1] = ref[1];
  e->p[2] = 65535;
  e->p[3] = 0x100;
  e->p[4] = 1;
  e->p[5] = nb_bt_bits(0.75f);
  e->p[6] = nb_bt_bits(0.5f);
  e->p[7] = nb_bt_bits(1);
  nb_bt_quad(&t, 10, 20, 3, 1, 0);
  ok = ok && nb_bt_draw(&t, target, &shot);
  const int gray[3] = {84,132,0};
  for (int x = 0; ok && x < 3; ++x) {
    const uint8_t *p = shot.px + 4 * (20 * nb_bt_w + 10 + x);
    ok &= p[3] == texels[x * 4 + 3];
    // Desktop readback is premultiplied in linear RGB, then stored as sRGB bytes.
    const double expected = 255 * nb_bt_srgb(nb_bt_linear(gray[x] / 255.0) * p[3] / 255.0);
    for (int c = 0; c < 3; ++c) ok &= fabs(p[c] - expected) <= 2;
    if (!ok) fprintf(stderr, "matrix pixel %d = %d %d %d %d\n", x, p[0], p[1], p[2], p[3]);
  }
  // Reuse the same surface, geometry and revision. Only a flag changes.
  t.quads[0].w = 9;
  ok = ok && nb_bt_draw(&t, target, &shot);
  const int edge = 4 * (20 * nb_bt_w + 12);
  ok &= shot.px[edge+3] < 250 && shot.px[edge+3] > 128;
  e->p[3] |= NB_SURFACE_NEAREST;
  ok = ok && nb_bt_draw(&t, target, &shot);
  ok &= shot.px[edge+3] == 255 && shot.px[edge+7] == 128;
  e->p[7] = nb_bt_bits(1.5f);
  ok &= nb_bt_submit(&t, target) == NB_SUBMIT_RETRY;
  nb_host_offscreen_destroy(target);
  nb_host_surface_destroy(app, ref[0], ref[1]);
  return ok;
}
