#pragma once
#include "../nb_damage.h"
#include "backdrop_blur_pixels.h"

static uint64_t nb_dt_now(void) {
#ifdef __cplusplus
  using namespace std::chrono;
  return (uint64_t)duration_cast<nanoseconds>(steady_clock::now().time_since_epoch()).count();
#else
  return nb_host_now_ns();
#endif
}

static uint64_t nb_dt_area(int64_t target);
static int nb_dt_cmp(const void *a, const void *b) {
  const uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  return (x > y) - (x < y);
}

static void nb_dt_fill(NbBlurTest *t, int x, int y, uint32_t color, float phase) {
  NbSidecarEntry *e = nb_bt_entry(t, NB_EXT_FILL_QUAD, NB_CAP_BOX_FILL);
  e->p[0] = NB_FILL_LINEAR | (2U << 8);
  e->p[1] = t->stop_count;
  e->p[2] = nb_bt_bits(phase);
  e->p[3] = nb_bt_bits(1.0f / 32);
  t->stops[t->stop_count++].rgba = color;
  t->stops[t->stop_count].offset = 1;
  t->stops[t->stop_count++].rgba = 0xffff0000U;
  nb_bt_quad(t, x, y, 32, 25, 0);
}

static void nb_dt_spinner(NbBlurTest *t, int frame) {
  NbSidecarEntry *e = nb_bt_entry(t, NB_EXT_STROKES, NB_CAP_STROKES);
  e->p[0] = 1;
  e->p[1] = t->stop_count;
  e->p[4] = e->p[5] = nb_bt_bits(1);
  e->p[6] = 65535;
  NbStroke s;
  memset(&s, 0, sizeof(s));
  s.width[0] = s.width[1] = 3;
  s.dash = 12;
  s.gap = 10;
  s.phase = (float)(frame % 22);
  s.rgba = 0xff0077ff;
  const float arc[] = {43, 50, 43, 30, 73, 30, 73, 50};
  memcpy(s.p, arc, sizeof(arc));
  memcpy(t->stops + t->stop_count, &s, sizeof(s));
  t->stop_count += NB_STROKE_SLOTS;
  nb_bt_quad(t, 40, 30, 36, 24, 0);
}

