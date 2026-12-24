static Device *device(int64_t app) {
  return app ? &reinterpret_cast<App *>(app)->device : nullptr;
}

static Surface *surface(int64_t app, uint32_t id, uint32_t gen) {
  auto *d = device(app);
  if (!d || !d->current() || gen != d->generation) return nullptr;
  auto it = d->surfaces.find(id);
  return it == d->surfaces.end() ? nullptr : &it->second;
}

int32_t nb_host_surface_create(int64_t app, int w, int h, uint32_t storage, uint32_t *ref) {
  auto *d = device(app);
  if (!d || !ref || !good_dimensions(w, h) || storage > NB_SURFACE_STORAGE_PRIVATE ||
      !d->next || !d->current()) return 0;
  try {
    auto id = d->next++;
    auto &s = d->surfaces[id];
    s.privateStorage = storage == NB_SURFACE_STORAGE_PRIVATE;
    if (!s.resize(w, h)) { d->surfaces.erase(id); return 0; }
    ref[0] = id;
    ref[1] = d->generation;
    return 1;
  } catch (const std::bad_alloc &) { return 0; }
}

void nb_host_surface_destroy(int64_t app, uint32_t id, uint32_t gen) {
  if (auto *s = surface(app, id, gen)) {
    glDeleteTextures(1, &s->texture);
    device(app)->surfaces.erase(id);
  }
}

int32_t nb_host_surface_is_alive(int64_t app, uint32_t id, uint32_t gen) {
  return surface(app, id, gen) != nullptr;
}

int32_t nb_host_surface_size_px(int64_t app, uint32_t id, uint32_t gen, int *wh) {
  auto *s = surface(app, id, gen);
  if (!s || !wh) return 0;
  wh[0] = s->w;
  wh[1] = s->h;
  return 1;
}

uint64_t nb_host_surface_revision(int64_t app, uint32_t id, uint32_t gen) {
  auto *s = surface(app, id, gen);
  return s ? s->revision : 0;
}

#include "../../common/nb_frames.inc"

static bool frame_context(int64_t app) {
  auto *d = device(app);
  if (!d || !d->current()) return false;
  GLint minor = 0;
  glGetIntegerv(GL_MINOR_VERSION, &minor);
  return minor >= 1;
}

// The producer uses this context on the UI thread for both creation and reuse.
int32_t nb_frames_current(int64_t writer) {
  auto *f = reinterpret_cast<NbFrames *>(writer);
  return f && frame_context(f->app);
}

static void wake_frames(NbFrames *) { g_main_context_wakeup(nullptr); }
static void finish_frame(NbLease lease, int status) { lease.done(lease.ctx, status); }
static int import_frame(NbFrames *f, int kind, void *object, void **out) {
  GLuint id = GLuint(reinterpret_cast<uintptr_t>(object));
  if (kind != NB_FRAME_GL || !frame_context(f->app) || !glIsTexture(id)) return NB_FRAME_FORMAT;
  GLint previous = 0, w = 0, h = 0, format = 0;
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &previous);
  glBindTexture(GL_TEXTURE_2D, id);
  glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_WIDTH, &w);
  glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_HEIGHT, &h);
  glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_INTERNAL_FORMAT, &format);
  glBindTexture(GL_TEXTURE_2D, previous);
  if (glGetError() != GL_NO_ERROR || format != GL_SRGB8_ALPHA8) return NB_FRAME_FORMAT;
  if (w != f->w || h != f->h) return NB_FRAME_SIZE;
  *out = object;
  return NB_FRAME_OK;
}

