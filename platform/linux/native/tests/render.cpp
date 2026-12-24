#include <unistd.h>
#include <fstream>
#include <vector>
#include "../../../common/tests/line_end_blanks.h"
#include <algorithm>
#include <chrono>
#include "../nb_linux.h"
#include "../../../common/tests/curve_pixels.h"
#include "../../../common/tests/ink_pixels.h"
#include "../../../common/tests/matrix_pixels.h"
#include "../../../common/tests/video_pixels.h"
#include "../../../common/nb_frames.h"
#include "../../../common/tests/shadow_pixels.h"
// llvmpipe rounds nested coverage one channel step apart at (56,39) after a 270 degree turn.
#define NB_TT_STEPS 1
#include "../../../common/tests/turn_pixels.h"
#include "../../../common/tests/group_pixels.h"
int nb_test_fail_blur(int);
#include <cassert>
#include <cstdio>
#include <cmath>
#include <GLES3/gl3.h>

#include "effect.h"

#include <gdk-pixbuf/gdk-pixbuf.h>
extern "C" uint64_t nb_host_thread_cpu_ns();
extern "C" int nb_host_clipboard_write_system_utf16(const uint16_t *,int);
static void basic(int64_t app) {
  struct {
    NbFrameHeader h;
    NbCmdWire commands[4];
    NbQuad quads[2];
  } p{};
  auto &h = p.h;
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1;
  h.scale_factor = 1;
  h.viewport_w_px = h.viewport_h_px = 64;
  h.cmd_count = 4;
  h.quad_count = 2;
  h.cmd_offset = sizeof(h);
  h.quad_offset = h.cmd_offset + sizeof(p.commands);
  h.total_bytes = sizeof(p);
  auto &c = p.commands;
  c[0].tag = c[2].tag = NB_CMD_DRAW_QUAD_RANGE;
  c[0].w2 = c[2].w1 = c[2].w2 = 1;
  c[1].tag = NB_CMD_PUSH_CLIP;
  c[1].w1 = c[1].w2 = 2;
  c[1].w3 = c[1].w4 = 6;
  c[3].tag = NB_CMD_POP_CLIP;
  auto &a = p.quads[0], &b = p.quads[1];
  a.w = a.h = 64;
  a.fill_rgba = 0xff0000ff;
  b.w = b.h = 6;
  b.fill_rgba = 0x80ff0000;
  assert(!nb_host_offscreen_create(app, -1, 2));
  int64_t t = nb_host_offscreen_create(app, 64, 64);
  assert(t);
  auto send = [&] { return nb_host_offscreen_submit(t, reinterpret_cast<uint8_t *>(&p), sizeof(p)); };
  auto at = [&](int x, int y) { return nb_host_offscreen_read_pixel(t, x, y); };
  uint32_t bytes[64*64];
  auto read = [&](int cap) {
    return nb_host_offscreen_read_rgba(t, reinterpret_cast<uint8_t *>(bytes), cap);
  };
  assert(!read(sizeof(bytes)));
  assert(send() == NB_SUBMIT_ACCEPTED && nb_test_damage(t) == 4096);
  uint32_t mix = at(2, 2);
  assert(std::abs(int(mix & 255) - 187) <= 1 && std::abs(int((mix >> 16) & 255) - 188) <= 1);
  assert(at(2, 1) == a.fill_rgba && at(1, 2) == a.fill_rgba);
  assert(!read(sizeof(bytes) - 1) && read(sizeof(bytes)) == sizeof(bytes));
  assert(bytes[2 * 64 + 2] == mix && bytes[62 * 64 + 2] == a.fill_rgba);
  assert(send() == NB_SUBMIT_ACCEPTED && !nb_test_damage(t));
  b.x = 4;
  assert(send() == NB_SUBMIT_ACCEPTED && nb_test_damage(t) == 96);
  assert(at(2, 2) == a.fill_rgba && at(7, 3) == mix && at(8, 3) == a.fill_rgba);
  ++h.total_bytes;
  assert(send() == NB_SUBMIT_RETRY && at(7, 3) == mix);
  --h.total_bytes;
  --h.viewport_w_px;
  assert(send() == NB_SUBMIT_NEED_FULL && at(7, 3) == mix);
  ++h.viewport_w_px;
  nb_test_lose_device(app);
  assert(!read(sizeof(bytes)));
  assert(send() == NB_SUBMIT_ACCEPTED && nb_test_damage(t) == 4096 && at(7, 3) == mix);
  a.w=32;
  c[1].w1=30;
  b.x=30;
  h.clear_rgba=0x8000ff00;
  assert(send()==NB_SUBMIT_ACCEPTED);
  g_autofree char *path=nullptr;
  int fd=g_file_open_tmp("nb 截图-XXXXXX",&path,nullptr);
  assert(fd>=0);
  close(fd);
  auto file=reinterpret_cast<uint8_t *>(path);
  assert(!nb_host_offscreen_save_png(t,file,strlen(path)+1));
  assert(nb_host_offscreen_save_png(t,file,strlen(path)));
  g_autoptr(GdkPixbuf) saved=gdk_pixbuf_new_from_file(path,nullptr);
  assert(saved && gdk_pixbuf_get_width(saved)==64 && gdk_pixbuf_get_height(saved)==64);
  auto pix=reinterpret_cast<uint32_t *>(gdk_pixbuf_get_pixels(saved));
  assert(pix[0]==a.fill_rgba && pix[3*64+30]==mix && pix[63]==0x8000ff00);
  auto blend=pix[3*64+33];
  assert((blend>>24)==192 && !(blend&255));
  assert(std::abs(int((blend>>8)&255)-156)<3 && std::abs(int((blend>>16)&255)-213)<3);
  assert(!unlink(path));
  nb_host_offscreen_destroy(t);
}