static int nb_dt_pixels(int64_t app, int64_t direct, int64_t retained) {
  static NbBlurShot baseline, actual;
  const char *names[] = {"spinner", "gradient", "remove", "image", "group", "random"};
  uint32_t ref[2] = {0, 0}, seed = 72345;
  if (!nb_host_surface_create(app, 1, 1, NB_SURFACE_STORAGE_SHARED, ref)) return 0;
  for (int scenario = 0; scenario < 6; ++scenario) {
    uint64_t full[31], partial[31], pixels = 0;
    for (int i = 0; i < (scenario == 5 ? 320 : 36); ++i) {
      NbBlurTest t;
      memset(&t, 0, sizeof(t));
      t.clear = 0xff403020;
      t.frame_id = (uint32_t)(scenario * 1000 + i);
      nb_bt_quad(&t, 0, 0, nb_bt_w, nb_bt_h, 0xff505030);
      if (scenario == 0) nb_dt_spinner(&t, i);
      if (scenario == 1) nb_dt_fill(&t, 44, 34, 0xff00abcd, (float)(i % 8) * 0.1f);
      if (scenario == 2) {
        if (i % 2)
          nb_dt_fill(&t, 44, 34, 0xff00abcd, 0.5f);
        else
          nb_bt_quad(&t, 44, 34, 32, 25, 0xff00abcd);
      }
      if (scenario == 3) {
        const uint8_t data[] = {(uint8_t)(i * 5), 80, 100, 255};
        if (!nb_host_surface_upload_bgra8(app, ref[0], ref[1], data, 4, 1, 1, 4)) return 0;
        NbSidecarEntry *e = nb_bt_entry(&t, NB_EXT_SURFACE_QUAD, NB_CAP_OFFSCREEN_SURFACE);
        e->p[0] = ref[0];
        e->p[1] = ref[1];
        e->p[2] = 65535;
        nb_bt_quad(&t, 44, 34, 32, 32, 0);
      }
      if (scenario == 4) {
        for (int j=0; j<2; ++j) {
          const int x=14+120*j;
          const float box[]={(float)x,24,100,100,0,0,0,0,0.7f};
          t.visual[j].cmd=t.cmd_count; t.visual[j].op=3; t.visual[j].end=1;
          memcpy(nb_bt_entry(&t,NB_EXT_GROUP,NB_CAP_GROUP|NB_CAP_VISUAL)->p,box,sizeof(box));
          nb_bt_clip(&t,x,24,100,100,0);
          nb_bt_quad(&t,x,24,100,100,0xffb07030);
          nb_bt_quad(&t,x+20,40,20,20,0xff7f7f00U+(j?0:(unsigned)i*6));
          nb_bt_cmd(&t,NB_CMD_POP_CLIP);
        }
        t.visual_count=2;
      }
      if (scenario == 5) {
        seed = seed * 1664525U + 1013904223U;
        nb_bt_clip(&t, 15, 15, 120, 102, (i / 40) % 2 ? 10.0f : 0.0f);
        if (seed & 16) nb_dt_fill(&t, 32, 37, seed, 0.5f);
        if (seed & 128) nb_dt_spinner(&t, i);
        nb_bt_quad(&t, 20 + (int)(seed % 80), (int)((seed >> 8) % 90), 49, 51, seed);
        nb_dt_fill(&t, 51, 23, 0x80997744, (float)((seed >> 16) % 10) * 0.1f);
        nb_bt_cmd(&t, NB_CMD_POP_CLIP);
      }
      // A distant unchanged draw tests ordinal and table offset shifts.
      nb_dt_fill(&t, 200, 140, 0xff005599, 0.5f);
      if (scenario == 2 && !(i % 2)) {
        t.cmds[0].w2 = 2;
        t.cmds[1] = t.cmds[2];
        --t.cmd_count;
        --t.entries[0].cmd_ordinal;
      }
      nb_bt_quad(&t, 54, 44, 31, 24, 0x50807422);
      const uint64_t before = nb_dt_area(retained);
      const uint64_t a = nb_dt_now();
      if (!nb_bt_draw(&t, direct, &baseline)) return 0;
      const uint64_t b = nb_dt_now();
      if (!nb_bt_draw(&t, retained, &actual)) return 0;
      const uint64_t c = nb_dt_now();
      const uint64_t painted = nb_dt_area(retained) - before;
      if (memcmp(baseline.px, actual.px, (size_t)nb_bt_w * nb_bt_h * 4)) {
        fprintf(stderr, "DAMAGE_MISMATCH %s frame=%d seed=%u\n", names[scenario], i, seed);
        return 0;
      }
      if (i < 5 || scenario == 5) continue;
      if (!painted || painted >= (uint64_t)nb_bt_w * nb_bt_h / 4) {
        fprintf(stderr, "DAMAGE_AREA %s frame=%d pixels=%llu\n", names[scenario], i,
                (unsigned long long)painted);
        return 0;
      }
      pixels += painted;
      full[i - 5] = b - a;
      partial[i - 5] = c - b;
    }
    if (scenario == 5) break;
    qsort(full, 31, sizeof(uint64_t), nb_dt_cmp);
    qsort(partial, 31, sizeof(uint64_t), nb_dt_cmp);
    fprintf(stderr, "DAMAGE_COMPARE %s pixels=%d->%llu median_ms=%.4f->%.4f\n", names[scenario],
            nb_bt_w * nb_bt_h, (unsigned long long)(pixels / 31), (double)full[15] / 1e6,
            (double)partial[15] / 1e6);
  }
  nb_host_surface_destroy(app, ref[0], ref[1]);
  fprintf(stderr, "DAMAGE_SEEDED_PASS 320 frames\n");
  return 1;
}

static int nb_dt_bench(void) {
  static NbCmdWire commands[20000];
  static NbQuad q[2][20000];
  NbDamageView a, b;
  memset(&a, 0, sizeof(a));
  a.cmd = commands;
  a.quad = q[0];
  a.header.flags = 1;
  a.header.viewport_w_px = 1000;
  a.header.viewport_h_px = 800;
  for (uint32_t i = 0; i < 20000; i++) {
    commands[i].tag = NB_CMD_DRAW_QUAD_RANGE;
    commands[i].w1 = i;
    commands[i].w2 = 1;
    q[0][i].x = (float)(i % 100) * 10;
    q[0][i].y = (float)((i / 100) % 20) * 40;
    q[0][i].w = 10;
    q[0][i].h = 40;
  }
  for (int n = 3000; n <= 20000; n += 17000) {
    a.header.cmd_count = a.header.quad_count = (uint32_t)n;
    b = a;
    b.quad = q[1];
    for (int different = 0; different < 2; different++) {
      memcpy(q[1], q[0], sizeof(q[0]));
      if (different)
        for (int i = 0; i < n; i++)
          q[1][i].fill_rgba = 0xffabcdefU;
      uint64_t ns[31];
      for (int i = 0; i < 31; i++) {
        uint64_t start = nb_dt_now();
        NbDamageRect r = nb_damage_plan(a, b);
        ns[i] = nb_dt_now() - start;
        if (nb_damage_area(r) != (different ? 800000U : 0U)) return 0;
      }
      qsort(ns, 31, sizeof(uint64_t), nb_dt_cmp);
      fprintf(stderr, "DAMAGE_CPU n=%d different=%d median_ms=%.4f\n", n, different, (double)ns[15] / 1e6);
    }
  }
  return 1;
}
