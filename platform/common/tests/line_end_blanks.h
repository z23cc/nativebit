#ifndef NB_TEST_LINE_END_BLANKS_H
#define NB_TEST_LINE_END_BLANKS_H

// Shapes text with blanks at the end of its lines and compares widths, carets, selections and clicks with
// those of the words alone. For every native text shaper; `wrongBlanks` in `render.mjs` has the same for
// the browser. The fonts differ, so no number is fixed. Valid C11 and C++17.

#include "../nb_host_core.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

#define NB_LB(text) ((const uint16_t *)u##text)
#define NB_LB_LINES 8
#define NB_LB_NOWRAP 16U
#define NB_LB_DOTS 32U
#define NB_LB_SPACED 64U
// What a query leaves when it fails.
#define NB_LB_NONE -12345.0f

typedef struct {
  int64_t app;
  uint32_t id;
  uint32_t count;
  float width;
  int32_t ints[NB_LB_LINES * 3];
  float floats[NB_LB_LINES * 9];
} NbLineTest;

static int nb_lb_wrong = 0;

static void nb_lb_near(const char *name, const char *what, float got, float expected) {
  if (!(fabsf(got - expected) < 0.1f)) {
    fprintf(stderr, "line ends, %s: %s is %.2f, not %.2f\n", name, what, (double)got, (double)expected);
    nb_lb_wrong++;
  }
}

static int32_t nb_lb_length(const uint16_t *text) {
  int32_t n = 0;
  while (text[n] != 0) n++;
  return n;
}

static NbLineTest nb_lb_shape(int64_t app, const uint16_t *text, float width, uint32_t style,
                              uint32_t limit) {
  NbLineTest t;
  memset(&t, 0, sizeof(t));
  const float gap = 3.0f;
  uint32_t words[3] = {style, limit, 0};
  memcpy(&words[2], &gap, sizeof(gap));
  uint32_t meta[4] = {0, 0, 0, 0};
  float size[2] = {0.0f, 0.0f};
  t.app = app;
  t.id = nb_host_shape_styled(app, text, nb_lb_length(text), 16.0f, width, words,
                              (style & NB_LB_SPACED) != 0U ? 3 : 2, 0U, meta, size);
  t.count = meta[2];
  t.width = size[0];
  if (t.id == 0U || t.count > NB_LB_LINES ||
      nb_host_shape_read_lines(app, t.id, t.ints, t.floats, NB_LB_LINES) != (int32_t)t.count) {
    fprintf(stderr, "line ends: no shape\n");
    nb_lb_wrong++;
  }
  return t;
}

static float nb_lb_width(int64_t app, const uint16_t *text, uint32_t style) {
  NbLineTest t = nb_lb_shape(app, text, -1.0f, style, 0U);
  nb_host_release_shape(app, t.id);
  return t.width;
}

// The caret before `at` on the first line.
static void nb_lb_caret(const NbLineTest *t, const char *name, int32_t at, float expected) {
  float x = NB_LB_NONE;
  char what[32];
  snprintf(what, sizeof(what), "the caret at %d", (int)at);
  (void)nb_host_shape_caret_x(t->app, t->id, 0, at, &x);
  nb_lb_near(name, what, x, expected);
}

// The one stretch of `[start, end)` on the first line. An empty one is none.
static void nb_lb_span(const NbLineTest *t, const char *name, int32_t start, int32_t end, float left,
                       float right) {
  float spans[8] = {NB_LB_NONE, NB_LB_NONE};
  char what[48];
  const int32_t n = nb_host_shape_line_spans(t->app, t->id, 0, start, end, spans, 4);
  snprintf(what, sizeof(what), "stretches of %d..%d", (int)start, (int)end);
  nb_lb_near(name, what, (float)n, right > left ? 1.0f : 0.0f);
  if (n == 1 && right > left) {
    snprintf(what, sizeof(what), "left of %d..%d", (int)start, (int)end);
    nb_lb_near(name, what, spans[0], left);
    snprintf(what, sizeof(what), "right of %d..%d", (int)start, (int)end);
    nb_lb_near(name, what, spans[1], right);
  }
}

static void nb_lb_click(const NbLineTest *t, const char *name, float x, int32_t expected) {
  int32_t at = -1;
  char what[32];
  snprintf(what, sizeof(what), "a click at %.0f", (double)x);
  (void)nb_host_shape_utf16_for_x(t->app, t->id, 0, x, &at);
  nb_lb_near(name, what, (float)at, (float)expected);
}

// The first line has `length` units and `width`, and the text is as wide as its widest line.
static void nb_lb_first(const NbLineTest *t, const char *name, uint32_t count, int32_t length, float width,
                        float widest) {
  nb_lb_near(name, "the number of lines", (float)t->count, (float)count);
  nb_lb_near(name, "the length", (float)t->ints[1], (float)length);
  nb_lb_near(name, "the width", t->floats[0], width);
  nb_lb_near(name, "the width of the text", t->width, widest);
  nb_lb_near(name, "the cut", (float)t->ints[2], (float)NB_LINE_WHOLE);
}

