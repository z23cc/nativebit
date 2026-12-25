#include "nb_linux.h"
#include "../../common/nb_view_frame.h"
#include <gtk/gtk.h>
#define Window XWindow
#include <gdk/x11/gdkx.h>
#include <X11/Xatom.h>
#include <X11/Xutil.h>
#undef Window
#include <gdk/wayland/gdkwayland.h>
#include <wayland-client.h>
#pragma weak XGrabPointer
#pragma weak XUngrabPointer
#pragma weak XQueryPointer
#pragma weak XWarpPointer
#pragma weak XFlush
#pragma weak wl_proxy_marshal_flags
#pragma weak wl_proxy_get_version
#pragma weak wl_proxy_add_listener
#pragma weak wl_proxy_destroy
#pragma weak wl_registry_interface
#pragma weak wl_callback_interface
#pragma weak wl_surface_interface
#pragma weak wl_pointer_interface
#pragma weak wl_region_interface
#include <langinfo.h>
#include <libsecret/secret.h>
#include <deque>
#include <functional>
#include <atomic>
#include <dlfcn.h>
#include <mutex>
#include <set>
#include <unistd.h>
#include <hb-ot.h>
#include <pango/pangocairo.h>
#include <pango/pangofc-fontmap.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_TRUETYPE_TABLES_H
#include FT_MULTIPLE_MASTERS_H
#include <string>
#include <map>
#include "../../common/nb_ax_wire.h"
#include "../../common/nb_pixels.h"
#include <unordered_map>
#include "../../common/nb_clips.h"
#include "../../common/nb_damage.h"
#include "../../common/nb_packet.h"
#include "../../common/nb_filters.h"
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl31.h>
#include <cstdio>
#include <memory>

namespace {
#include "nb_glsl.h"
using namespace nb_packet;
using nb_damage::Rect;

constexpr uint32_t caps = NB_CAP_ALL;

GLuint program(const char *vs, const char *fs,std::string *error=nullptr) {
  GLuint id = glCreateProgram();
  for (GLenum stage : {GL_VERTEX_SHADER, GL_FRAGMENT_SHADER}) {
    GLuint shader = glCreateShader(stage);
    glShaderSource(shader, 1, stage == GL_VERTEX_SHADER ? &vs : &fs, nullptr);
    glCompileShader(shader);
    GLint ok = 0;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    if (!ok) {
      char message[2048]{};
      glGetShaderInfoLog(shader, sizeof(message), nullptr, message);
      if (error) *error=message; else std::fprintf(stderr, "NativeBit shader: %s\n", message);
      glDeleteShader(shader);
      glDeleteProgram(id);
      return 0;
    }
    glAttachShader(id, shader);
    glDeleteShader(shader);
  }
  glLinkProgram(id);
  GLint ok = 0;
  glGetProgramiv(id, GL_LINK_STATUS, &ok);
  if (ok) return id;
  char message[2048]{};
  glGetProgramInfoLog(id, sizeof(message), nullptr, message);
  if (error) *error=message; else std::fprintf(stderr, "NativeBit link: %s\n", message);
  glDeleteProgram(id);
  return 0;
}

#include "nb_textures.h"
#include "nb_fonts.h"
#include "nb_layout.h"
#include "nb_glyphs.h"

#ifdef NB_LINUX_TEST
int failAt = -1;
bool failed = false;
static bool failAllocation() {
  if (failAt < 0 || failAt-- != 0) return false;
  return failed = true;
}
#else
static bool failAllocation() { return false; }
#endif

struct Buffer {
  GLuint texture = 0, fbo = 0;

  void release() {
    glDeleteFramebuffers(1, &fbo);
    glDeleteTextures(1, &texture);
    *this = {};
  }

  bool allocate(int w, int h, GLenum format = GL_SRGB8_ALPHA8) {
    if (format == GL_RGB10_A2 && failAllocation()) return false;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexStorage2D(GL_TEXTURE_2D, 1, format, w, h);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    if (format == GL_RGB10_A2 && failAllocation()) { release(); return false; }
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
    if (glGetError() == GL_NO_ERROR &&
        glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) return true;
    release();
    return false;
  }
};

#include "nb_blur.h"

#include "nb_effect.inc"

struct Device : Textures {
  Effects effects;
  BlurProgram blur{};
  GlyphCache glyphs;
  GdkGLContext *desktop = nullptr;
  EGLDisplay display = EGL_NO_DISPLAY;
  EGLContext context = EGL_NO_CONTEXT;
  GLuint shader = 0, instances = 0, clips = 0;
  struct {
    GLint viewport, inset, shadowOnly, spread, stroke, steps, blurSource, tint;
    GLint mode, opacity, tone, matrix, textOrigin, borderFill;
    GLint fill, fill4, fillKind, offsets, stops, fillCount;
  } u{};
  unsigned generation = 0;
  bool lost = false;