static int place_frame(NbFrames *f, NbLease *lease, uint32_t sid, uint32_t gen) {
  auto *s = surface(f->app, sid, gen);
  GLuint id = GLuint(reinterpret_cast<uintptr_t>(lease->object));
  if (!s || s->privateStorage || id == s->texture || !glIsTexture(id)) return -1;
  GLint read = 0, draw = 0;
  glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &read);
  glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &draw);
  bool clip = glIsEnabled(GL_SCISSOR_TEST);
  GLuint fb[2];
  glGenFramebuffers(2, fb);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, fb[0]);
  glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, id, 0);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, fb[1]);
  glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, s->texture, 0);
  glDisable(GL_SCISSOR_TEST);
  glBlitFramebuffer(0, 0, f->w, f->h, 0, 0, f->w, f->h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
  if (clip) glEnable(GL_SCISSOR_TEST);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, read);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, draw);
  glDeleteFramebuffers(2, fb);
  if (glGetError() != GL_NO_ERROR) return -1;
  ++s->revision;
  return 1;
}

int32_t nb_host_surface_resize(int64_t app, uint32_t id, uint32_t gen, int w, int h) {
  auto *s = surface(app, id, gen);
  return s && !s->floating && good_dimensions(w, h) && s->resize(w, h);
}

static int upload(Surface *s, const uint8_t *data, int len, int off, int stride, NbPixelRect r,
                  bool straight) {
  if (!s || s->privateStorage || !data || !nb_pixel_rows_fit(r, s->w, s->h, len, off, stride))
    return 0;
  std::unique_ptr<uint8_t[]> pixels(new (std::nothrow) uint8_t[size_t(r.w) * r.h * 4]);
  if (!pixels) return 0;
  for (int y = 0; y < r.h; ++y) {
    auto *dest = pixels.get() + y * r.w * 4;
    auto *src = data + off + y * stride;
    if (straight) std::memcpy(dest, src, r.w * 4);
    else nb_unpremultiply_row(dest, src, r.w);
    for (int i = 0; i < r.w * 4; i += 4) std::swap(dest[i], dest[i+2]);
  }
  glBindTexture(GL_TEXTURE_2D, s->texture);
  glTexSubImage2D(GL_TEXTURE_2D, 0, r.x, r.y, r.w, r.h, GL_RGBA, GL_UNSIGNED_BYTE, pixels.get());
  if (glGetError() != GL_NO_ERROR) return 0;
  ++s->revision;
  return 1;
}

int32_t nb_host_surface_upload_bgra8(int64_t app, uint32_t id, uint32_t gen, const uint8_t *data,
                                     int len, int w, int h, int pitch) {
  auto *s = surface(app, id, gen);
  return s && w == s->w && h == s->h && upload(s, data, len, 0, pitch, {0, 0, w, h}, true);
}

int32_t nb_host_surface_upload_pixels(int64_t app, uint32_t id, uint32_t gen, const uint8_t *data,
                                      int len, int off, int stride, int x, int y, int w, int h) {
  return upload(surface(app, id, gen), data, len, off, stride, {x, y, w, h}, false);
}

int32_t nb_host_surface_gpu_fill_rgba(int64_t app, uint32_t id, uint32_t gen, uint32_t rgba) {
  auto *s = surface(app, id, gen);
  if (!s || !s->privateStorage) return 0;
  GLuint fb;
  glGenFramebuffers(1, &fb);
  glBindFramebuffer(GL_FRAMEBUFFER, fb);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, s->texture, 0);
  glDisable(GL_SCISSOR_TEST);
  clear(rgba);
  glDeleteFramebuffers(1, &fb);
  if (glGetError() != GL_NO_ERROR) return 0;
  ++s->revision;
  return 1;
}

uint32_t nb_host_register_r8_icon(int64_t app, int w, int h, const uint8_t *pixels, int n,
                                  uint32_t *epoch) {
  auto *d = device(app);
  if (!d || !d->next || !pixels || !good_dimensions(w, h) || w*h != n) return 0;
  try {
    uint32_t id = d->next++;
    d->icons.emplace(id, Icon{w, h, {pixels, pixels+n}});
    d->dirty = true;
    if (epoch) *epoch = d->epoch;
    return id;
  } catch (const std::bad_alloc &) { return 0; }
}