// Returns whether all is right, after it has printed what is not.
static int check_line_end_blanks(int64_t app) {
  nb_lb_wrong = 0;
  const uint16_t *hebrew = NB_LB("\u05d0\u05d1\u05d2"), *hebrew2 = NB_LB("\u05d3\u05d4\u05d5");
  const float a = nb_lb_width(app, NB_LB("aaa"), 0U), b = nb_lb_width(app, NB_LB("bbb"), 0U);
  const float narrow = fmaxf(a, b) + 1.0f, widest = fmaxf(a, b);
  const float three = nb_lb_width(app, NB_LB("aaa   bbb"), 0U) - a - b;
  const float alef = nb_lb_width(app, hebrew, 0U), dalet = nb_lb_width(app, hebrew2, 0U);
  const float both = fmaxf(alef, dalet);
  NbLineTest t;

  // Whatever the blank, the line and the text are as wide as the word.
  const struct {
    const char *name;
    const uint16_t *text;
  } blanks[] = {
      {"one blank", NB_LB("aaa bbb")},       {"three blanks", NB_LB("aaa   bbb")},
      {"ten blanks", NB_LB("aaa          bbb")}, {"a tab", NB_LB("aaa\tbbb")},
      {"U+3000", NB_LB("aaa\u3000bbb")},     {"U+2003", NB_LB("aaa\u2003bbb")},
      {"U+2009", NB_LB("aaa\u2009bbb")},     {"U+200B", NB_LB("aaa\u200bbbb")},
      {"mixed blanks", NB_LB("aaa \t\u3000bbb")},
  };
  for (size_t i = 0; i < sizeof(blanks) / sizeof(blanks[0]); i++) {
    t = nb_lb_shape(app, blanks[i].text, narrow, 0U, 0U);
    nb_lb_first(&t, blanks[i].name, 2U, nb_lb_length(blanks[i].text) - 3, a, widest);
    nb_lb_span(&t, blanks[i].name, 0, 3, 0.0f, a);
    nb_lb_caret(&t, blanks[i].name, 3, a);
    nb_host_release_shape(app, t.id);
  }
  t = nb_lb_shape(app, NB_LB("aaa   \nbbb"), 200.0f, 0U, 0U);
  nb_lb_first(&t, "before a line break", 2U, 6, a, widest);
  nb_lb_span(&t, "before a line break", 3, 6, a, a + three);
  nb_lb_click(&t, "before a line break", 1000.0f, 6);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("aaa   "), 200.0f, 0U, 0U);
  nb_lb_first(&t, "at the end of the text", 1U, 6, a, a);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("          "), 20.0f, 0U, 0U);
  nb_lb_first(&t, "only blanks", 1U, 10, 0.0f, 0.0f);
  nb_lb_caret(&t, "only blanks", 0, 0.0f);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("aaa\u200b"), 200.0f, 0U, 0U);
  nb_lb_caret(&t, "U+200B at the end", 3, a);
  nb_lb_caret(&t, "U+200B at the end", 4, a);
  nb_lb_span(&t, "U+200B at the end", 0, 4, 0.0f, a);
  nb_lb_span(&t, "U+200B at the end", 3, 4, a, a);
  nb_host_release_shape(app, t.id);

  // A blank without a break is part of its word.
  const float solid = nb_lb_width(app, NB_LB("aaa\u00a0i"), 0U) - nb_lb_width(app, NB_LB("i"), 0U);
  t = nb_lb_shape(app, NB_LB("aaa\u00a0"), 200.0f, 0U, 0U);
  nb_lb_first(&t, "U+00A0", 1U, 4, solid, solid);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("\u05d0\u05d1\u05d2\u00a0"), 200.0f, 0U, 0U);
  nb_lb_first(&t, "right to left, U+00A0", 1U, 4, alef + solid - a, alef + solid - a);
  nb_lb_span(&t, "right to left, U+00A0", 0, 4, 0.0f, alef + solid - a);
  nb_host_release_shape(app, t.id);

  // Right-to-left text starts at 0 and has its blanks on the left of that, where no caret goes.
  t = nb_lb_shape(app, NB_LB("\u05d0\u05d1\u05d2   \u05d3\u05d4\u05d5"), both + 1.0f, 0U, 0U);
  nb_lb_first(&t, "right to left", 2U, 6, alef, both);
  nb_lb_span(&t, "right to left", 0, 3, 0.0f, alef);
  nb_lb_span(&t, "right to left", 3, 6, -three, 0.0f);
  nb_lb_caret(&t, "right to left", 0, alef);
  nb_lb_caret(&t, "right to left", 3, 0.0f);
  nb_lb_caret(&t, "right to left", 4, 0.0f);
  nb_lb_caret(&t, "right to left", 6, 0.0f);
  nb_lb_click(&t, "right to left", -1000.0f, 6);
  nb_lb_click(&t, "right to left", 1000.0f, 0);
  const float ink = t.floats[5];
  nb_host_release_shape(app, t.id);
  const float wide = nb_lb_width(app, NB_LB("\u05d0\u05d1\u05d2 abc"), 0U);
  t = nb_lb_shape(app, NB_LB("\u05d0\u05d1\u05d2 abc   \u05d3\u05d4\u05d5"), wide + 1.0f, 0U, 0U);
  nb_lb_first(&t, "right to left with Latin", 2U, 10, wide, wide);
  nb_lb_span(&t, "right to left with Latin", 0, 7, 0.0f, wide);
  nb_lb_span(&t, "right to left with Latin", 7, 10, -three, 0.0f);
  nb_host_release_shape(app, t.id);
  const float latin = nb_lb_width(app, NB_LB("abc \u05d0\u05d1\u05d2"), 0U);
  t = nb_lb_shape(app, NB_LB("abc \u05d0\u05d1\u05d2   xyz"), latin + 1.0f, 0U, 0U);
  nb_lb_first(&t, "Hebrew in Latin", 2U, 10, latin, latin);
  nb_lb_span(&t, "Hebrew in Latin", 0, 7, 0.0f, latin);
  nb_lb_span(&t, "Hebrew in Latin", 7, 10, latin, latin + three);
  nb_host_release_shape(app, t.id);

  // Letter spacing has ways of its own through a line.
  t = nb_lb_shape(app, NB_LB("aaa\u200bbbb"), narrow + 9.0f, NB_LB_SPACED, 0U);
  nb_lb_first(&t, "spaced, U+200B", 2U, 4, a + 9.0f, widest + 9.0f);
  nb_lb_caret(&t, "spaced, U+200B", 3, a + 9.0f);
  nb_lb_span(&t, "spaced, U+200B", 0, 3, 0.0f, a + 9.0f);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("\u05d0\u05d1\u05d2   \u05d3\u05d4\u05d5"), both + 10.0f, NB_LB_SPACED, 0U);
  nb_lb_first(&t, "spaced, right to left", 2U, 6, alef + 9.0f, both + 9.0f);
  nb_lb_span(&t, "spaced, right to left", 0, 3, 0.0f, alef + 9.0f);
  nb_lb_span(&t, "spaced, right to left", 3, 6, -three - 9.0f, 0.0f);
  nb_lb_caret(&t, "spaced, right to left", 0, alef + 9.0f);
  nb_lb_caret(&t, "spaced, right to left", 3, 0.0f);
  nb_lb_click(&t, "spaced, right to left", alef + 8.0f, 0);
  nb_lb_click(&t, "spaced, right to left", 1.0f, 3);
  nb_host_release_shape(app, t.id);

  // Text that does not wrap keeps its blanks, so that a field can scroll to the caret behind them.
  t = nb_lb_shape(app, NB_LB("aaa   "), -1.0f, 0U, 0U);
  nb_lb_first(&t, "without a width", 1U, 6, a + three, a + three);
  nb_lb_caret(&t, "without a width", 6, a + three);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("\u05d0\u05d1\u05d2   "), -1.0f, 0U, 0U);
  nb_lb_first(&t, "right to left without a width", 1U, 6, alef + three, alef + three);
  nb_lb_span(&t, "right to left without a width", 0, 3, three, alef + three);
  nb_lb_span(&t, "right to left without a width", 3, 6, 0.0f, three);
  nb_lb_caret(&t, "right to left without a width", 0, alef + three);
  nb_lb_caret(&t, "right to left without a width", 3, three);
  nb_lb_caret(&t, "right to left without a width", 6, 0.0f);
  nb_lb_click(&t, "right to left without a width", alef + three - 1.0f, 0);
  nb_lb_click(&t, "right to left without a width", three + 1.0f, 3);
  nb_lb_click(&t, "right to left without a width", 0.5f, 6);
  nb_lb_near("right to left without a width", "the ink", t.floats[5], ink + three);
  nb_host_release_shape(app, t.id);

  // Blanks alone take no dots.
  t = nb_lb_shape(app, NB_LB("aaa   "), narrow, NB_LB_NOWRAP | NB_LB_DOTS, 0U);
  nb_lb_first(&t, "one long line", 1U, 6, a + three, a + three);
  nb_host_release_shape(app, t.id);
  t = nb_lb_shape(app, NB_LB("aaa   "), narrow, NB_LB_DOTS, 1U);
  nb_lb_first(&t, "the only line", 1U, 6, a, a);
  nb_host_release_shape(app, t.id);
  return nb_lb_wrong == 0;
}

#endif // NB_TEST_LINE_END_BLANKS_H
