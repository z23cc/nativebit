#pragma once
#include "backdrop_blur_pixels.h"

#ifdef __cplusplus
extern "C"
#endif
uint64_t nb_test_group_allocations(int64_t handle);

static int check_group_pixels(int64_t app) {
  static NbBlurShot shot;
  NbBlurTest t;
  memset(&t, 0, sizeof(t));
  int64_t target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  if (!target) return 0;
  for (int i = 0; i < 2; ++i) {
    const float p[] = {20, 20, 100, 100, 20, 10, 30, 40, 0.5f};
    memcpy(nb_bt_entry(&t, NB_EXT_GROUP, NB_CAP_GROUP)->p, p, sizeof(p));
    nb_bt_clip(&t, 20, 20, 100, 100, 0);
    if (i == 0) {
      nb_bt_quad(&t, 0, 0, 140, 140, 0xff0000ffu);
      nb_bt_quad(&t, 0, 0, 140, 140, 0xffff0000u);
    } else {
      // The second pass must find no blue in its scratch target.
      nb_bt_quad(&t, 20, 20, 5, 5, 0xff00ff00u);
    }
    nb_bt_cmd(&t, NB_CMD_POP_CLIP);
  }
  nb_bt_quad(&t, 140, 20, 10, 10, 0xff0000ffu);
  int ok = nb_test_group_allocations(target) == 0;
  for (int frame = 0; ok && frame < 10; ++frame) {
    t.entries[0].p[8] = nb_bt_bits(frame == 9 ? 0.5f : 0.05f * (frame + 1));
    ok = nb_bt_draw(&t, target, &shot) && nb_test_group_allocations(target) == 1;
  }
  for (int y = 0; ok && y < 140; y++) {
    for (int x = 0; x < 140; x++) {
      if (x < 25 && y < 25) continue;
      const double horizontal = fmin(1, fmin((x-19.5)/20, (119.5-x)/30));
      const double vertical = fmin(1, fmin((y-19.5)/10, (119.5-y)/40));
      const double alpha = 127.5 * fmax(0, horizontal) * fmax(0, vertical);
      const uint8_t *pixel = shot.px + 4 * (y * nb_bt_w + x);
      if (pixel[0] || pixel[1] || fabs(alpha - pixel[3]) > 1.5) {
        fprintf(stderr, "group %d,%d: got %d %d %d %d want blue alpha %.2f\n",
                x, y, pixel[0], pixel[1], pixel[2], pixel[3], alpha);
        ok = 0;
        break;
      }
    }
  }
  ok &= shot.px[(25 * nb_bt_w + 145) * 4] == 255;
  t.entries[0].p[8] = nb_bt_bits(1.5f);
  ok &= nb_bt_submit(&t, target) == NB_SUBMIT_UNSUPPORTED_FEATURE;
  nb_host_offscreen_destroy(target);
  return ok;
}