  void drop() {
    if (desktop) {
      gdk_gl_context_make_current(desktop);
      effects.reset(gdk_gl_context_get_current()==desktop);
      if (gdk_gl_context_get_current() == desktop) {
        glDeleteProgram(shader);
        glDeleteProgram(blur.id);
        glDeleteBuffers(1,&instances);
        glDeleteBuffers(1,&clips);
        glDeleteTextures(1,&atlas);
        for (auto &s : surfaces) glDeleteTextures(1,&s.second.texture);
        glyphs.reset(true);
        gdk_gl_context_clear_current();
      }
      g_clear_object(&desktop);
    } else if (context) {
      effects.reset(false);
      if (eglGetCurrentContext() == context)
        eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
      eglDestroyContext(display, context);
      context = EGL_NO_CONTEXT;
    }
    shader = 0;
    blur = {};
    atlas = 0;
    surfaces.clear();
    glyphs.reset(false);
  }

  ~Device() {
    drop();
    if (display) eglTerminate(display);
  }

  bool headless() {
    if (!display) {
      display = eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, nullptr);
      if (!display || !eglInitialize(display, nullptr, nullptr)) return false;
    }
    if (!context) {
      const EGLint config[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_SURFACE_TYPE,
                               EGL_PBUFFER_BIT, EGL_NONE};
      EGLConfig chosen;
      EGLint count = 0;
      const EGLint attrs[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
      if (!eglBindAPI(EGL_OPENGL_ES_API) ||
          !eglChooseConfig(display, config, &chosen, 1, &count) || !count) return false;
      context = eglCreateContext(display, chosen, EGL_NO_CONTEXT, attrs);
      if (!context) return false;
      ++generation;
    }
    if (eglGetCurrentContext() != context &&
        !eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, context)) {
      lost = true;
      return false;
    }
    return true;
  }

  bool current() {
    if (lost) {
      drop();
      lost = false;
    }
    if (auto d = gdk_display_get_default()) {
      if (!desktop) {
        desktop = gdk_display_create_gl_context(d,nullptr);
        if (!desktop) return false;
        gdk_gl_context_set_allowed_apis(desktop,GDK_GL_API_GLES);
        gdk_gl_context_set_required_version(desktop,3,0);
        if (!gdk_gl_context_realize(desktop,nullptr)) {
          g_clear_object(&desktop);
          return false;
        }
        ++generation;
      }
      gdk_gl_context_make_current(desktop);
      if (gdk_gl_context_get_current() != desktop) return false;
    } else if (!headless()) return false;
    if (shader) return true;
    shader = program((std::string(prologue)+vertex).c_str(), (std::string(prologue)+fragment).c_str());
    if (!shader) return false;
    u.textOrigin = glGetUniformLocation(shader, "textOrigin");
    u.borderFill = glGetUniformLocation(shader, "borderFill");
    u.mode = glGetUniformLocation(shader, "mode");
    u.opacity = glGetUniformLocation(shader, "opacity");
    u.tone = glGetUniformLocation(shader,"tone");
    u.matrix = glGetUniformLocation(shader, "adjustment");
    u.viewport = glGetUniformLocation(shader, "viewport");
    u.inset = glGetUniformLocation(shader, "inset");
    u.shadowOnly = glGetUniformLocation(shader, "shadowOnly");
    u.spread = glGetUniformLocation(shader, "spread");
    u.stroke = glGetUniformLocation(shader, "stroke");
    u.steps = glGetUniformLocation(shader, "steps");
    u.blurSource = glGetUniformLocation(shader, "blurSource");
    u.tint = glGetUniformLocation(shader, "tint");
    glGenBuffers(1, &clips);
    glBindBufferBase(GL_UNIFORM_BUFFER, 0, clips);
    u.fill = glGetUniformLocation(shader, "fill");
    u.fill4 = glGetUniformLocation(shader, "fill4");
    u.fillKind = glGetUniformLocation(shader, "fillKind");
    u.offsets = glGetUniformLocation(shader, "offsets");
    u.stops = glGetUniformLocation(shader, "stops");
    u.fillCount = glGetUniformLocation(shader, "fillCount");
    glGenBuffers(1, &instances);
    for (unsigned i = 0; i < 4; ++i) {
      glEnableVertexAttribArray(i);
      glVertexAttribDivisor(i, 1);
    }
    return true;
  }
};

#include "nb_dispatch.h"
#include "nb_snapshot.h"
#include "nb_ime.h"
struct Window;
struct Dialog;
struct Picture;
struct Session;
struct App {
  std::shared_ptr<Session> session;
  int nextImage = 0;
  std::map<int,std::shared_ptr<Picture>> images;
  std::map<uint64_t,Dialog *> dialogs;
  void cancelDialogs(uint32_t window);
  Ledger ledger;
  uint32_t nextWindow = 1;
  std::map<uint32_t,Window *> windows;
  Device device;
  Book book;
};

struct Target {
  Device &gpu;
  Book &book;
  int w, h;
  unsigned generation = 0;
  Buffer image{}, layer[13]{};
  uint64_t pictureOwners[13]{};
  Blur blurs[NB_BLUR_MAX_COUNT]{};
  uint64_t groupAllocations = 0;
  bool accepted = false;
  nb_damage::Frame previous{};
  uint64_t painted = 0;
  const std::vector<nb_view::Placement> *views=nullptr;

