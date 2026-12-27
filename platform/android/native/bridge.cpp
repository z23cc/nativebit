#include "nb_host_core.h"
#include "nb_packet.h"
#include "ui_frame.h"
#include <android/log.h>
#include <jni.h>
#include <ctime>
#include <algorithm>

extern "C" {
void moonbit_init();
uint16_t *moonbit_make_string_raw(int32_t);
void moonbit_decref(void *);
int32_t nb_ui_edit(int32_t, uint32_t, uint16_t *, int32_t, int32_t, int32_t, int32_t,
                   int32_t, int32_t);
int32_t nb_ui_create(int32_t);
int32_t nb_ui_view(int32_t, int32_t, int32_t, float, int32_t, int32_t, int32_t, int32_t, uint32_t);
int32_t nb_ui_event(int32_t, int32_t);
int32_t nb_ui_ax_action(int32_t, uint32_t, uint64_t, int32_t, uint16_t *, int32_t, int32_t);
int32_t nb_ui_scroll(int32_t, float);
int32_t nb_ui_touch(int32_t, int32_t, uint32_t, uint64_t, float, float, float, float);
int32_t nb_ui_step(int32_t, uint32_t, uint64_t);
int32_t nb_ui_wait(int32_t);
int32_t nb_ui_close(int32_t);
}

namespace {
struct Call {
  JNIEnv *env;
  jobject owner, text;
  jint id, epoch;
  bool fault{};
  jmethodID present{}, model{}, shape{}, raster{}, release{}, caret{}, hit{}, spans{};
  jfloatArray lines{};
  uint32_t shapeId{};
  const nb::UiFrame *frame{};

  bool ok() {
    if (env->ExceptionCheck()) {
      env->ExceptionClear();
      __android_log_print(ANDROID_LOG_ERROR, "NativeBitUi", "Android callback failed");
      fault = true;
    }
    return !fault;
  }

  bool bind() {
    auto runtime = env->GetObjectClass(owner);
    if (!ok()) return false;
    present = env->GetMethodID(runtime, "present", "()I");
    if (!ok()) return false;
    model = env->GetMethodID(runtime, "model", "(ILjava/lang/String;IIIIIFFF)V");
    if (!ok()) return false;
    auto cls = env->GetObjectClass(text);
    if (!ok()) return false;
    auto method = [&](const char *name, const char *signature) {
      return ok() ? env->GetMethodID(cls, name, signature) : nullptr;
    };
    shape = method("shape", "(Ljava/lang/String;FF[I)[F");
    raster = method("raster", "(IIF)[I");
    release = method("release", "(II)V");
    caret = method("caret", "(III)F");
    hit = method("hit", "(IIFZ)I");
    spans = method("spans", "(IIII)[F");
    return ok() && present && shape && raster && release && caret && hit && spans;
  }
};

// All JNI references and the packet belong to one synchronous worker call.
thread_local Call *active;
bool live(int64_t id) { return active && active->id == id && !active->fault; }

struct Locals {
  JNIEnv *env;
  bool pushed;
  explicit Locals(Call &c) : env(c.env), pushed(env->PushLocalFrame(8) == 0) { c.ok(); }
  ~Locals() { if (pushed) env->PopLocalFrame(nullptr); }
};

int hitTest(int64_t id, uint32_t sid, int line, float x, int *out, bool glyph) {
  if (!live(id)) return 0;
  Call &c = *active;
  *out = c.env->CallIntMethod(c.text, c.hit, jint(sid), line, x, glyph);
  return c.ok() && *out >= 0;
}

nb::Rect intersect(nb::Rect r, const NbCmdWire &cmd) {
  int64_t x = int32_t(cmd.w1), y = int32_t(cmd.w2);
  int l = std::clamp<int64_t>(x, r.x, r.x + r.w);
  int t = std::clamp<int64_t>(y, r.y, r.y + r.h);
  int right = std::clamp<int64_t>(x + int32_t(cmd.w3), l, r.x + r.w);
  int bottom = std::clamp<int64_t>(y + int32_t(cmd.w4), t, r.y + r.h);
  return {l, t, right - l, bottom - t};
}

bool addLine(Call &c, nb::UiFrame &frame, nb::Rect clip, const NbCmdWire &cmd, int line, float scale) {
  Locals locals(c);
  if (!locals.pushed) return false;
  auto env = c.env;
  auto pixels = static_cast<jintArray>(env->CallObjectMethod(c.text, c.raster, jint(cmd.w1), line, scale));
  if (!c.ok() || !pixels || env->GetArrayLength(pixels) < 5) return false;
  jint h[5];
  env->GetIntArrayRegion(pixels, 0, 5, h);
  if (!c.ok() || h[2] < 0 || h[3] < 0 || (h[4] != 0 && h[4] != 1)) return false;
  const int64_t count = int64_t(h[2]) * h[3], mask = (count + 3) / 4;
  const int64_t words = mask + count * h[4];
  if (words + 5 != env->GetArrayLength(pixels) || frame.atlas.size() + words > 16u * 1024 * 1024)
    return false;
  if (!count) return true;
  nb::Draw draw{{},clip};
  auto &d = draw.data;
  d.quad.x = std::round(nb_packet::read_wire<float>(&cmd.w4)) + h[0];
  d.quad.y = std::round(nb_packet::read_wire<float>(&cmd.w5)) + h[1];
  d.quad.w = h[2];
  d.quad.h = h[3];
  d.quad.fill_rgba = cmd.w6;
  d.kind = 1 + h[4];
  d.opacity = float(cmd.w7 & 65535) / 65535;
  d.mask = frame.atlas.size();
  d.color = d.mask + mask;
  frame.atlas.resize(d.mask + words);
  env->GetIntArrayRegion(pixels, 5, words, reinterpret_cast<jint *>(frame.atlas.data() + d.mask));
  if (!c.ok()) return false;
  frame.draws.push_back(draw);
  return true;
}

bool decode(Call &c, const nb_packet::Packet &packet, nb::UiFrame &frame) {
  frame.header = packet.header;
  frame.atlas.push_back(0); // A descriptor must have a nonempty range even on a quad-only frame.
  nb::Rect stack[nb_packet::kMaxClipDepth + 1] = {
    {0, 0, int(packet.header.viewport_w_px), int(packet.header.viewport_h_px)}
  };
  unsigned depth = 0;
  for (uint32_t i = 0; i < packet.header.cmd_count; ++i) {
    const auto cmd = nb_packet::record<NbCmdWire>(packet.commands, i);
    auto clip = stack[depth];
    if (cmd.tag == NB_CMD_PUSH_CLIP) stack[++depth] = intersect(clip, cmd);
    else if (cmd.tag == NB_CMD_POP_CLIP) --depth;
    else if (!clip.w || !clip.h) continue;
    else if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
      for (uint32_t j = 0; j < cmd.w2; ++j) {
        auto q = nb_packet::record<NbQuad>(packet.quads, cmd.w1 + j);
        if (q.w > 0 && q.h > 0) frame.draws.push_back({{q},clip});
      }
    } else if (cmd.tag == NB_CMD_DRAW_SHAPE) {
      float zoom;
      if (!nb_wire_shape_zoom(cmd.w7, &zoom) || uint64_t(cmd.w2) + cmd.w3 > 8192) return false;
      for (uint32_t j = 0; j < cmd.w3; ++j)
        if (!addLine(c, frame, clip, cmd, cmd.w2 + j, packet.header.scale_factor * zoom)) return false;
    } else return false;
  }
  return true;
}
} // namespace