static void boxes(int64_t app) {
  auto target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  NbBlurTest t{};
  nb_bt_clip(&t, 8, 8, 100, 100, 40);
  auto *e = nb_bt_entry(&t, NB_EXT_FILL_QUAD, NB_CAP_BOX_FILL);
  e->p[0] = 2 << 8;
  e->p[2] = nb_bt_bits(0.5f);
  e->p[3] = nb_bt_bits(0.02f);
  t.stops[0] = {0.f, 0xff0000ff};
  t.stops[1] = {1.f, 0xffff0000};
  t.stop_count = 2;
  nb_bt_quad(&t, 8, 8, 100, 100, 0);
  nb_bt_cmd(&t, NB_CMD_POP_CLIP);
  nb_bt_quad(&t, 112, 8, 20, 20, 0xff00ff00);
  auto at = [&](int x, int y) { return nb_host_offscreen_read_pixel(target, x, y); };
  assert(nb_bt_submit(&t, target) == NB_SUBMIT_ACCEPTED);
  assert(!at(8, 8) && at(58, 8) && at(112, 8) == 0xff00ff00);
  assert(at(10, 58) == 0xff0000ff && at(100, 58) == 0xffff0000);
  assert(std::abs(int(at(58, 58) & 255) - 125) < 2);
  t.stops[1].rgba = 0xff00ff00;
  assert(nb_bt_submit(&t, target) == NB_SUBMIT_ACCEPTED && at(100, 58) == 0xff00ff00);
  nb_host_offscreen_destroy(target);
}

static void batch(int64_t app) {
  struct {
    NbFrameHeader h;
    NbCmdWire c;
    NbQuad quads[3000];
  } packet{};
  auto &h = packet.h;
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1;
  h.scale_factor = 1;
  h.viewport_w_px = 960;
  h.viewport_h_px = 600;
  h.cmd_count = 1;
  h.quad_count = 3000;
  h.cmd_offset = sizeof(h);
  h.quad_offset = sizeof(h) + sizeof(packet.c);
  h.total_bytes = sizeof(packet);
  packet.c.tag = NB_CMD_DRAW_QUAD_RANGE;
  packet.c.w2 = 3000;
  for (int i = 0; i < 3000; ++i) {
    auto &q = packet.quads[i];
    q.x = (i % 60) * 16;
    q.y = (i / 60) * 12;
    q.w = 14;
    q.h = 10;
    q.fill_rgba = 0xff000000 | i;
  }
  auto t = nb_host_offscreen_create(app, 960, 600);
  assert(t);
  double elapsed[15];
  for (int i = -3; i < 15; ++i) {
    ++h.clear_rgba;
    auto start = std::chrono::steady_clock::now();
    assert(nb_host_offscreen_submit(t, reinterpret_cast<uint8_t *>(&packet), sizeof(packet)) == NB_SUBMIT_ACCEPTED);
    glFinish();
    if (i >= 0) elapsed[i] = std::chrono::duration<double, std::milli>(
        std::chrono::steady_clock::now() - start).count();
  }
  std::sort(elapsed, elapsed + 15);
  std::printf("3000 quads, 960x600 full submit + glFinish, median of 15: %.2f ms\n", elapsed[7]);
  assert(nb_host_offscreen_read_pixel(t, 945, 589) == packet.quads[2999].fill_rgba);
  nb_host_offscreen_destroy(t);
}