  ~Target() {
    if (gpu.current() && generation == gpu.generation) {
      image.release();
      for (auto &b:layer) b.release();
      for (auto &blur : blurs) blur.release();
    }
  }

  bool ready() {
    if (!gpu.current()) return false;
    if (generation != gpu.generation) {
      memset(pictureOwners,0,sizeof(pictureOwners));
      image = {}; for (auto &b:layer) b={};
      for (auto &blur : blurs) blur = {};
      accepted = false;
      previous = {};
      generation = gpu.generation;
    }
    if (!image.fbo && !image.allocate(w, h)) return false;
    glBindFramebuffer(GL_FRAMEBUFFER, image.fbo);
    return true;
  }

  int submit(const Packet &p, bool spill = false);
};

Rect intersect(Rect r, NbCmdWire c) {
  auto x = int32_t(c.w1), y = int32_t(c.w2);
  return {std::clamp(x, r.left, r.right), std::clamp(y, r.top, r.bottom),
          int(std::clamp<int64_t>(int64_t(x) + std::max(0, int32_t(c.w3)), r.left, r.right)),
          int(std::clamp<int64_t>(int64_t(y) + std::max(0, int32_t(c.w4)), r.top, r.bottom))};
}

void scissor(Rect r) {
  glScissor(r.left, r.top, r.right - r.left, r.bottom - r.top);
}

void clear(uint32_t rgba) {
  float a = float(rgba >> 24) / 255;
  auto channel = [=](unsigned n) {
    float v = float((rgba >> n) & 255) / 255;
    return a * (v <= 0.04045f ? v / 12.92f : std::pow((v + 0.055f) / 1.055f, 2.4f));
  };
  glClearColor(channel(0), channel(8), channel(16), a);
  glClear(GL_COLOR_BUFFER_BIT);
}

void setClip(Device &gpu, const NbClipUniform &clip) {
  glBindBuffer(GL_UNIFORM_BUFFER, gpu.clips);
  glBufferData(GL_UNIFORM_BUFFER, sizeof(clip), &clip, GL_STREAM_DRAW);
}

void setFill(Device &gpu, const Packet &packet, const NbSidecarEntry &e, uint32_t tag) {
  NbBoxFill f{};
  if (e.kind == NB_EXT_FILL_QUAD) {
    nb_read_box_fill(packet.extra, &packet.sidecar, &e, tag, e.p[1], &f);
    glUniform4fv(gpu.u.fill, 1, f.f);
    glUniform1f(gpu.u.fill4, f.f[4]);
    glUniform1i(gpu.u.fillKind, f.shape);
    glUniform1fv(gpu.u.offsets, f.count, f.offsets);
    glUniform4fv(gpu.u.stops, f.count, f.colors[0]);
  }
  glUniform1i(gpu.u.fillCount, f.count);
  glUniform1i(gpu.u.borderFill, f.on_border);
}

// GLES 3.0 has no base instance. Point all four attributes into the same packet upload.
void draw(Device &gpu, uint32_t first, uint32_t count, const NbSidecarEntry &e, int vertices = 4) {
  bool shadow = e.kind == NB_EXT_SHADOW;
  glUniform1i(gpu.u.shadowOnly, shadow);
  glUniform1i(gpu.u.inset, shadow && e.p[1]);
  glUniform1f(gpu.u.spread, shadow ? read_wire<float>(e.p) : 0);
  for (unsigned i = 0; i < 4; ++i) {
    auto offset = reinterpret_cast<void *>(sizeof(NbQuad) * first + 16 * i);
    if (i < 2) glVertexAttribPointer(i, 4, GL_FLOAT, GL_FALSE, sizeof(NbQuad), offset);
    else glVertexAttribIPointer(i, 4, GL_UNSIGNED_INT, sizeof(NbQuad), offset);
  }
  glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, vertices, count);
}