const nb::UiFrame *nb::submittedFrame() { return active ? active->frame : nullptr; }

extern "C" uint64_t nb_ui_now() {
  timespec t{};
  clock_gettime(CLOCK_MONOTONIC, &t);
  return uint64_t(t.tv_sec) * 1000000000 + t.tv_nsec;
}

extern "C" int32_t nb_ui_submit(const uint8_t *base, int len, const uint8_t *extra, int extraLen,
                                uint32_t caps, uint32_t metrics) {
  Call &c = *active;
  nb_packet::Packet packet{};
  if (c.fault || caps || metrics != uint32_t(c.epoch) ||
      nb_packet::validate(base, len, extra, extraLen, packet) != NB_SUBMIT_ACCEPTED ||
      packet.sidecar.entry_count || packet.sidecar.required_caps || packet.sidecar.flags) {
    __android_log_print(ANDROID_LOG_ERROR, "NativeBitUi", "Rejected packet caps=%u metrics=%u epoch=%d",
                        caps, metrics, c.epoch);
    return NB_SUBMIT_UNSUPPORTED_FEATURE;
  }
  try {
    nb::UiFrame frame;
    if (!decode(c, packet, frame)) return NB_SUBMIT_UNSUPPORTED_FEATURE;
    c.frame = &frame;
    int status = c.env->CallIntMethod(c.owner, c.present);
    c.frame = nullptr;
    return c.ok() ? status : NB_SUBMIT_UNSUPPORTED_FEATURE;
  } catch (const std::bad_alloc &) {
    c.fault = true;
    return NB_SUBMIT_UNSUPPORTED_FEATURE;
  }
}

uint32_t nb_host_app_font_epoch(int64_t id) { return live(id) ? active->epoch : 0; }