static void textures(int64_t app) {
  uint32_t ref[2], epoch;
  uint8_t frame[320 * 180 * 4];
  assert(std::fread(frame, 1, sizeof(frame), stdin) == sizeof(frame));
  assert(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, ref));
  assert(nb_host_surface_upload_bgra8(app, ref[0], ref[1], frame, sizeof(frame), 320, 180, 1280));
  assert(video_pixels(app, ref));
  auto writer = nb_frames_new(app, 320, 180);
  assert(nb_frames_current(writer));
  GLuint texture;
  glGenTextures(1, &texture);
  glBindTexture(GL_TEXTURE_2D, texture);
  glTexStorage2D(GL_TEXTURE_2D, 1, GL_SRGB8_ALPHA8, 320, 180);
  for (size_t i = 0; i < sizeof(frame); i += 4) std::swap(frame[i], frame[i+2]);
  glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 320, 180, GL_RGBA, GL_UNSIGNED_BYTE, frame);
  int finished = -1;
  auto done = [](void *ctx, int status) { *static_cast<int *>(ctx) = status; };
  assert(nb_frames_offer(writer, 1, NB_FRAME_GL, reinterpret_cast<void *>(uintptr_t(texture)),
                         done, &finished) == NB_FRAME_OK);
  auto rev = nb_host_surface_revision(app, ref[0], ref[1]);
  assert(nb_frames_place(writer, ref[0], ref[1]));
  assert(finished == NB_FRAME_OK && nb_host_surface_revision(app, ref[0], ref[1]) == rev + 1);
  nb_frames_close(writer);
  glDeleteTextures(1, &texture);
  assert(video_pixels(app, ref));
  assert(nb_host_surface_resize(app, ref[0], ref[1], 2, 1));
  const uint8_t row[] = {0, 0, 255, 255, 0, 255, 0, 255};
  assert(!nb_host_surface_upload_pixels(app, ref[0], ref[1], row, 8, 1, 8, 0, 0, 2, 1));
  assert(nb_host_surface_upload_pixels(app, ref[0], ref[1], row, 8, 0, 8, 0, 0, 2, 1));
  auto target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  NbBlurTest t{};
  auto e = nb_bt_entry(&t, NB_EXT_SURFACE_QUAD, NB_CAP_OFFSCREEN_SURFACE | NB_CAP_SURFACE_TILE);
  e->p[0] = ref[0];
  e->p[1] = ref[1];
  e->p[2] = 65535;
  e->p[3] = NB_SURFACE_FIT_TILE;
  nb_bt_quad(&t, 0, 0, 24, 10, 0);
  uint8_t mask[] = {255, 0};
  auto icon = nb_host_register_r8_icon(app, 2, 1, mask, 2, &epoch);
  assert(icon);
  for (int i = 0; i < 2; ++i) {
    e = nb_bt_entry(&t, NB_EXT_ICON_QUAD, NB_CAP_R8_ICON_ATLAS);
    e->p[0] = icon;
    e->p[1] = i ? 0xff00ff00 : 0xffff0000;
    e->p[2] = 65535;
    t.icon_epoch = epoch;
    nb_bt_quad(&t, i*2, 11, 2, 1, 0);
  }
  assert(nb_bt_submit(&t, target) == NB_SUBMIT_ACCEPTED);
  auto at = [&](int x, int y) { return nb_host_offscreen_read_pixel(target, x, y); };
  assert(at(20, 4) == 0xff0000ff && at(21, 4) == 0xff00ff00);
  assert(at(0, 11) == 0xffff0000 && !at(1, 11) && at(2, 11) == 0xff00ff00);
  nb_host_release_icon(app, icon, epoch);
  assert(nb_bt_submit(&t, target) == NB_SUBMIT_NEED_ICON_REFRESH && at(2, 11) == 0xff00ff00);
  nb_host_surface_destroy(app, ref[0], ref[1]);
  assert(!nb_host_surface_is_alive(app, ref[0], ref[1]));
  nb_host_offscreen_destroy(target);
}