int Target::submit(const Packet &p, bool spill) {
  struct Trim {
    GlyphCache &cache;
    ~Trim() { if (int(cache.pages.size()) > cache.maxPages) cache.reset(true); }
  } trim{gpu.glyphs};
  const auto &h0 = p.header;
  if (h0.viewport_w_px != unsigned(w) || h0.viewport_h_px != unsigned(h)) return NB_SUBMIT_NEED_FULL;
  if (p.sidecar.required_caps & ~caps) return NB_SUBMIT_UNSUPPORTED_FEATURE;
  if (!ready()) return NB_SUBMIT_RETRY;
  size_t used = 0;
  uint32_t room = 4U << 20;
  std::vector<NbQuad> prepared;
  std::unordered_map<unsigned, unsigned> additional;
  if (p.sidecar.required_caps & (NB_CAP_STROKES | NB_CAP_GROUP | NB_CAP_R8_ICON_ATLAS)) {
    prepared.resize(h0.quad_count);
    if (h0.quad_count) std::memcpy(prepared.data(), p.quads, h0.quad_count*sizeof(NbQuad));
    for (unsigned i=0; i<p.sidecar.entry_count; ++i) {
      auto e = record<NbSidecarEntry>(p.entries,i);
      if (e.kind == NB_EXT_GROUP) {
        additional[e.cmd_ordinal] = prepared.size();
        auto &q = prepared.emplace_back();
        std::memcpy(&q,e.p,8*sizeof(float));
        q.border_width = read_wire<float>(e.p+8);
      } else if (e.kind == NB_EXT_STROKES) {
        static_assert(sizeof(NbQuad) == sizeof(NbStroke));
        auto first = prepared.size();
        additional[e.cmd_ordinal] = first;
        prepared.resize(first+e.p[0]);
        std::memcpy(prepared.data()+first,nb_stroke_records(p.extra,&p.sidecar,e.p[1]),e.p[0]*sizeof(NbStroke));
      }
    }
  }
  if (p.sidecar.icon_epoch) {
    if (p.sidecar.icon_epoch != gpu.epoch) return NB_SUBMIT_NEED_ICON_REFRESH;
    if (!gpu.pack()) return NB_SUBMIT_RETRY;

    for (unsigned i = 0; i < p.sidecar.entry_count; ++i) {
      auto e = record<NbSidecarEntry>(p.entries, i);
      if (e.kind != NB_EXT_ICON_QUAD) continue;
      auto it = gpu.icons.find(e.p[0]);
      if (it == gpu.icons.end()) return NB_SUBMIT_NEED_ICON_REFRESH;
      auto &q = prepared[record<NbCmdWire>(p.commands, e.cmd_ordinal).w1];
      auto &icon = it->second;
      // Icons use the four corner fields as their atlas rectangle.
      q.r_tl = icon.x;
      q.r_tr = icon.y;
      q.r_br = float(icon.w);
      q.r_bl = float(icon.h);
      q.fill_rgba = e.p[1];
      q.border_width = e.p[2] / 65535.f;
    }
  }
  std::unordered_map<unsigned, std::vector<GlyphRun>> text;
  nb_damage::Frame next;
  next.header = h0;
  size_t hole=0;
  if (views && !views->empty()) {
    if (prepared.empty()) {
      prepared.resize(h0.quad_count);
      std::memcpy(prepared.data(),p.quads,h0.quad_count*sizeof(NbQuad));
    }
    for (auto &row:*views) {
      auto &q=prepared[record<NbCmdWire>(p.commands,row.command).w1];
      q.fill_rgba=uint32_t(std::lround(row.opacity*255))<<24;
      q.shadow_rgba=0;
      q.border_width=0;
    }
  }
  bool partial = !views && nb_damage::bounded(h0) && !p.sidecar.entry_count;
  if (partial) next.capture_effects(nb_effects(p.extra,p.sidecar));
  for (unsigned i = 0; i < h0.cmd_count; ++i) {
    auto cmd = record<NbCmdWire>(p.commands, i);
    if (cmd.tag == NB_CMD_DRAW_SHAPE) {
      auto it = book.shapes.find(cmd.w1);
      if (it == book.shapes.end()) return NB_SUBMIT_NEED_RESHAPE;
      if (uint64_t(cmd.w2) + cmd.w3 > it->second.lines.size()) return NB_SUBMIT_RETRY;
      if (partial && next.ink.empty()) next.ink.resize(h0.cmd_count);
      if (prepared.empty() && h0.quad_count) {
        prepared.resize(h0.quad_count);
        std::memcpy(prepared.data(), p.quads, h0.quad_count * sizeof(NbQuad));
      }
      if (!gpu.glyphs.append(it->second, cmd, h0.scale_factor, prepared, text[i],
                             partial ? &next.ink[i] : nullptr, next, spill, nb_effects_at(nb_effects(p.extra,p.sidecar),i), room,used)) {
        gpu.glyphs.reset(true);
        ++gpu.glyphs.evictions;
        return spill ? NB_SUBMIT_RETRY : submit(p, true);
      }
    }
    if (partial) next.commands.push_back(cmd);
  }
  auto &tiles = gpu.glyphs.tiles;
  while (tiles.size() > used) {
    glDeleteTextures(1,&tiles.back().texture);
    tiles.pop_back();
  }
  Rect region = next.viewport();
  if (partial) {
    next.quads.resize(h0.quad_count);
    if (h0.quad_count) std::memcpy(next.quads.data(), p.quads, h0.quad_count * sizeof(NbQuad));
    partial = nb_damage::eligible(next);
    if (partial && previous.header.flags) region = nb_damage::plan(previous, next);
  }
  unsigned panels = 0;
  painted = region.area();
  if (!painted) return NB_SUBMIT_ACCEPTED;
  glViewport(0, 0, w, h);
  glDisable(GL_DITHER);
  glEnable(GL_SCISSOR_TEST);
  glEnable(GL_BLEND);
  glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
  glUseProgram(gpu.shader);
  glBindBuffer(GL_ARRAY_BUFFER, gpu.instances);
  glBufferData(GL_ARRAY_BUFFER, (prepared.empty() ? h0.quad_count : prepared.size()) * sizeof(NbQuad),
               prepared.empty() ? p.quads : static_cast<const void *>(prepared.data()), GL_STREAM_DRAW);
  glUniform2f(gpu.u.viewport, float(w), float(h));
  Rect stack[kMaxClipDepth + 1]{region};
  NbClipMark marks[kMaxClipDepth]{};
  NbClipUniform clip{}, outer[2]{};
  int level=0;
  NbProgram programs[2];
  auto effects=nb_effects(p.extra,p.sidecar);
  auto ensure=[&](int slot) {
    if (layer[slot].fbo) return true;
    ++groupAllocations;
    return layer[slot].allocate(w,h);
  };
  auto apply=[&](NbProgram &fx) {
    glUniform4fv(glGetUniformLocation(gpu.shader,"fx"),29,fx.data.p[0]);
  };
  bool changed = true;
  size_t groupDepth[2]{};
  unsigned groupQuad[2]{};
  size_t depth = 0;
  unsigned ordinal = 0;
  scissor(region);
  if ((h0.flags & 1) || !accepted) clear(h0.flags & 1 ? h0.clear_rgba : 0);
  for (unsigned i = 0; i < h0.cmd_count; ++i) {
    auto c = record<NbCmdWire>(p.commands, i);
    NbSidecarEntry e{};
    if (ordinal < p.sidecar.entry_count) {
      auto entry = record<NbSidecarEntry>(p.entries, ordinal);
      if (entry.cmd_ordinal == i) { e = entry; ++ordinal; }
    }
    float curve = nb_curve_at(nb_effects(p.extra,p.sidecar),i);
    changed |= curve != clip.curve;
    clip.curve = curve;
    if (c.tag == NB_CMD_PUSH_CLIP) {
      marks[depth] = nb_clip_mark(&clip);
      bool visible = nb_clip_push(&clip, &c, &e);
      stack[depth+1] = !visible ? Rect{} : clip.turns ? stack[depth] : intersect(stack[depth],c);
      if (e.kind==NB_EXT_GROUP && nb_projected(effects,i)) stack[depth+1]=intersect(region,c);
      scissor(stack[++depth]);
      if (e.kind == NB_EXT_GROUP) {
        groupDepth[level]=depth;
        groupQuad[level]=additional.at(i);
        outer[level]=clip;
        programs[level]=nb_program(effects,i,e.p,level,w,h);
        if (!ensure(level)) return NB_SUBMIT_RETRY;
        clip={};
        glBindTexture(GL_TEXTURE_2D,0);
        glBindFramebuffer(GL_FRAMEBUFFER,layer[level++].fbo);
        scissor(region); clear(0); scissor(stack[depth]);
      }
      changed = true;
    } else if (c.tag == NB_CMD_POP_CLIP) {
      if (level && depth==groupDepth[level-1]) {
        auto &fx=programs[--level];
        auto &parent=level?layer[0]:image;
        clip=outer[level];
        auto &pic=fx.picture;
        if (pic.id) {
          auto found=gpu.effects.items.find(pic.id);
          if (found==gpu.effects.items.end() || !found->second->picture) return NB_SUBMIT_UNSUPPORTED_FEATURE;
          auto &program=*found->second;
          std::lock_guard<std::mutex> guard(program.lock);
          if (!program.ready || !ensure(pic.dst)) return NB_SUBMIT_RETRY;
          if (!program.shader) return NB_SUBMIT_UNSUPPORTED_FEATURE;
          GLuint id=program.shader;
          glUseProgram(id);
          glBindFramebuffer(GL_FRAMEBUFFER,layer[pic.dst].fbo);
          scissor(region); clear(0);
          auto r=nb_fx_rect(&fx);
          scissor({r.x,r.y,r.r,r.b});
          nb_picture_slots(&pic,pictureOwners);
          GLuint content=layer[level].texture;
          GLuint sources[]={content,parent.texture,pic.prev?layer[pic.prev].texture:content,pic.from?layer[pic.from].texture:content};
          for (int j=3;j>=0;--j) {
            glActiveTexture(GL_TEXTURE0+j);
            glBindTexture(GL_TEXTURE_2D,sources[j]);
          }
          glUniform4fv(program.uniform,18,pic.data);
          glDisable(GL_BLEND); glDrawArrays(GL_TRIANGLES,0,3); glEnable(GL_BLEND);
          for (int j=3;j>=0;--j) {glActiveTexture(GL_TEXTURE0+j);glBindTexture(GL_TEXTURE_2D,0);}
          glUseProgram(gpu.shader);
          fx.source=pic.dst;
        }
        setClip(gpu,clip);
        glUniform1i(gpu.u.mode,3);
        glUniform1i(glGetUniformLocation(gpu.shader,"other"),1);
        for (;;) {
          int src,other;
          int dst=nb_pass(&fx,&src,&other);
          if (dst>=0 && !ensure(dst)) return NB_SUBMIT_RETRY;
          if (dst<0 && fx.blend) {
            if (!ensure(5)) return NB_SUBMIT_RETRY;
            glBindFramebuffer(GL_FRAMEBUFFER,parent.fbo);
            glBindTexture(GL_TEXTURE_2D,layer[5].texture);
            glCopyTexSubImage2D(GL_TEXTURE_2D,0,0,0,0,0,w,h);
            other=5;
          }
          glBindFramebuffer(GL_FRAMEBUFFER,dst>=0?layer[dst].fbo:parent.fbo);
          glActiveTexture(GL_TEXTURE1);
          glBindTexture(GL_TEXTURE_2D,layer[other<0?src:other].texture);
          glActiveTexture(GL_TEXTURE0);
          glBindTexture(GL_TEXTURE_2D,layer[src].texture);
          auto r=nb_fx_rect(&fx);
          if (dst<0 && fx.path.n) {
            auto r=nb_local_rect(&fx);
            if (r.r<=r.x || r.b<=r.y || !ensure(12)) return NB_SUBMIT_RETRY;
            int stride=nb_mask_row_bytes(r);
            std::vector<uint8_t> pixels(stride*(r.b-r.y));
            nb_raster_path(&fx,r,pixels.data());
            glUniform1i(glGetUniformLocation(gpu.shader,"pathMask"),2);
            glActiveTexture(GL_TEXTURE2);
            glBindTexture(GL_TEXTURE_2D,layer[12].texture);
            glPixelStorei(GL_UNPACK_ROW_LENGTH,stride/4);
            glTexSubImage2D(GL_TEXTURE_2D,0,r.x,r.y,r.r-r.x,r.b-r.y,GL_RGBA,GL_UNSIGNED_BYTE,pixels.data());
            glPixelStorei(GL_UNPACK_ROW_LENGTH,0);
            glBindFramebuffer(GL_FRAMEBUFFER,parent.fbo);
            glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D,layer[src].texture);
          }
          auto a=stack[depth-1];
          if (dst>=0) {scissor(region); clear(0); a=region;}
          scissor({std::max(r.x,a.left),std::max(r.y,a.top),std::min(r.r,a.right),std::min(r.b,a.bottom)});
          apply(fx);
          if (other==5) glDisable(GL_BLEND);
          draw(gpu,groupQuad[level],1,e);
          if (other==5) glEnable(GL_BLEND);
          if (dst<0) break;
        }
        glActiveTexture(GL_TEXTURE1); glBindTexture(GL_TEXTURE_2D,0); glActiveTexture(GL_TEXTURE0);
      }
      changed = true;
      scissor(stack[--depth]);
      nb_clip_pop(&clip, &marks[depth]);
    } else if (stack[depth].area()) {
      if (changed) setClip(gpu,clip);
      changed = false;
      // Erase the placeholder at its own draw ordinal. Later draws occlude the native GTK child.
      if (views && hole<views->size() && (*views)[hole].command==i) {
        ++hole;
        setFill(gpu,p,{},c.tag);
        glUniform1i(gpu.u.mode,0);
        glBlendFunc(GL_ZERO,GL_ONE_MINUS_SRC_ALPHA);
        draw(gpu,c.w1,1,{});
        glBlendFunc(GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
        continue;
      }
      setFill(gpu, p, e, c.tag);
      if (c.tag == NB_CMD_DRAW_SHAPE) {
        glUniform1i(gpu.u.mode, 2);
        glUniform2f(gpu.u.textOrigin, read_wire<float>(&c.w4), read_wire<float>(&c.w5));
        for (auto run : text.at(i)) {
          glBindTexture(GL_TEXTURE_2D, run.texture);
          draw(gpu, run.first, run.count, e);
        }
        continue;
      }
      int mode = 0;
      if (e.kind == NB_EXT_STROKES) {
        auto s = nb_stroke_uniform(p.extra,&p.sidecar,&e,w,h);
        glUniform1i(gpu.u.mode,-1);
        glUniform4f(gpu.u.stroke,s.origin[0],s.origin[1],s.scale[0],s.scale[1]);
        glUniform1i(gpu.u.steps,s.steps);
        glUniform1f(gpu.u.opacity,s.opacity);
        draw(gpu,additional.at(i),e.p[0],e,2*(s.steps+1));
        continue;
      } else if (e.kind == NB_EXT_BACKDROP_BLUR) {
        NbBackdropBlur b{};
        nb_read_backdrop_blur(&e,w,h,&b);
        GLuint texture = blurs[panels++].render(b,gpu.blur,image.texture);
        glUseProgram(gpu.shader);
        glBindFramebuffer(GL_FRAMEBUFFER,image.fbo);
        glBindTexture(GL_TEXTURE_2D,texture);
        glViewport(0,0,w,h);
        glEnable(GL_SCISSOR_TEST);
        glEnable(GL_BLEND);
        if (texture) {
          NbBlurPanel panel{};
          nb_blur_panel(&b,&panel);
          glUniform4fv(gpu.u.blurSource,1,panel.source);
          glUniform4fv(gpu.u.tint,1,panel.tint);
          glUniform1f(gpu.u.opacity,panel.opacity);
          mode = -2;
        }
      } else if (e.kind == NB_EXT_ICON_QUAD) {
        glBindTexture(GL_TEXTURE_2D, gpu.atlas);
        mode = 1;
        while (ordinal < p.sidecar.entry_count) {
          auto nextIcon = record<NbSidecarEntry>(p.entries, ordinal);
          if (nextIcon.kind != NB_EXT_ICON_QUAD || nextIcon.cmd_ordinal != i + 1) break;
          ++i;
          ++ordinal;
          ++c.w2;
        }
      } else if (e.kind == NB_EXT_SURFACE_QUAD) {
        auto it = gpu.surfaces.find(e.p[0]);
        if (e.p[1] == gpu.generation && it != gpu.surfaces.end() && it->second.revision > 1) {
          glBindTexture(GL_TEXTURE_2D, it->second.texture);
          mode = 4 | e.p[3] | ((e.p[3] & NB_SURFACE_NEAREST) ? 8 : 0);
          auto fx=nb_program(effects,i,nullptr,0,w,h);
          fx.data.p[16][1]=float(fx.count);
          apply(fx);
          glUniform1f(gpu.u.opacity, e.p[2] / 65535.f);
          float m[3];
          std::memcpy(m, e.p + 5, sizeof(m));
          auto tone = nb_tone(nb_effects(p.extra,p.sidecar),i);
          glUniform2f(gpu.u.tone,tone.sigma,float(tone.start));
          glUniform4f(gpu.u.matrix, m[0], m[1], m[2], float(e.p[4]));
        }
      }
      glUniform1i(gpu.u.mode, mode);
      while (!e.kind && i + 1 < h0.cmd_count) {
        if (views && hole<views->size() && (*views)[hole].command==i+1) break;
        if (ordinal < p.sidecar.entry_count &&
            record<NbSidecarEntry>(p.entries, ordinal).cmd_ordinal == i + 1) break;
        auto after = record<NbCmdWire>(p.commands, i + 1);
        if (after.tag != NB_CMD_DRAW_QUAD_RANGE) break;
        c.w2 += after.w2;
        ++i;
      }
      draw(gpu, c.w1, c.w2, e);
    }
  }
  if (glGetError() != GL_NO_ERROR) {
    gpu.lost = true;
    return NB_SUBMIT_RETRY;
  }
  for (; panels<NB_BLUR_MAX_COUNT; ++panels)
    if (blurs[panels].passes[0].fbo) blurs[panels].release();
  previous = partial ? std::move(next) : nb_damage::Frame{};
  accepted = true;
  return NB_SUBMIT_ACCEPTED;
}
} // namespace

