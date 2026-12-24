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

int32_t nb_host_surface_resize(int64_t app, uint32_t id, uint32_t gen, int w, int h) {
  auto *s = surface(app, id, gen);
  return s && good_dimensions(w, h) && s->resize(w, h);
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