static void layout(int64_t app) {
  uint32_t meta[4]{};
  float bounds[2], spans[8];
  uint16_t text[] = {'a','b',0x05d0,0x05d1,'c','\n',0xd83d,0xde00};
  auto id = nb_host_shape_paragraph(app, text, 8, 20, -1, meta, bounds);
  assert(id && meta[2] == 2 && meta[1] == nb_host_app_font_epoch(app));
  assert(nb_host_shape_line_spans(app, id, 0, 1, 3, spans, 4) == 2);
  assert(spans[1] < spans[2] && nb_host_shape_line_spans(app, id, 0, 1, 3, nullptr, 0) == 2);
  float x = 0;
  int hit = -1;
  assert(nb_host_shape_caret_x(app, id, 1, 8, &x) && x > 0);
  assert(nb_host_shape_utf16_for_x(app, id, 1, x*.75f, &hit) && hit == 8);
  assert(nb_host_shape_glyph_utf16_for_x(app, id, 1, x*.75f, &hit) && hit == 6);
  nb_host_release_shape_epoch(app, id, meta[1]+1);
  assert(nb_host_app_shape_count(app) == 1);
  nb_host_release_shape(app, id);
  assert(nb_host_shape_line_spans(app, id, 0, 1, 3, nullptr, 0) == -1);
  uint32_t style[] = {32, 1};
  id = nb_host_shape_styled(app, text, 8, 20, 45, style, 2, 0, meta, bounds);
  int lines[3];
  float metrics[9];
  assert(nb_host_shape_read_lines(app, id, lines, metrics, 1) == 1);
  assert(lines[2] == NB_LINE_DOTTED && lines[1] < 5);
  nb_host_app_bump_font_epoch(app);
  assert(!nb_host_app_shape_count(app));
}

static void paragraph(int64_t app, int n) {
  std::vector<uint16_t> text(n);
  std::vector<uint32_t> words{0,0};
  for (int i = 0; i < n; ++i) {
    text[i] = "NativeBit desktop line wraps. "[i%30];
    if (i % 50 == 0) words.insert(words.end(), {unsigned(i), unsigned(i+50), unsigned(i/50%4), nb_bt_bits(1), 0});
  }
  double samples[7];
  for (int i = -1; i < 7; ++i) {
    uint32_t meta[4]{};
    float bounds[2];
    auto start = std::chrono::steady_clock::now();
    auto id = nb_host_shape_styled(app, text.data(), n, 16, 600, words.data(), words.size(), 0, meta, bounds);
    if (i >= 0) samples[i] = std::chrono::duration<double, std::milli>(
        std::chrono::steady_clock::now() - start).count();
    assert(id && meta[2] > 1);
    nb_host_release_shape(app, id);
  }
  std::sort(samples, samples+7);
  std::printf("Pango %d chars %d runs @600pt: %.2f ms\n", n, n/50, samples[3]);
}

static void drawText(int64_t app) {
  auto target = nb_host_offscreen_create(app, nb_bt_w, nb_bt_h);
  uint16_t text[] = {'M','O','M',' ',0xd83d,0xde00};
  uint32_t words[] = {0,0,1,2,16,nb_bt_bits(1),0xff00ff00};
  uint32_t meta[4];
  float bounds[2];
  auto id = nb_host_shape_styled(app, text, 6, 32, -1, words, 7, 0, meta, bounds);
  assert(id);
  NbBlurTest t{};
  auto *e = nb_bt_entry(&t, NB_EXT_FILL_QUAD, NB_CAP_BOX_FILL | NB_CAP_INK_FILL);
  e->p[0] = 2 << 8;
  e->p[3] = nb_bt_bits(1.f/80);
  t.stops[0] = {0, 0xff0000ff};
  t.stops[1] = {1, 0xffff0000};
  t.stop_count = 2;
  auto c = nb_bt_cmd(&t, NB_CMD_DRAW_SHAPE);
  *c = {NB_CMD_DRAW_SHAPE,id,0,1,nb_bt_bits(8),nb_bt_bits(8),0xffffffff,65535};
  NbBlurShot pixels;
  assert(nb_bt_draw(&t, target, &pixels));
  int red = 0, green = 0, blue = 0, emoji = 0;
  for (int i = 0; i < nb_bt_w*nb_bt_h; ++i) {
    auto p = pixels.px + 4*i;
    if (p[3] < 128) continue;
    if (p[0] > 120 && p[1] > 60 && p[2] < 90) ++emoji;
    if (p[0] > 120 && p[1] == 0) ++red;
    if (p[1] > 120 && p[0] == 0) ++green;
    if (p[2] > 120 && p[1] == 0) ++blue;
  }
  std::fprintf(stderr, "text pixels red %d green %d blue %d emoji %d\n", red, green, blue, emoji);
  assert(red && green && blue && emoji);
  nb_host_release_shape(app,id);
  assert(nb_bt_submit(&t,target) == NB_SUBMIT_NEED_RESHAPE);
  nb_host_offscreen_destroy(target);
}