int32_t nb_host_protocol_versions(uint32_t *out) {
  if (!out) return 0;
  uint32_t versions[] = {NB_FRAME_VERSION, NB_SIDECAR_VERSION, NB_EVENT_RING_VERSION,
                         NB_DISPATCH_LEDGER_VERSION, NB_AX_VERSION, NB_WIRE_ABI_VERSION};
  std::memcpy(out, versions, sizeof(versions));
  return 1;
}

int64_t nb_host_app_create() {
  if (g_getenv("DISPLAY") || g_getenv("WAYLAND_DISPLAY")) gtk_init_check();
  std::unique_ptr<App> app(new (std::nothrow) App);
  return app && app->device.current() ? reinterpret_cast<int64_t>(app.release()) : 0;
}

void nb_host_app_destroy(int64_t handle) {
  std::unique_ptr<App> app(reinterpret_cast<App *>(handle));
  if (app) app->images.clear();
  if (app) app->cancelDialogs(0);
  while (app && !app->windows.empty())
    nb_host_window_destroy(reinterpret_cast<int64_t>(app->windows.begin()->second));
}
uint32_t nb_host_app_caps(int64_t app) { return app ? caps : 0; }
uint32_t nb_host_shell_caps(int64_t app) {
  return app ? NB_SHELLCAP_SYSTEM_FILE_DIALOG | NB_SHELLCAP_MULTI_WINDOW | NB_SHELLCAP_HOVER_POINTER | NB_SHELLCAP_NBAX_V7 : 0;
}
uint32_t nb_host_primary_mod(int64_t) { return NB_MOD_CTRL; }

