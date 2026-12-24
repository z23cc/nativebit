#include "../../common/nb_pdf_worker.h"
#if __has_include(<poppler.h>)
#include <poppler.h>

namespace {
struct NativePdf {
  PopplerDocument *doc = nullptr;
  ~NativePdf() {
    if (doc) g_object_unref(doc);
  }
  int destination(PopplerAction *action) {
    if (!action || action->type != POPPLER_ACTION_GOTO_DEST) return 0;
    auto d = action->goto_dest.dest;
    if (!d) return 0;
    if (d->type != POPPLER_DEST_NAMED) return d->page_num;
    auto resolved = poppler_document_find_dest(doc, d->named_dest);
    if (!resolved) return 0;
    int n = resolved->page_num;
    poppler_dest_free(resolved);
    return n;
  }
  void outline(Answer &a, PopplerIndexIter *it, int depth, int &left) {
    if (!it) return;
    std::unique_ptr<PopplerIndexIter, decltype(&poppler_index_iter_free)> hold(it, poppler_index_iter_free);
    if (depth > 32) return;
    do {
      if (--left < 0) break;
      auto action = poppler_index_iter_get_action(it);
      int n = destination(action);
      if (n && action->any.title && strlen(action->any.title) <= 2048) {
        a.number(n);
        a.number(depth);
        a.text(action->any.title);
      }
      if (action) poppler_action_free(action);
      outline(a, poppler_index_iter_get_child(it), depth + 1, left);
    } while (poppler_index_iter_next(it));
  }
  void open(Answer &a, std::vector<uint8_t> &bytes, const std::string &secret) {
    GError *err = nullptr;
    auto data = g_bytes_new_static(bytes.data(), bytes.size());
    doc = poppler_document_new_from_bytes(data, secret.c_str(), &err);
    g_bytes_unref(data);
    if (!doc) {
      bool locked = g_error_matches(err, POPPLER_ERROR, POPPLER_ERROR_ENCRYPTED);
      g_clear_error(&err);
      throw locked ? -1 : -2;
    }
    int count = poppler_document_get_n_pages(doc);
    auto flags = poppler_document_get_permissions(doc);
    a.header(count, 4 | ((flags & POPPLER_PERMISSIONS_OK_TO_COPY) ? 1 : 0) |
                        ((flags & POPPLER_PERMISSIONS_OK_TO_PRINT) ? 2 : 0));
    for (int i = 0; i < count; i++) {
      if (a.cancelled) throw -2;
      auto page = poppler_document_get_page(doc, i);
      if (!page) throw -2;
      double w, h;
      poppler_page_get_size(page, &w, &h);
      g_object_unref(page);
      a.size(w, h);
    }
    int left = 10000;
    outline(a, poppler_index_iter_new(doc), 0, left);
  }
  void draw(int i, int w, int h, uint8_t *dst) {
    auto page = poppler_document_get_page(doc, i);
    if (!page) throw -2;
    double width, height;
    poppler_page_get_size(page, &width, &height);
    auto surface = cairo_image_surface_create_for_data(dst, CAIRO_FORMAT_ARGB32, w, h, w * 4);
    auto ctx = cairo_create(surface);
    cairo_scale(ctx, w / width, h / height);
    poppler_page_render(page, ctx);
    auto ok = cairo_status(ctx) == CAIRO_STATUS_SUCCESS;
    cairo_destroy(ctx);
    cairo_surface_destroy(surface);
    g_object_unref(page);
    if (!ok) throw -2;
  }
  void layer(int i, Answer &a) {
    auto page = poppler_document_get_page(doc, i);
    std::unique_ptr<PopplerPage, decltype(&g_object_unref)> hold(page, g_object_unref);
    if (!page) throw -2;
    guint n = 0;
    g_autofree PopplerRectangle *rects = nullptr;
    if ((poppler_document_get_permissions(doc) & POPPLER_PERMISSIONS_OK_TO_COPY) &&
        poppler_page_get_text_layout(page, &rects, &n)) {
      g_autofree char *text = poppler_page_get_text(page);
      if (n > 65536) throw -3;
      bool line = false;
      char *p = text;
      for (guint j = 0; j < n && p && *p && !a.cancelled; j++) {
        auto r = rects[j];
        auto start = p;
        p = g_utf8_next_char(p);
        if (*start == '\n' || *start == '\r') {
          line = true;
          continue;
        }
        // Poppler can give a vertical space the preceding word's height and a reversed x span.
        // Use the gap along the line and the overlap across it.
        if (*start == ' ' && r.x2 <= r.x1 && j > 0 && j + 1 < n) {
          const auto &prev = rects[j - 1], &next = rects[j + 1];
          r.x1 = std::max(prev.x1, next.x1);
          r.x2 = std::min(prev.x2, next.x2);
          r.y1 = std::min(prev.y2, next.y2);
          r.y2 = std::max(prev.y1, next.y1);
        }
        a.box(0, r.x1, r.y1, r.x2 - r.x1, r.y2 - r.y1, (line ? "\n" : "") + std::string(start, p));
        line = false;
      }
    }
    double width, height;
    poppler_page_get_size(page, &width, &height);
    auto links = poppler_page_get_link_mapping(page);
    int left = 1024;
    for (auto it = links; it && --left >= 0; it = it->next) {
      auto l = static_cast<PopplerLinkMapping *>(it->data);
      const auto &r = l->area;
      int target = destination(l->action);
      auto url = l->action && l->action->type == POPPLER_ACTION_URI ? l->action->uri.uri : nullptr;
      if (target || (url && strlen(url) <= 4096))
        a.box(target ? target : -1, r.x1, height - r.y2, r.x2 - r.x1, r.y2 - r.y1, url ? url : "");
    }
    poppler_page_free_link_mapping(links);
  }
};
} // namespace
#else
namespace {
struct NativePdf {
  void open(Answer &, std::vector<uint8_t> &, const std::string &) { throw -4; }
  void draw(int, int, int, uint8_t *) {}
  void layer(int, Answer &) {}
};
} // namespace
#endif

extern "C" int64_t nb_pdf_open(const uint8_t *data, int32_t n, const uint8_t *secret, int32_t length) {
  return start_pdf<NativePdf>(data, n, secret, length);
}