void nb_host_release_icon(int64_t app, uint32_t id, uint32_t epoch) {
  auto *d = device(app);
  if (d && epoch == d->epoch && d->icons.erase(id)) d->dirty = true;
}

uint32_t nb_host_app_icon_epoch(int64_t app) { return app ? device(app)->epoch : 0; }
uint32_t nb_host_app_bump_icon_epoch(int64_t app) {
  auto *d = device(app);
  if (!d) return 0;
  d->icons.clear();
  d->dirty = true;
  return ++d->epoch;
}
int32_t nb_host_app_icon_count(int64_t app) { return app ? int(device(app)->icons.size()) : 0; }

uint32_t nb_linux_icon(int64_t app,const char *name,float px,uint32_t *epoch) {
  auto display=gdk_display_get_default();
  if (!display || !name || !(px>0 && px<=512) || strchr(name,'/')) return 0;
  auto theme=gtk_icon_theme_get_for_display(display);
  for (auto pair : {std::pair{"magnifyingglass","system-search-symbolic"},{"xmark","window-close-symbolic"},
                    {"plus","list-add-symbolic"},{"minus","list-remove-symbolic"},{"trash","user-trash-symbolic"},
                    {"folder","folder-symbolic"},{"star.fill","starred-symbolic"}})
    if (!strcmp(name,pair.first)) name=pair.second;
  if (!gtk_icon_theme_has_icon(theme,name)) return 0;
  int n=std::max(1,int(std::lround(px)));
  g_autoptr(GtkIconPaintable) icon=gtk_icon_theme_lookup_icon(theme,name,nullptr,n,1,
      gtk_widget_get_default_direction(),GTK_ICON_LOOKUP_FORCE_SYMBOLIC);
  g_autoptr(GFile) file=gtk_icon_paintable_get_file(icon);
  if (!file || !gtk_icon_paintable_is_symbolic(icon)) return 0;
  g_autoptr(GFileInputStream) stream=g_file_read(file,nullptr,nullptr);
  if (!stream) return 0;
  g_autoptr(GdkPixbuf) image=gdk_pixbuf_new_from_stream_at_scale(G_INPUT_STREAM(stream),n,n,true,nullptr,nullptr);
  if (!image || !gdk_pixbuf_get_has_alpha(image)) return 0;
  int w=gdk_pixbuf_get_width(image),h=gdk_pixbuf_get_height(image);
  g_autofree uint8_t *mask=static_cast<uint8_t *>(g_try_malloc0(n*n));
  if (!mask || w>n || h>n) return 0;
  for (int y=0;y<h;y++) {
    auto row=gdk_pixbuf_read_pixels(image)+gdk_pixbuf_get_rowstride(image)*y;
    for (int x=0;x<w;x++) mask[(y+(n-h)/2)*n+x+(n-w)/2]=row[x*4+3];
  }
  return nb_host_register_r8_icon(app,n,n,mask,n*n,epoch);
}

extern "C" void nb_host_display(int64_t, uint32_t, int, float *) {}

extern "C" uint64_t nb_host_linear(int64_t app, int w, int h, const uint16_t *pixels, int n) {
  auto *d = device(app);
  if (!d || !pixels || !good_dimensions(w, h) || n != w*h*4 || !d->next || !d->current()) return 0;
  try {
    auto id = d->next++;
    auto &s = d->surfaces[id];
    s.privateStorage = s.floating = true;
    if (!s.resize(w, h)) { d->surfaces.erase(id); return 0; }
    glBindTexture(GL_TEXTURE_2D, s.texture);
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, w, h, GL_RGBA, GL_HALF_FLOAT, pixels);
    if (glGetError() != GL_NO_ERROR) {
      nb_host_surface_destroy(app, id, d->generation);
      return 0;
    }
    ++s.revision;
    return (uint64_t(d->generation) << 32) | id;
  } catch (const std::bad_alloc &) { return 0; }
}