int64_t nb_host_offscreen_create(int64_t handle, int32_t w, int32_t h) {
  if (!handle || !good_dimensions(w, h)) return 0;
  auto &gpu = reinterpret_cast<App *>(handle)->device;
  std::unique_ptr<Target> t(new (std::nothrow) Target{gpu, reinterpret_cast<App *>(handle)->book, w, h});
  return t && t->ready() ? reinterpret_cast<int64_t>(t.release()) : 0;
}

void nb_host_offscreen_destroy(int64_t target) { delete reinterpret_cast<Target *>(target); }

int32_t nb_host_offscreen_submit_ext(int64_t handle, const uint8_t *base, int32_t n,
                                     const uint8_t *extra, int32_t len) {
  if (!handle) return NB_SUBMIT_RETRY;
  Packet p;
  int status = validate(base, n, extra, len, p);
  if (status != NB_SUBMIT_ACCEPTED) return status;
  try {
    return reinterpret_cast<Target *>(handle)->submit(p);
  } catch (const std::bad_alloc &) {
    return NB_SUBMIT_RETRY;
  }
}

int32_t nb_host_offscreen_submit(int64_t handle, const uint8_t *base, int32_t n) {
  return nb_host_offscreen_submit_ext(handle, base, n, nullptr, 0);
}