uint32_t nb_host_shape_styled(int64_t id, const uint16_t *text, int n, float size, float width,
                              const uint32_t *words, int count, uint32_t, uint32_t *meta, float *bounds) {
  std::fill_n(meta, 4, 0u);
  std::fill_n(bounds, 2, 0.f);
  if (!live(id)) return 0;
  auto &c = *active;
  auto env = c.env;
  if (c.lines) env->DeleteLocalRef(c.lines);
  c.lines = nullptr;
  c.shapeId = 0;
  auto string = env->NewString(text, n);
  if (!c.ok()) return 0;
  auto style = env->NewIntArray(count);
  if (!c.ok()) return 0;
  if (count) env->SetIntArrayRegion(style, 0, count, reinterpret_cast<const jint *>(words));
  if (!c.ok()) return 0;
  c.lines = static_cast<jfloatArray>(env->CallObjectMethod(c.text, c.shape, string, size, width, style));
  if (!c.ok()) return 0;
  env->DeleteLocalRef(style);
  env->DeleteLocalRef(string);
  if (!c.lines || env->GetArrayLength(c.lines) < 5) { c.fault = true; return 0; }
  float h[5];
  env->GetFloatArrayRegion(c.lines, 0, 5, h);
  if (!c.ok() || h[0] <= 0 || h[1] != c.epoch || h[4] < 0 ||
      5 + h[4] * 12 != env->GetArrayLength(c.lines)) { c.fault = true; return 0; }
  meta[0] = c.shapeId = uint32_t(h[0]);
  meta[1] = c.epoch;
  meta[2] = uint32_t(h[4]);
  bounds[0] = h[2];
  bounds[1] = h[3];
  return c.shapeId;
}

uint32_t nb_host_shape_paragraph(int64_t id, const uint16_t *text, int n, float size, float width,
                                 uint32_t *meta, float *bounds) {
  return nb_host_shape_styled(id, text, n, size, width, nullptr, 0, 0, meta, bounds);
}

// TextShaper reads the metrics immediately after each successful shape.
int32_t nb_host_shape_read_lines(int64_t id, uint32_t sid, int *ints, float *floats, int capacity) {
  if (!live(id) || !sid || active->shapeId != sid) return -1;
  auto &c = *active;
  int count = std::min(capacity, (c.env->GetArrayLength(c.lines) - 5) / 12);
  for (int i = 0; i < count; ++i) {
    float line[12];
    c.env->GetFloatArrayRegion(c.lines, 5 + i * 12, 12, line);
    if (!c.ok()) return -1;
    for (int j = 0; j < 3; ++j) ints[3*i+j] = int(line[j]);
    std::copy_n(line + 3, 9, floats + 9*i);
  }
  return count;
}

void nb_host_release_shape_epoch(int64_t id, uint32_t sid, uint32_t epoch) {
  if (!live(id)) return;
  auto &c = *active;
  c.env->CallVoidMethod(c.text, c.release, jint(sid), jint(epoch));
  c.ok();
}

int32_t nb_host_shape_caret_x(int64_t id, uint32_t sid, int line, int offset, float *out) {
  if (!live(id)) return 0;
  auto &c = *active;
  *out = c.env->CallFloatMethod(c.text, c.caret, jint(sid), line, offset);
  return c.ok() && std::isfinite(*out);
}

int32_t nb_host_shape_utf16_for_x(int64_t id, uint32_t sid, int line, float x, int *out) {
  return hitTest(id, sid, line, x, out, false);
}

int32_t nb_host_shape_glyph_utf16_for_x(int64_t id, uint32_t sid, int line, float x, int *out) {
  return hitTest(id, sid, line, x, out, true);
}

int32_t nb_host_shape_line_spans(int64_t id, uint32_t sid, int line, int start, int end,
                                 float *out, int capacity) {
  if (!live(id)) return -1;
  auto &c = *active;
  Locals locals(c);
  if (!locals.pushed) return -1;
  auto spans = static_cast<jfloatArray>(c.env->CallObjectMethod(c.text, c.spans, jint(sid), line, start, end));
  if (!c.ok() || !spans) return -1;
  int pairs = c.env->GetArrayLength(spans) / 2;
  if (capacity > 0) c.env->GetFloatArrayRegion(spans, 0, 2 * std::min(pairs, capacity), out);
  return c.ok() ? pairs : -1;
}

extern "C" void nb_ui_model(uint32_t session, const uint16_t *value, int length,
                            int start, int end, int from, int to, int show,
                            float x, float y, float height) {
  if (!active || active->fault) return;
  auto &c = *active;
  jstring text = c.env->NewString(value, length);
  if (!c.ok()) return;
  c.env->CallVoidMethod(c.owner, c.model, jint(session), text, start, end, from, to, show, x, y, height);
  c.ok();
  c.env->DeleteLocalRef(text);
}

