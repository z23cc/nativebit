#include "../platform/apple/native/nb_host_apple.h"

#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>

// The extra row covers the viewport at every scroll offset.
enum { WIDTH = 3840, HEIGHT = 2160, CELL = 64, COLS = WIDTH / CELL,
       ROWS = (HEIGHT + CELL - 1) / CELL + 1, TILES = ROWS * COLS,
       WARMUP = 20, SAMPLES = 100 };
typedef enum { CURSOR, IDENTICAL, SCROLL } Workload;

typedef struct {
  NbFrameHeader header;
  NbCmdWire commands[2];
  NbQuad quads[TILES + 1];
} Frame;

static int compare_ns(const void *left, const void *right) {
  uint64_t a = *(const uint64_t *)left;
  uint64_t b = *(const uint64_t *)right;
  return (a > b) - (a < b);
}

static double median_ms(uint64_t samples[SAMPLES]) {
  qsort(samples, SAMPLES, sizeof(samples[0]), compare_ns);
  int lower = (SAMPLES - 1) / 2, upper = SAMPLES / 2;
  return ((double)samples[lower] + (double)samples[upper]) / 2e6;
}

static int measure(int64_t app, Workload workload, const char *name) {
  int64_t target = nb_host_offscreen_create(app, WIDTH, HEIGHT);
  if (!target) {
    fprintf(stderr, "%s: offscreen target creation failed\n", name);
    return 1;
  }

  Frame frame = {
      .header = {.magic = NB_FRAME_MAGIC, .version = NB_FRAME_VERSION, .flags = 1,
                 .clear_rgba = 0xFF201914, .viewport_w_px = WIDTH,
                 .viewport_h_px = HEIGHT, .scale_factor = 1.0f,
                 .cmd_count = 2, .quad_count = TILES + 1,
                 .cmd_offset = offsetof(Frame, commands), .quad_offset = offsetof(Frame, quads),
                 .total_bytes = sizeof(Frame)},
      .commands = {{.tag = NB_CMD_DRAW_QUAD_RANGE, .w2 = TILES},
                   {.tag = NB_CMD_DRAW_QUAD_RANGE, .w1 = TILES, .w2 = 1}},
  };
  for (int i = 0; i < TILES; ++i) {
    int y = (i / COLS) * CELL + 4;
    frame.quads[i] = (NbQuad){.x = (i % COLS) * CELL + 4, .y = y,
                             .w = 56, .h = 56,
                             .fill_rgba = i % 2 ? 0xFF776544 : 0xFF514531};
  }
  frame.quads[TILES] = (NbQuad){.x = 128, .y = 768, .w = 12, .h = 20, .fill_rgba = 0xFFFFFFFF};

  uint64_t gpu[SAMPLES], cpu[SAMPLES];
  int failed = 0;
  for (int i = 0; i < WARMUP + SAMPLES; ++i) {
    frame.header.frame_id = (uint32_t)i + 1;
    if (workload == CURSOR) {
      frame.quads[TILES].x = 128 + i * 3;
    } else if (workload == SCROLL) {
      for (int q = 0; q < TILES; ++q) {
        int y = (q / COLS) * CELL + 4 - (i % 4) * 8;
        frame.quads[q].y = y;
      }
    }

    uint64_t start = nb_host_thread_cpu_ns();
    int32_t status = nb_host_offscreen_submit(target, (const uint8_t *)&frame, sizeof(frame));
    uint64_t submit_ns = nb_host_thread_cpu_ns() - start;
    uint64_t timing[2];
    if (status != NB_SUBMIT_ACCEPTED) {
      fprintf(stderr, "%s: frame %d submit returned %d\n", name, i + 1, status);
      failed = 1;
      break;
    }
    if (nb_host_offscreen_wait_timing(target, timing) != 1) {
      fprintf(stderr, "%s: frame %d timing wait failed\n", name, i + 1);
      failed = 1;
      break;
    }
    if (i >= WARMUP) {
      gpu[i - WARMUP] = timing[0];
      cpu[i - WARMUP] = submit_ns;
    }
  }
  nb_host_offscreen_destroy(target);
  if (!failed) {
    printf("%s n=%d gpu_p50_ms=%.3f cpu_submit_p50_ms=%.3f\n",
           name, SAMPLES, median_ms(gpu), median_ms(cpu));
  }
  return failed;
}

int main(void) {
  @autoreleasepool {
    int64_t app = nb_host_app_create();
    if (!app) {
      fputs("Metal app creation failed\n", stderr);
      return 1;
    }
    int failed = measure(app, CURSOR, "cursor") || measure(app, IDENTICAL, "identical") ||
                 measure(app, SCROLL, "scroll");
    nb_host_app_destroy(app);
    return failed;
  }
}