int32_t nb_host_offscreen_read_rgba(int64_t handle, uint8_t *out, int32_t cap) {
  auto *t = reinterpret_cast<Target *>(handle);
  if (!t || !out || cap < t->w * t->h * 4 || !t->ready() || !t->accepted) return 0;
  glReadPixels(0, 0, t->w, t->h, GL_RGBA, GL_UNSIGNED_BYTE, out);
  return glGetError() == GL_NO_ERROR ? t->w * t->h * 4 : 0;
}

int32_t nb_host_offscreen_save_png(int64_t handle,const uint8_t *path,int len) {
  auto t=reinterpret_cast<Target *>(handle);
  auto name=reinterpret_cast<const char *>(path);
  if (!t || !name || len<=0 || !g_utf8_validate(name,len,nullptr)) return 0;
  g_autofree char *dest=g_strndup(name,len);
  g_autoptr(GdkPixbuf) image=gdk_pixbuf_new(GDK_COLORSPACE_RGB,true,8,t->w,t->h);
  if (!image) return 0;
  auto data=gdk_pixbuf_get_pixels(image);
  int n=nb_host_offscreen_read_rgba(handle,data,t->w*t->h*4);
  if (!n) return 0;
  // The render target stores sRGB-encoded, linear-premultiplied channels.
  for (int i=0;i<n;i+=4) {
    int alpha=data[i+3];
    if (alpha==255) continue;
    for (int c=0;c<3;++c) {
      float s=data[i+c]/255.f;
      float linear=s<=.04045f ? s/12.92f : std::pow((s+.055f)/1.055f,2.4f);
      float v=alpha ? std::min(1.f,linear*255/alpha) : 0.f;
      data[i+c]=std::lround(255*(v<=.0031308f ? v*12.92f : 1.055f*std::pow(v,1/2.4f)-.055f));
    }
  }
  return gdk_pixbuf_save(image,dest,"png",nullptr,nullptr);
}