extern "C" JNIEXPORT jint JNICALL Java_dev_nativebit_android_UiRuntime_applyEdit(
    JNIEnv *env, jobject owner, jobject text, jint id, jint epoch, jint session,
    jstring value, jint start, jint end, jint from, jint to, jint replaceStart, jint replaceEnd) {
  Call call{env, owner, text, id, epoch};
  if (active || !call.bind()) return 6;
  jsize length = env->GetStringLength(value);
  if (!call.ok()) return 6;
  auto chars = env->GetStringChars(value, nullptr);
  if (!call.ok() || !chars) return 6;
  auto copy = moonbit_make_string_raw(length);
  std::copy_n(chars, length, copy);
  env->ReleaseStringChars(value, chars);
  active = &call;
  int result = nb_ui_edit(id, uint32_t(session), copy, start, end, from, to, replaceStart, replaceEnd);
  // The generated export borrows its string on both success and refusal.
  moonbit_decref(copy);
  active = nullptr;
  return call.fault ? 6 : result;
}

// Accessibility publication has its own retry policy. A refused tree must
// not turn an already presented frame into a failed render.
extern "C" int32_t nb_ui_publish_ax(const uint8_t *data, int32_t size, uint32_t rev, float y, float limit) {
  if (!active || active->fault || !data || size < 32 || size > 16777216) return 0;
  auto env = active->env;
  auto runtime = env->GetObjectClass(active->owner);
  auto method = runtime ? env->GetMethodID(runtime, "publishAx", "([BIFF)Z") : nullptr;
  auto bytes = method ? env->NewByteArray(size) : nullptr;
  if (bytes) {
    env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<const jbyte *>(data));
    if (!env->ExceptionCheck()) {
      auto ok = env->CallBooleanMethod(active->owner, method, bytes, jint(rev), y, limit);
      if (!env->ExceptionCheck()) return ok == JNI_TRUE;
    }
  }
  if (env->ExceptionCheck()) env->ExceptionClear();
  __android_log_print(ANDROID_LOG_WARN, "NativeBitUi", "AX snapshot refused");
  return 0;
}

extern "C" JNIEXPORT jint JNICALL Java_dev_nativebit_android_UiRuntime_action(
    JNIEnv *env, jobject owner, jobject text, jint id, jint epoch, jint revision,
    jlong packed, jint kind, jstring value, jint start, jint end) {
  Call call{env, owner, text, id, epoch};
  if (active || !value || !call.bind()) return 6;
  jsize length = env->GetStringLength(value);
  if (!call.ok() || length > 32768) return 6;
  auto copy = moonbit_make_string_raw(length);
  if (length) env->GetStringRegion(value, 0, length, copy);
  if (!call.ok()) {
    moonbit_decref(copy);
    return 6;
  }
  active = &call;
  int result = nb_ui_ax_action(id, uint32_t(revision), uint64_t(packed), kind, copy, start, end);
  moonbit_decref(copy);
  active = nullptr;
  return call.fault ? 6 : result;
}

extern "C" JNIEXPORT jint JNICALL Java_dev_nativebit_android_UiRuntime_input(
    JNIEnv *env, jobject owner, jobject text, jint id, jint epoch, jint kind, jint seq,
    jlong ns, jfloat x, jfloat y, jfloat dx, jfloat dy) {
  Call call{env, owner, text, id, epoch};
  if (active || !call.bind()) return 6;
  active = &call;
  int result = nb_ui_touch(id, kind, uint32_t(seq), uint64_t(ns), x, y, dx, dy);
  active = nullptr;
  return call.fault ? 6 : result;
}

extern "C" JNIEXPORT jlong JNICALL Java_dev_nativebit_android_UiRuntime_invoke(
    JNIEnv *env, jobject owner, jobject text, jint id, jint op, jlong generation, jlong nanos,
    jintArray viewport, jfloat value, jint epoch) {
  Call call{env, owner, text, id, epoch};
  if (active || !call.bind()) return 6;
  active = &call;
  static bool initialized = false; // The process owns a single HandlerThread.
  if (!initialized) { moonbit_init(); initialized = true; }
  int status = 6, wait = 0;
  if (op == 0) status = nb_ui_create(id);
  else if ((op >= 1 && op <= 5) || op == 10 || op == 11) status = nb_ui_event(id, op);
  else if (op == 6 && viewport && env->GetArrayLength(viewport) == 6) {
    jint v[6];
    env->GetIntArrayRegion(viewport, 0, 6, v);
    if (call.ok()) status = nb_ui_view(id, v[0], v[1], value, v[2], v[3], v[4], v[5], epoch);
  } else if (op == 7) {
    status = nb_ui_step(id, uint32_t(generation), nanos);
    wait = nb_ui_wait(id);
  } else if (op == 8) status = nb_ui_close(id);
  else if (op == 9) status = nb_ui_scroll(id, value);
  active = nullptr;
  return call.fault ? 6 : jlong((uint64_t(uint32_t(wait)) << 32) | uint32_t(status));
}