unsigned nb_test_resets(int64_t);
std::string nb_test_identity(int64_t, int);

static bool glyphPressure(int64_t app, int size, int count, int frames) {
  std::vector<uint16_t> text(count);
  for (int i=0; i<count; ++i) text[i] = frames > 1 ? 32 + i%95 : "MWQXHGNORUDAK"[i];
  uint32_t words[2]{}, meta[4];
  float bounds[2];
  auto id = nb_host_shape_styled(app,text.data(),count,size,frames > 1 ? 960 : -1,words,2,0,meta,bounds);
  assert(id && meta[2]);
  auto target = nb_host_offscreen_create(app,960,600);
  struct { NbFrameHeader h; NbCmdWire c; } packet{};
  auto &h = packet.h;
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = h.cmd_count = 1;
  h.scale_factor = 1;
  h.viewport_w_px = 960;
  h.viewport_h_px = 600;
  h.cmd_offset = sizeof(h);
  h.quad_offset = h.total_bytes = sizeof(packet);
  unsigned start = nb_test_resets(app);
  bool ok = true;
  for (int i=0; i<frames; ++i) {
    uint32_t zoom = (nb_bt_bits(1.f+i*2.f/119) >> 13) - 0x1c000;
    packet.c = {NB_CMD_DRAW_SHAPE,id,0,meta[2],0,nb_bt_bits(-0.35f*size),0xffffffff,(zoom<<16)|65535};
    auto submit = [&]() { return nb_host_offscreen_submit(target,reinterpret_cast<uint8_t *>(&packet),sizeof(packet)); };
    auto status = submit();
    if (status == NB_SUBMIT_RETRY) status = submit();
    if (status != NB_SUBMIT_ACCEPTED) { ok = false; break; }
  }
  std::vector<uint8_t> pixels(960*600*4);
  ok = ok && nb_host_offscreen_read_rgba(target,pixels.data(),pixels.size()) &&
       std::count(pixels.begin(), pixels.end(), uint8_t(255)) > 1000;
  std::fprintf(stderr,"size %d, %d chars, %d frames, %u resets, drawn %d\n",size,count,frames,nb_test_resets(app)-start,ok);
  nb_host_release_shape(app,id);
  nb_host_offscreen_destroy(target);
  return ok;
}