extern "C" uint64_t nb_host_thread_cpu_ns() {
  timespec t{};
  return clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t)==0 ? t.tv_sec*1000000000ULL+t.tv_nsec : 0;
}

uint32_t nb_host_offscreen_read_pixel(int64_t handle, int32_t x, int32_t y) {
  auto *t = reinterpret_cast<Target *>(handle);
  if (!t || x < 0 || y < 0 || x >= t->w || y >= t->h || !t->ready() || !t->accepted) return 0;
  uint32_t pixel = 0;
  glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, &pixel);
  return glGetError() == GL_NO_ERROR ? pixel : 0;
}

#include "nb_window.inc"
#include "nb_clip.inc"
#include "nb_session.inc"
#include "nb_machine.inc"
#include "nb_input.inc"
#include "nb_planes.inc"
#include "nb_promises.inc"
#include "nb_drop.inc"
#include "nb_access.inc"
#include "nb_surfaces.inc"
#include "nb_effect_draw.inc"
#include "nb_images.inc"
#include "nb_text.inc"
#include "nb_outline.inc"
#include "nb_services.inc"
#include "nb_families.inc"
#include "nb_spell.inc"
#include "nb_dialog.inc"
#include "nb_panels.inc"
#include "nb_audio.inc"
#include "nb_player.inc"
#include "nb_camera.inc"
#include "nb_speech.inc"
#include "nb_playing.inc"
#include "nb_gamepad.inc"
#include "nb_midi.inc"
#include "nb_files.inc"
#include "nb_preferences.inc"
#include "nb_tray.inc"
#include "nb_launcher.inc"
#include "nb_controls.inc"
#include "nb_web.inc"
#include "nb_binding.inc"
#include "nb_ime.inc"

#ifdef NB_LINUX_TEST
#include "tests/devices.inc"
extern "C" uint64_t nb_test_group_allocations(int64_t target) {
  return reinterpret_cast<Target *>(target)->groupAllocations;
}
int nb_test_fail_blur(int n) {
  failAt = n;
  bool hit = failed;
  failed = false;
  return hit;
}
unsigned nb_test_resets(int64_t app) { return reinterpret_cast<App *>(app)->device.glyphs.evictions; }
std::string nb_test_identity(int64_t app, int slot) {
  return bookFor(app)->pending.at("nb-app-"+std::to_string(slot)).front().name;
}
void nb_test_lose_device(int64_t app) { reinterpret_cast<App *>(app)->device.lost = true; }
uint64_t nb_test_damage(int64_t target) { return reinterpret_cast<Target *>(target)->painted; }
#endif