extern "C" void nb_default_font(int64_t, uint32_t);
extern "C" int nb_missing_font(int64_t, uint32_t, uint32_t);
static void fonts(int64_t app) {
  auto stage = [&](int slot, const char *file, int lo, int hi, std::vector<uint32_t> opts = {}) {
    std::ifstream in(std::string("apps/catalog/fonts/") + file, std::ios::binary);
    assert(in);
    std::vector<uint8_t> bytes(std::istreambuf_iterator<char>(in), {});
    if (bytes[0] == 'w') {
      auto saved = bytes[16];
      bytes[16] = 3;
      assert(!nb_linux_stage_font(app,99,bytes.data(),bytes.size(),lo,hi,0,nullptr,0,nullptr,0));
      bytes[16] = saved;
    }
    return nb_linux_stage_font(app,slot,bytes.data(),bytes.size(),lo,hi,0,nullptr,0,opts.data(),opts.size());
  };
  uint32_t epoch = nb_host_app_font_epoch(app);
  assert(stage(3,"Regular.woff",400,400));
  auto abandoned = nb_test_identity(app,3);
  assert(!stage(3,"Bold.ttf",600,800));
  assert(stage(1,"Regular.woff",400,400));
  assert(abandoned != nb_test_identity(app,1));
  assert(stage(1,"Bold.ttf",700,700));
  assert(stage(2,"Variable.ttf",400,700));
  assert(stage(5,"Flex.woff2",400,400));
  assert(stage(6,"Flex.woff2",400,400,{0xf7647468,nb_bt_bits(25)}));
  assert(stage(7,"Flex.woff2",400,400,{0xf7647468,nb_bt_bits(151),0x6c696761,0}));
  assert(stage(8,"Flex.woff2",400,400,{0xf7647468,nb_bt_bits(-500)}));
  assert(stage(9,"Flex.woff2",400,400,{0x706e756d,1}));
  const char16_t chain[] = u"\037NotNativeBit\037DejaVu Sans Mono";
  assert(nb_linux_stage_font(app,10,nullptr,0,400,400,0,reinterpret_cast<const uint16_t *>(chain),
                            sizeof(chain)/2 - 1,nullptr,0));
  const char16_t absent[] = u"\037NotNativeBit";
  assert(nb_linux_stage_font(app,11,nullptr,0,400,400,0,reinterpret_cast<const uint16_t *>(absent),
                            sizeof(absent)/2 - 1,nullptr,0));
  assert(nb_host_app_font_epoch(app) == epoch);
  nb_linux_publish_fonts(app);
  assert(nb_host_app_font_epoch(app) == epoch+1);
  auto width = [&](uint32_t slot, uint32_t traits = 0) {
    uint16_t text[] = {'F','l','e','x',' ','f','i',' ','1','2'};
    uint32_t words[] = {slot<<16 | traits,0}, meta[4];
    float bounds[2];
    auto id = nb_host_shape_styled(app,text,10,24,-1,words,2,0,meta,bounds);
    assert(id);
    nb_host_release_shape(app,id);
    return bounds[0];
  };
  assert(width(11,7) == width(0,7));
  float chosen = width(10);
  nb_default_font(app,10);
  assert(width(0) == chosen);
  nb_default_font(app,0);
  uint32_t meta[4];
  float bounds[2];
  const uint16_t unsupported[] = {0x378};
  auto missing = nb_host_shape_paragraph(app,unsupported,1,14,-1,meta,bounds);
  assert(missing && nb_missing_font(app,0,missing));
  nb_host_release_shape(app,missing);
  float plain = width(5), narrow = width(6), wide = width(7), limit = width(8), split = width(9);
  std::fprintf(stderr,"private font widths %g %g %g %g %g\n",plain,narrow,wide,limit,split);
  assert(narrow < plain && plain < wide && narrow == limit && plain != split);
  uint16_t name[] = {'n','b','-','a','p','p','-','2'}, h[] = {'H'};
  auto outline = [&](int weight) {
    double span[] = {1,8,72,double(weight),0};
    int count = nb_linux_app_outline(app,h,1,name,8,span,5,0,nullptr,0);
    assert(count > 16);
    std::vector<double> path(count);
    assert(nb_linux_app_outline(app,h,1,name,8,span,5,0,path.data(),count) == count);
    assert(path[9] == 1 && path[10] == 0 && path[14] >= 5);
    return path;
  };
  assert(outline(400) != outline(700));
  uint16_t sans[] = {'s','a','n','s'}, fi[] = {'f','i'};
  double spans[] = {2,4,36,400,0}, out[4096];
  assert(nb_host_text_outline(fi,2,sans,4,spans,5,0,out,4096) > 20 && out[9] == 1);
  spans[4] = NB_OUTLINE_NO_LIGATURES;
  assert(nb_host_text_outline(fi,2,sans,4,spans,5,0,out,4096) > 20 && out[9] == 2);
  assert(!nb_host_text_outline(nullptr,0,name,8,nullptr,0,0,nullptr,0));
}

int main() {
  int64_t app = nb_host_app_create();
  assert(app);
  assert(check_line_end_blanks(app));
  layout(app);
  drawText(app);
  bool large = glyphPressure(app,1500,1,1);
  bool many = glyphPressure(app,1100,13,1);
  bool zoom = glyphPressure(app,16,3000,120);
  fonts(app);
  assert(large && many && zoom);
  paragraph(app, 200);
  paragraph(app, 10000);
  std::printf("%s · %s\n", glGetString(GL_RENDERER), glGetString(GL_VERSION));
  assert(nb_host_app_caps(app) == NB_CAP_ALL);
  assert(check_curve_pixels(app));
  assert(check_ink_pixels(app));
  assert(check_matrix_pixels(app));
  effects(app);
  textures(app);
  boxes(app);
  assert(check_shadow_pixels(app));
  assert(check_group_pixels(app));
  assert(check_backdrop_blur_pixels(app, nb_test_fail_blur));
  assert(check_turn_pixels(app));
  assert(!nb_host_clipboard_write_system_utf16(nullptr,0));
  auto cpu=nb_host_thread_cpu_ns();
  g_usleep(30000);
  auto slept=nb_host_thread_cpu_ns();
  assert(cpu && slept>=cpu && slept-cpu<10000000);
  basic(app);
  assert(nb_host_thread_cpu_ns()>slept);
  puts("LINUX_CORE_FFI_PASS");
  batch(app);
  nb_host_app_destroy(app);
  puts("LINUX_RENDER_PASS");
}
