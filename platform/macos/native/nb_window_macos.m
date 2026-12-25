#import "nb_internal.h"
@import Carbon;
#import <IOKit/hidsystem/IOLLEvent.h>
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// Binary event ring encoders strictly matching packages/nativebit/engine/events.mbt (Little-Endian, 4B aligned).
#define NB_WAKE_EVENT_SUBTYPE ((short)0x4E42)

// Main-thread process-wide re-entrancy guard preventing any AppContext from re-entering
// NSApp event pumping while a live-resize tick callback is executing.
static BOOL g_nb_in_live_resize_tick = NO;

// Single process-wide foreground AppKit coordinator owner (offscreen-only contexts never claim it).
static __weak NbAppContext *g_nb_foreground_app = nil;

#define NB_MAX_HOST_COMMANDS 1024U
// The file inbox accepts at most 8 paths; one extra marks an oversized drop.
#define NB_FILE_DROP_MAX_PATHS 9U

@interface NbEventGroup : NSObject
@property(nonatomic, assign) uint64_t handle;
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint32_t imeSessionId;
@property(nonatomic, assign) uint64_t imeEditSeq;
@property(nonatomic, assign) uint64_t barrierSerial;
@property(nonatomic, assign) BOOL isStalePurgeableIme;
@property(nonatomic, strong) NSMutableData *wireBytes;
@end

@implementation NbEventGroup
@end

@interface NbHostCommandRecord : NSObject
@property(nonatomic, assign) uint64_t handle;
@property(nonatomic, assign) uint32_t kind;
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint64_t u64Arg0;
@property(nonatomic, assign) uint32_t u32Arg0;
@property(nonatomic, assign) float xPt;
@property(nonatomic, assign) float yPt;
@property(nonatomic, assign) uint32_t status;
@property(nonatomic, copy) NSArray<NSString *> *strings;
@end

@implementation NbHostCommandRecord
@end

static void nb_post_wake_if_blocking(NbAppContext *app) {
  if (app == nil) return;
  BOOL shouldPost = NO;
  os_unfair_lock_lock(&app->_lock);
  if (app.pumpBlocking) {
    app.pumpBlocking = NO;
    shouldPost = YES;
  }
  os_unfair_lock_unlock(&app->_lock);
  if (shouldPost) {
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                       location:NSZeroPoint
                                  modifierFlags:0
                                      timestamp:0
                                   windowNumber:0
                                        context:nil
                                        subtype:NB_WAKE_EVENT_SUBTYPE
                                          data1:0
                                          data2:0];
    if (wake != nil) {
      [NSApp postEvent:wake atStart:NO];
    }
  }
}

void nb_apple_notify_surface_changed(NbAppContext *app) {
  if (app == nil) return;
  os_unfair_lock_lock(&app->_lock);
  app.pendingSurfaceSerial += 1ULL;
  os_unfair_lock_unlock(&app->_lock);
  nb_post_wake_if_blocking(app);
}

static void nb_append_u16_le(NSMutableData *buf, uint16_t v) {
  uint8_t b[2] = {(uint8_t)(v & 0xFFU), (uint8_t)((v >> 8) & 0xFFU)};
  [buf appendBytes:b length:2];
}

static void nb_append_u32_le(NSMutableData *buf, uint32_t v) {
  uint8_t b[4] = {
      (uint8_t)(v & 0xFFU),
      (uint8_t)((v >> 8) & 0xFFU),
      (uint8_t)((v >> 16) & 0xFFU),
      (uint8_t)((v >> 24) & 0xFFU),
  };
  [buf appendBytes:b length:4];
}

static void nb_append_u64_le(NSMutableData *buf, uint64_t v) {
  nb_append_u32_le(buf, (uint32_t)(v & 0xFFFFFFFFULL));
  nb_append_u32_le(buf, (uint32_t)((v >> 32) & 0xFFFFFFFFULL));
}

static void nb_append_f32_le(NSMutableData *buf, float f) {
  uint32_t bits = 0;
  if (!isfinite(f)) {
    f = 0.0f;
  }
  memcpy(&bits, &f, sizeof(uint32_t));
  nb_append_u32_le(buf, bits);
}

static void nb_wire_append_header(
    NSMutableData *buf, uint16_t kind, uint16_t byte_len, uint32_t win_id, uint64_t now_ns) {
  nb_append_u16_le(buf, kind);
  nb_append_u16_le(buf, byte_len);
  nb_append_u32_le(buf, win_id);
  nb_append_u64_le(buf, now_ns);
}

static void nb_recompute_barrier_from_outstanding(NbAppContext *app) {
  if (app == nil) return;
  uint64_t maxLive = 0ULL;
  uint32_t maxWin = 0U;
  for (NSNumber *serialNum in app.outstandingBarriers) {
    uint64_t s = serialNum.unsignedLongLongValue;
    if (s > maxLive) {
      maxLive = s;
      maxWin = app.outstandingBarriers[serialNum].unsignedIntValue;
    }
  }
  app.barrierPendingSerial = maxLive;
  app.barrierWindowId = maxWin;
}

static uint64_t nb_arm_barrier(NbAppContext *app, uint32_t win_id) {
  if (app == nil) return 0ULL;
  app.dispatchSerial += 1ULL;
  if (app.dispatchSerial == 0ULL) {
    app.dispatchSerial = 1ULL;
  }
  uint64_t serial = app.dispatchSerial;
  if (app.outstandingBarriers == nil) {
    app.outstandingBarriers = [NSMutableDictionary dictionary];
  }
  app.outstandingBarriers[@(serial)] = @(win_id);
  nb_recompute_barrier_from_outstanding(app);
  return serial;
}

static uint64_t nb_ledger_push_event_group(
    NbAppContext *app,
    uint32_t win_id,
    uint32_t ime_session_id,
    uint64_t ime_edit_seq,
    BOOL is_stale_purgeable_ime,
    BOOL is_barrier,
    NSMutableData *wire_bytes) {
  if (app == nil || wire_bytes == nil || wire_bytes.length == 0U) {
    return 0ULL;
  }
  uint64_t handle = app.nextGroupHandle;
  if (handle == 0ULL) handle = 1ULL;
  app.nextGroupHandle = handle + 1ULL;

  uint64_t barrier_serial = is_barrier ? nb_arm_barrier(app, win_id) : 0ULL;

  NbEventGroup *grp = [[NbEventGroup alloc] init];
  grp.handle = handle;
  grp.windowId = win_id;
  grp.imeSessionId = ime_session_id;
  grp.imeEditSeq = ime_edit_seq;
  grp.barrierSerial = barrier_serial;
  grp.isStalePurgeableIme = is_stale_purgeable_ime;
  grp.wireBytes = wire_bytes;
  app.eventGroups[@(handle)] = grp;

  NbDispatchEntry entry;
  entry.barrier_serial = barrier_serial;
  entry.channel = NB_DISPATCH_CHAN_EVENT_RING;
  entry.window_id = win_id;
  entry.payload_handle = handle;
  [app.dispatchLedger appendBytes:&entry length:sizeof(entry)];
  nb_post_wake_if_blocking(app);
  return handle;
}

static uint64_t nb_ledger_push_host_command_ex(
    NbAppContext *app,
    uint32_t kind,
    uint32_t win_id,
    uint64_t u64_arg0,
    uint32_t u32_arg0,
    float x_pt,
    float y_pt,
    uint32_t status,
    NSArray<NSString *> *strings,
    BOOL is_barrier,
    BOOL consume_dialog_reservation) {
  if (app == nil) {
    return 0ULL;
  }
  if (consume_dialog_reservation) {
    if (app.reservedDialogSlots > 0U) {
      app.reservedDialogSlots -= 1U;
    }
    if (app.hostCommands.count >= NB_MAX_HOST_COMMANDS) {
      return 0ULL;
    }
  } else {
    // Reserve capacity BEFORE arming any barrier so a full queue fails cleanly without locking OS pump,
    // and never encroach on slots pre-reserved for active Pending dialogs.
    if (app.hostCommands.count + app.reservedDialogSlots >= NB_MAX_HOST_COMMANDS) {
      return 0ULL;
    }
  }
  uint64_t handle = app.nextHostCmdHandle;
  if (handle == 0ULL) handle = 1ULL;
  app.nextHostCmdHandle = handle + 1ULL;

  NbHostCommandRecord *rec = [[NbHostCommandRecord alloc] init];
  rec.handle = handle;
  rec.kind = kind;
  rec.windowId = win_id;
  rec.u64Arg0 = u64_arg0;
  rec.u32Arg0 = u32_arg0;
  rec.xPt = isfinite(x_pt) ? x_pt : 0.0f;
  rec.yPt = isfinite(y_pt) ? y_pt : 0.0f;
  rec.status = status;
  rec.strings = (strings != nil) ? [strings copy] : @[];
  app.hostCommands[@(handle)] = rec;

  uint64_t barrier_serial = is_barrier ? nb_arm_barrier(app, win_id) : 0ULL;

  NbDispatchEntry entry;
  entry.barrier_serial = barrier_serial;
  entry.channel = NB_DISPATCH_CHAN_HOST_CMD;
  entry.window_id = win_id;
  entry.payload_handle = handle;
  [app.dispatchLedger appendBytes:&entry length:sizeof(entry)];
  nb_post_wake_if_blocking(app);
  return handle;
}

static uint64_t nb_ledger_push_host_command(
    NbAppContext *app,
    uint32_t kind,
    uint32_t win_id,
    uint64_t u64_arg0,
    uint32_t u32_arg0,
    float x_pt,
    float y_pt,
    uint32_t status,
    NSArray<NSString *> *strings,
    BOOL is_barrier) {
  return nb_ledger_push_host_command_ex(
      app, kind, win_id, u64_arg0, u32_arg0, x_pt, y_pt, status, strings, is_barrier, NO);
}

static void nb_event_append_pointer(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t seq_id,
    uint8_t phase,
    uint8_t button,
    uint16_t modifiers,
    float x_pt,
    float y_pt) {
  if (app == nil) return;
  NSMutableData *buf = [NSMutableData dataWithCapacity:32U];
  nb_wire_append_header(buf, 1U, 32U, win_id, now_ns);
  nb_append_u32_le(buf, seq_id);
  uint8_t pb[2] = {phase, button};
  [buf appendBytes:pb length:2];
  nb_append_u16_le(buf, modifiers);
  nb_append_f32_le(buf, x_pt);
  nb_append_f32_le(buf, y_pt);
  BOOL is_barrier = (phase == 0U); // Pointer Down can shift focus to/from a TextInput
  (void)nb_ledger_push_event_group(app, win_id, 0U, 0ULL, NO, is_barrier, buf);
}

static void nb_event_append_scroll(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint8_t scroll_phase,
    uint8_t momentum_phase,
    uint8_t precise,
    uint16_t modifiers,
    float x_pt,
    float y_pt,
    float dx_pt,
    float dy_pt) {
  if (app == nil) return;
  NSMutableData *buf = [NSMutableData dataWithCapacity:40U];
  nb_wire_append_header(buf, 2U, 40U, win_id, now_ns);
  uint8_t flags[4] = {scroll_phase, momentum_phase, precise ? 1U : 0U, 0U};
  [buf appendBytes:flags length:4];
  nb_append_u16_le(buf, modifiers);
  nb_append_u16_le(buf, 0U);
  nb_append_f32_le(buf, x_pt);
  nb_append_f32_le(buf, y_pt);
  nb_append_f32_le(buf, dx_pt);
  nb_append_f32_le(buf, dy_pt);
  (void)nb_ledger_push_event_group(app, win_id, 0U, 0ULL, NO, NO, buf);
}

static const uint8_t NB_KEY_FLAG_COMPOSING_BEFORE = 1U;
static const uint8_t NB_KEY_FLAG_SYNTHETIC_IME_ONLY = 2U;
static const NSUInteger NB_MAX_EVENT_RECORD_BYTES = 65532U;

static void nb_append_utf16_padded(NSMutableData *buf, NSString *s, NSUInteger ulen) {
  NSUInteger utf16_bytes = ulen * 2U;
  NSUInteger padded_bytes = (utf16_bytes + 3U) & ~(NSUInteger)3;
  if (ulen > 0) {
    uint16_t *u16 = (uint16_t *)malloc(utf16_bytes);
    if (u16 != NULL) {
      [s getCharacters:u16 range:NSMakeRange(0, ulen)];
      for (NSUInteger i = 0; i < ulen; i++) {
        nb_append_u16_le(buf, u16[i]);
      }
      free(u16);
    } else {
      for (NSUInteger i = 0; i < ulen; i++) {
        nb_append_u16_le(buf, 0U);
      }
    }
  }
  if (padded_bytes > utf16_bytes) {
    uint8_t zeros[4] = {0};
    [buf appendBytes:zeros length:(padded_bytes - utf16_bytes)];
  }
}

typedef struct {
  uint32_t start;
  uint32_t len;
  uint32_t style;
} NbWireClause;

@interface NbImeSpillPayload : NSObject
@property(nonatomic, assign) int32_t kind; // 0 = InsertText, 2 = SetMarkedText
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint32_t imeSessionId;
@property(nonatomic, assign) int32_t replStart;
@property(nonatomic, assign) int32_t replLen;
@property(nonatomic, assign) int32_t selStart;
@property(nonatomic, assign) int32_t selLen;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, strong) NSData *clausesData; // raw NbWireClause[]
@end

@implementation NbImeSpillPayload
@end

static NSData *nb_encode_interp_spill_ref(uint64_t spill_id) {
  NSMutableData *d = [NSMutableData dataWithCapacity:12U];
  nb_append_u16_le(d, 4U); // tag = 4 (SpillRef)
  nb_append_u16_le(d, 12U);
  nb_append_u64_le(d, spill_id);
  return d;
}

static uint64_t nb_store_ime_spill(
    NbAppContext *app,
    int32_t kind,
    uint32_t window_id,
    uint32_t ime_session_id,
    int32_t repl_start,
    int32_t repl_len,
    int32_t sel_start,
    int32_t sel_len,
    NSString *text,
    NSData *clauses_data) {
  if (app == nil) return 0ULL;
  uint64_t sid = app.nextSpillId;
  app.nextSpillId += 1ULL;
  NbImeSpillPayload *p = [[NbImeSpillPayload alloc] init];
  p.kind = kind;
  p.windowId = window_id;
  p.imeSessionId = ime_session_id;
  p.replStart = repl_start;
  p.replLen = repl_len;
  p.selStart = sel_start;
  p.selLen = sel_len;
  p.text = (text != nil) ? [text copy] : @"";
  p.clausesData = clauses_data;
  app.imeSpills[@(sid)] = p;
  return sid;
}

static NSData *nb_encode_interp_insert_text(int32_t repl_start, int32_t repl_len, NSString *text) {
  NSUInteger ulen = (text != nil) ? text.length : 0U;
  if (ulen > 30000U) {
    ulen = 30000U;
  }
  NSUInteger padded_u16 = ((ulen * 2U) + 3U) & ~(NSUInteger)3;
  uint16_t sub_len = (uint16_t)(16U + padded_u16);
  NSMutableData *d = [NSMutableData dataWithCapacity:sub_len];
  nb_append_u16_le(d, 0U); // tag = 0 (InsertText)
  nb_append_u16_le(d, sub_len);
  nb_append_u32_le(d, (uint32_t)repl_start);
  nb_append_u32_le(d, (uint32_t)repl_len);
  nb_append_u16_le(d, (uint16_t)ulen);
  nb_append_u16_le(d, 0U);
  nb_append_utf16_padded(d, text, ulen);
  return d;
}

static NSData *nb_encode_interp_selector(uint32_t selector_id) {
  NSMutableData *d = [NSMutableData dataWithCapacity:8U];
  nb_append_u16_le(d, 1U); // tag = 1 (Selector)
  nb_append_u16_le(d, 8U);
  nb_append_u32_le(d, selector_id);
  return d;
}

static NSData *nb_encode_interp_set_marked(
    int32_t repl_start,
    int32_t repl_len,
    int32_t sel_start,
    int32_t sel_len,
    NSString *text,
    const NbWireClause *clauses,
    uint32_t clause_count) {
  NSUInteger ulen = (text != nil) ? text.length : 0U;
  if (ulen > 28000U) {
    ulen = 28000U;
  }
  if (clause_count > 256U) {
    clause_count = 256U;
  }
  NSUInteger padded_u16 = ((ulen * 2U) + 3U) & ~(NSUInteger)3;
  uint16_t sub_len = (uint16_t)(24U + padded_u16 + (NSUInteger)clause_count * 12U);
  NSMutableData *d = [NSMutableData dataWithCapacity:sub_len];
  nb_append_u16_le(d, 2U); // tag = 2 (SetMarkedText)
  nb_append_u16_le(d, sub_len);
  nb_append_u32_le(d, (uint32_t)repl_start);
  nb_append_u32_le(d, (uint32_t)repl_len);
  nb_append_u32_le(d, (uint32_t)sel_start);
  nb_append_u32_le(d, (uint32_t)sel_len);
  nb_append_u16_le(d, (uint16_t)ulen);
  nb_append_u16_le(d, (uint16_t)clause_count);
  nb_append_utf16_padded(d, text, ulen);
  for (uint32_t i = 0; i < clause_count; i++) {
    nb_append_u32_le(d, clauses[i].start);
    nb_append_u32_le(d, clauses[i].len);
    nb_append_u32_le(d, clauses[i].style);
  }
  return d;
}

static NSData *nb_encode_interp_unmark(void) {
  NSMutableData *d = [NSMutableData dataWithCapacity:4U];
  nb_append_u16_le(d, 3U); // tag = 3 (UnmarkText)
  nb_append_u16_le(d, 4U);
  return d;
}

static uint64_t nb_event_append_key_with_interps(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t keycode,
    uint16_t modifiers,
    uint8_t key_phase,
    uint8_t key_flags,
    uint32_t ime_session_id,
    uint64_t ime_edit_seq,
    NSString *unmod_chars,
    NSArray<NSData *> *interps) {
  if (app == nil) return 0ULL;
  NSUInteger ulen = (unmod_chars != nil) ? unmod_chars.length : 0U;
  if (ulen > 1024U) {
    ulen = 1024U;
    unichar last_c = [unmod_chars characterAtIndex:(ulen - 1U)];
    if (last_c >= 0xD800 && last_c <= 0xDBFF) {
      ulen -= 1U;
    }
  }
  NSUInteger padded_unmod = ((ulen * 2U) + 3U) & ~(NSUInteger)3;
  NSUInteger base_bytes = 16U + 24U + padded_unmod;
  BOOL is_tab_barrier = (key_phase == 0U && keycode == 48U);

  NSUInteger total_interps = (interps != nil) ? interps.count : 0U;
  BOOL is_purgeable_ime = ((key_flags & NB_KEY_FLAG_SYNTHETIC_IME_ONLY) != 0U || total_interps > 0U);
  NSMutableData *buf = [NSMutableData dataWithCapacity:base_bytes];
  if (total_interps == 0U) {
    uint16_t record_len = (uint16_t)base_bytes;
    nb_wire_append_header(buf, 3U, record_len, win_id, now_ns);
    nb_append_u32_le(buf, keycode);
    nb_append_u16_le(buf, modifiers);
    uint8_t kf[2] = {key_phase, key_flags};
    [buf appendBytes:kf length:2];
    nb_append_u16_le(buf, (uint16_t)ulen);
    nb_append_u16_le(buf, 0U);
    nb_append_u32_le(buf, ime_session_id);
    nb_append_u64_le(buf, ime_edit_seq);
    nb_append_utf16_padded(buf, unmod_chars, ulen);
    return nb_ledger_push_event_group(
        app, win_id, ime_session_id, ime_edit_seq, is_purgeable_ime, is_tab_barrier, buf);
  }

  // Pack all continuation chunks of one keyDown/IME interaction into a SINGLE atomic NbEventGroup
  // so no ledger drain or barrier split can ever tear an IME logical group apart.
  NSUInteger idx = 0U;
  BOOL first_chunk = YES;
  while (idx < total_interps) {
    uint32_t cur_kc = first_chunk ? keycode : NB_KEY_CODE_SYNTHETIC_IME;
    uint16_t cur_mods = first_chunk ? modifiers : 0U;
    uint8_t cur_flags = first_chunk ? key_flags : (key_flags | NB_KEY_FLAG_SYNTHETIC_IME_ONLY);
    NSString *cur_unmod = first_chunk ? unmod_chars : @"";
    NSUInteger cur_ulen = first_chunk ? ulen : 0U;
    NSUInteger cur_padded_unmod = first_chunk ? padded_unmod : 0U;
    NSUInteger rec_bytes = 16U + 24U + cur_padded_unmod;

    NSUInteger start_idx = idx;
    while (idx < total_interps) {
      NSUInteger slen = interps[idx].length;
      if (idx > start_idx && rec_bytes + slen > NB_MAX_EVENT_RECORD_BYTES) {
        break;
      }
      if (rec_bytes + slen > NB_MAX_EVENT_RECORD_BYTES) {
        // Oversized single sub-record is always spilled beforehand; skip defensively.
        idx++;
        continue;
      }
      rec_bytes += slen;
      idx++;
    }
    NSUInteger count = idx - start_idx;
    if (count == 0U) {
      break;
    }
    BOOL is_last_chunk = (idx >= total_interps);
    nb_wire_append_header(buf, 3U, (uint16_t)rec_bytes, win_id, now_ns);
    nb_append_u32_le(buf, cur_kc);
    nb_append_u16_le(buf, cur_mods);
    uint8_t kf[2] = {key_phase, cur_flags};
    [buf appendBytes:kf length:2];
    nb_append_u16_le(buf, (uint16_t)cur_ulen);
    nb_append_u16_le(buf, (uint16_t)count);
    nb_append_u32_le(buf, ime_session_id);
    // Never advertise the final edit_seq on a non-final continuation chunk.
    nb_append_u64_le(buf, is_last_chunk ? ime_edit_seq : 0ULL);
    nb_append_utf16_padded(buf, cur_unmod, cur_ulen);
    for (NSUInteger j = start_idx; j < idx; j++) {
      [buf appendData:interps[j]];
    }
    first_chunk = NO;
  }
  return nb_ledger_push_event_group(
      app, win_id, ime_session_id, ime_edit_seq, is_purgeable_ime, is_tab_barrier, buf);
}

static void nb_event_append_key(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t keycode,
    uint16_t modifiers,
    uint8_t key_phase,
    uint8_t composing_before,
    NSString *unmod_chars) {
  (void)nb_event_append_key_with_interps(
      app, win_id, now_ns, keycode, modifiers, key_phase,
      composing_before ? NB_KEY_FLAG_COMPOSING_BEFORE : 0U, 0U, 0ULL, unmod_chars, nil);
}

static void nb_event_append_signal_ex(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t skind,
    uint32_t arg0,
    float arg1,
    float arg2,
    BOOL is_barrier) {
  if (app == nil) return;
  NSMutableData *buf = [NSMutableData dataWithCapacity:32U];
  nb_wire_append_header(buf, 4U, 32U, win_id, now_ns);
  nb_append_u32_le(buf, skind);
  nb_append_u32_le(buf, arg0);
  nb_append_f32_le(buf, arg1);
  nb_append_f32_le(buf, arg2);
  (void)nb_ledger_push_event_group(app, win_id, 0U, 0ULL, NO, is_barrier, buf);
}

static void nb_event_append_signal(
    NbAppContext *app,
    uint32_t win_id,
    uint64_t now_ns,
    uint32_t skind,
    uint32_t arg0,
    float arg1,
    float arg2) {
  nb_event_append_signal_ex(app, win_id, now_ns, skind, arg0, arg1, arg2, NO);
}

@class NbWindowContext;
static void nb_window_emit_origin(NbWindowContext *ctx);

static uint16_t nb_modifiers_from_ns(NSEventModifierFlags flags) {
  uint16_t m = 0;
  if (flags & NSEventModifierFlagShift) m |= 1U;
  if (flags & NSEventModifierFlagControl) m |= 2U;
  if (flags & NSEventModifierFlagOption) m |= 4U;
  if (flags & NSEventModifierFlagCommand) m |= 8U;
  return m;
}

static uint8_t nb_scroll_phase_from_ns(NSEventPhase phase) {
  switch (phase) {
    case NSEventPhaseBegan:
      return 1U;
    case NSEventPhaseChanged:
      return 2U;
    case NSEventPhaseEnded:
      return 3U;
    case NSEventPhaseCancelled:
      return 4U;
    default:
      return 0U;
  }
}

static uint8_t nb_momentum_phase_from_ns(NSEventPhase phase) {
  switch (phase) {
    case NSEventPhaseBegan:
      return 1U;
    case NSEventPhaseChanged:
      return 2U;
    case NSEventPhaseEnded:
    case NSEventPhaseCancelled:
      return 3U;
    default:
      return 0U;
  }
}

@class NbMetalView;
@class NbWindowDelegate;

@interface NbPendingEditWatermark : NSObject
@property(nonatomic, assign) uint64_t groupHandle;
@property(nonatomic, assign) uint64_t editSeq;
@end

@implementation NbPendingEditWatermark
@end

@class NbToolbar;
@class NbPopupPanel;
@interface NbBackdrop : NSView
@property(nonatomic, strong) NSView *effect;
@property(nonatomic) NSRect rect, clip;
@property(nonatomic) CGFloat radius, tint;
@property(nonatomic) int kind;
@end
@implementation NbBackdrop
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)p { return nil; }
@end

@interface NbWindowContext : NSObject
@property(nonatomic,strong) NSMutableArray<NbPopupPanel *> *popupPanels;
@property(nonatomic) int32_t popupShown;
@property(nonatomic) int32_t popupClose;
// Until the window is first reported visible, the last Accepted packet is kept so the host can
// present it again then: drawables presented before the window server shows the window are
// dropped (presentedTime == 0), and the app may not draw again until much later. The packet is
// only replayed while the window metrics it was laid out for are still current.
@property(nonatomic, assign) BOOL firstExposurePending;
@property(nonatomic, strong) NSData *firstExposureBase;
@property(nonatomic, strong) NSData *firstExposureSidecar;
@property(nonatomic, assign) uint32_t firstExposureMetricsGen;
@property(nonatomic, strong) NbToolbar *toolbarController;
@property(nonatomic, strong) NbAppContext *app;
@property(nonatomic, strong) NbResourceDomain *domain;
@property(nonatomic, assign) uint32_t role;
@property(nonatomic, assign) uint32_t ownerWindowId;
@property(nonatomic, assign) BOOL isInspectorPanel;
@property(nonatomic, assign) BOOL quietShow;
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, strong) NSWindow *nsWindow;
@property(nonatomic) BOOL passThrough;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbBackdrop *> *effects;
@property(nonatomic) BOOL singleMaterial;
@property(nonatomic, strong) NbMetalView *metalView;
@property(nonatomic, strong) NSView<NbHostPlane> *plane;
@property(nonatomic) BOOL replayingViews;
@property(nonatomic, strong) NbWindowDelegate *delegate;
// Independent active capture seq_id per physical buttonNumber (0, 1, 2, 3, ...)
// so chording any combination of mouse buttons (including Aux button 2 & 3) never clobbers seqs.
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *activePointerSeqs;
@property(nonatomic, assign) int32_t widthPx;
@property(nonatomic, assign) int32_t heightPx;
@property(nonatomic, assign) float scaleFactor;
@property(nonatomic, assign) BOOL unifiedTitlebar;
@property(nonatomic, assign) float titlebarH;
@property(nonatomic, assign) float safeLeft;
@property(nonatomic, assign) float safeRight;
@property(nonatomic, assign) uint32_t metricsGen;
@property(nonatomic, assign) uint32_t lastNotifiedMetricsGen;
@property(nonatomic, assign) float originXPt;
@property(nonatomic, assign) float originYPt;
@property(nonatomic, assign) BOOL originValid;
@property(nonatomic, assign) BOOL windowInitialized;
@property(nonatomic, assign) BOOL titlebarKvoRegistered;
@property(nonatomic, strong) NSMutableArray<NSButton *> *observedTitlebarButtons;
@property(nonatomic, assign) BOOL inLiveResize;
@property(nonatomic, assign) BOOL liveResizeTrampolineActive;
@property(nonatomic, assign) BOOL liveResizeDirty;
@property(nonatomic, assign) BOOL liveResizeFrameRequested;
@property(nonatomic, assign) int32_t liveResizeLastSubmit;
@property(nonatomic, assign) BOOL frameDemandActive;
// Phase 2 P2.1: Synchronous IME document mirror + drained-watermark edit_seq fencing
@property(nonatomic, assign) BOOL imeActive;
@property(nonatomic, assign) uint32_t imeSessionId;
@property(nonatomic, assign) uint64_t hostEditSeq;
@property(nonatomic, assign) uint64_t drainedEditSeq;
@property(nonatomic, strong) NSMutableArray<NbPendingEditWatermark *> *pendingEditSeqs;
@property(nonatomic, strong) NSMutableString *imeMirrorText;
@property(nonatomic, assign) NSRange imeSelectedRange;
@property(nonatomic, assign) NSRange imeMarkedRange;
@property(nonatomic, assign) NSRect imeCaretRectPt;
@property(nonatomic, assign) NSUInteger imeCaretUtf16;
@property(nonatomic, assign) uint32_t imeGeometrySessionId;
@property(nonatomic, assign) BOOL imeGeometryValid;
@property(nonatomic, assign) BOOL imeCapturingKey;
@property(nonatomic, assign) NSUInteger imeCapturedBudgetRemaining;
@property(nonatomic, assign) BOOL imeDiscardingMarked;
@property(nonatomic, strong) NSMutableArray<NSData *> *imeCapturedInterps;
// Phase 2 P2.1: Cursor stability (H3) & versioned titlebar drag regions (H4)
@property(nonatomic, assign) int32_t desiredCursorKind;
@property(nonatomic, assign) BOOL cursorHiddenWhileTyping;
@property(nonatomic, assign) BOOL pointerInside;
@property(nonatomic, assign) BOOL pendingLeave;
@property(nonatomic, assign) BOOL swallowingPrimaryGesture;
@property(nonatomic, assign) uint32_t dragRectsMetricsGen;
@property(nonatomic, strong) NSMutableArray<NSValue *> *dragRects;
@property(nonatomic, assign) uint32_t resizeRectsMetricsGen;
@property(nonatomic, strong) NSData *resizeRectsData;
@property(nonatomic, assign) int32_t resizingEdge;
@property(nonatomic, assign) NSPoint resizeStartScreen;
@property(nonatomic, assign) NSRect resizeStartFrame;
@property(nonatomic, assign) BOOL hasTrafficLightOrigin;
@property(nonatomic, assign) NSPoint trafficLightOrigin;
@property(nonatomic, assign) BOOL hasSavedTrafficLights;
@property(nonatomic, strong) NSArray<NSValue *> *savedTrafficLights;
@property(nonatomic, strong) NSMutableArray *trafficLightObservers;
@property(nonatomic, assign) BOOL applyingTrafficLights;
// Phase 3 P3.2: Per-Peer cached NSMenu bar, active context popup, late-Up suppression, & sheet dialog.
@property(nonatomic, assign) uint64_t cachedMenuRevision;
@property(nonatomic, strong) NSMenu *cachedMainMenu;
@property(nonatomic, assign) uint64_t pendingMenuRevision;
@property(nonatomic, strong) NSMenu *pendingMainMenu;
@property(nonatomic, strong) NSMenu *activeContextMenu;
@property(nonatomic, assign) uint32_t suppressedSecondarySeqId;
@property(nonatomic, assign) uint64_t activeDialogReqId;
// Phase 6.6: opt-in file URL drop target; off unless the window is bound to a file inbox.
@property(nonatomic, assign) BOOL acceptsFileDrops;
@property(nonatomic, assign) NbFileHover fileHover;
// Phase 3 P3.5: Per-window on-demand NSAccessibility cache & immutable value store.
@property(nonatomic, assign) BOOL axActive;
@property(nonatomic, assign) uint64_t axLastQueryNs;
@property(nonatomic, assign) uint32_t axSnapshotRev;
@property(nonatomic, assign) uint32_t axWrapperGen;
@property(nonatomic, assign) int32_t axFocusedIndex;
@property(nonatomic, strong) NSArray *axRootElements;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *axElementsById;
@property(nonatomic, strong) NSDictionary<NSNumber *, NSString *> *axCommittedValues;
@property(nonatomic, assign) uint32_t axStagedRev;
@property(nonatomic, assign) uint32_t axTextRev;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *axTextStage;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *axStagedValues;
@property(nonatomic, assign) uint64_t axStagedTotalBytes;
@property(nonatomic, strong) NSMutableArray *axPendingNotifications;
@property(nonatomic, assign) uint32_t axLastAnnouncement;
@property(nonatomic, copy) NSArray *axStatuses;
// Phase 3 P3.6: Per-window hardware presentation timestamp ring (independent of shared domain).
@property(nonatomic, strong) NbPresentTracker *presentTracker;
@end

static void nb_ax_invalidate_window(NbWindowContext *ctx);
static void nb_ax_flush_deferred_notifications(NbWindowContext *ctx);

@class NbPromise, NbExport;
@interface NbMetalView : NSView <NSTextInputClient, NSDraggingSource>
@property(nonatomic,strong) NbPromise *promise;
@property(nonatomic) int visit; // 1 paths/text, 2 promises
@property(nonatomic,weak) NbExport *exporting;
@property(nonatomic) NSInteger fileSequence;
@property(nonatomic, strong) NSArray<NSString *> *filePaths;
@property(nonatomic, strong) NSData *fileTypes;
@property(nonatomic, strong) NSEvent *dragEvent;
@property(nonatomic) int32_t dragResult;
@property(nonatomic, weak) NbWindowContext *winCtx;
@property(nonatomic, strong) NSTrackingArea *trackingArea;
- (CAMetalLayer *)metalLayer;
- (void)syncDrawableMetricsAndEmit:(BOOL)emitSignal;
@end

@interface NbWindowDelegate : NSObject <NSWindowDelegate>
@property(nonatomic, weak) NbWindowContext *winCtx;
@end

@implementation NbWindowContext
- (instancetype)init {
  self = [super init];
  if (self) {
    _activePointerSeqs = [NSMutableDictionary dictionary];
    _metricsGen = 1U;
    _pendingEditSeqs = [NSMutableArray array];
    _imeMirrorText = [NSMutableString string];
    _imeSelectedRange = NSMakeRange(0, 0);
    _imeMarkedRange = NSMakeRange(NSNotFound, 0);
    _imeCaretRectPt = NSMakeRect(0, 0, 1.5, 16.0);
    _imeCaretUtf16 = NSNotFound;
    _imeGeometrySessionId = 0U;
    _imeGeometryValid = NO;
    _imeCapturedInterps = [NSMutableArray array];
    _dragRects = [NSMutableArray array];
    _trafficLightObservers = [NSMutableArray array];
    _observedTitlebarButtons = [NSMutableArray array];
  }
  return self;
}
@end

// AppKit owns the glass, overflow menu, hit testing and accessibility. Keep
// the Metal view as the content view so event and IME coordinates stay local.
@interface NbToolbar : NSObject <NSToolbarDelegate>
@property(nonatomic, weak) NbWindowContext *owner;
@property(nonatomic, copy) NSArray<NSString *> *identifiers;
@property(nonatomic, copy) NSArray<NSString *> *layout;
@property(nonatomic, copy) NSArray<NSArray *> *specs;
@property(nonatomic) uint32_t enabledMask;
@end

@implementation NbToolbar
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
  return self.layout;
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
  return self.layout;
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)insert {
  NSUInteger index = [self.identifiers indexOfObject:identifier];
  if (index == NSNotFound || index >= self.specs.count) return nil;
  NSArray *spec = self.specs[index];
  NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
  item.label = spec[0];
  item.paletteLabel = spec[0];
  item.toolTip = spec[0];
  if (@available(macOS 11.0, *)) {
    item.navigational = spec.count == 3 && [spec[2] intValue] == 1;
    item.image = [NSImage imageWithSystemSymbolName:spec[1] accessibilityDescription:spec[0]];
  }
  item.tag = (NSInteger)index;
  item.autovalidates = NO;
  item.target = self;
  item.action = @selector(activate:);
  item.enabled = (self.enabledMask & (1U << index)) != 0;
  return item;
}
- (void)activate:(NSToolbarItem *)item {
  NbWindowContext *ctx = self.owner;
  if (!ctx.windowInitialized || ctx.toolbarController != self ||
      item.tag < 0 || (NSUInteger)item.tag >= self.specs.count ||
      !(self.enabledMask & (1U << item.tag))) return;
  (void)nb_ledger_push_host_command(ctx.app, NB_HOST_CMD_TOOLBAR_ACTION, ctx.windowId,
                                   0, (uint32_t)item.tag, 0, 0, 0, nil, YES);
}
@end

int32_t nb_host_window_install_toolbar(int64_t window_handle, const uint8_t *json,
                                       int32_t len, uint32_t mask, int32_t dark) {
  if (!window_handle || !json || len <= 0) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    NSWindow *window = ctx.nsWindow;
    if (!window || ctx.isInspectorPanel || window.toolbar || window.visible) return 0;
    NSData *data = [NSData dataWithBytes:json length:(NSUInteger)len];
    NSArray *specs = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![specs isKindOfClass:NSArray.class] || specs.count == 0 || specs.count > 32) return 0;
    NSMutableArray *ids = [NSMutableArray array];
    NSMutableArray *layout = [NSMutableArray array];
    BOOL icons = YES;
    for (NSArray *pair in specs) {
      if (![pair isKindOfClass:NSArray.class] || (pair.count != 2 && pair.count != 3) ||
          ![pair[0] isKindOfClass:NSString.class] || ![pair[0] length] ||
          ![pair[1] isKindOfClass:NSString.class]) return 0;
      if (pair.count == 3) {
        if (![pair[2] isKindOfClass:NSNumber.class]) return 0;
        if ([pair[2] intValue] == 2) [layout addObject:NSToolbarSpaceItemIdentifier];
      }
      if (@available(macOS 11.0, *)) {
        if (![NSImage imageWithSystemSymbolName:pair[1] accessibilityDescription:nil]) icons = NO;
      } else {
        icons = NO;
      }
      [ids addObject:[NSString stringWithFormat:@"nb.action.%lu", (unsigned long)ids.count]];
      [layout addObject:ids.lastObject];
    }
    NbToolbar *controller = [NbToolbar new];
    controller.specs = specs;
    controller.identifiers = ids;
    controller.layout = layout;
    controller.owner = ctx;
    controller.enabledMask = mask;
    ctx.toolbarController = controller;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"NativeBit.Actions"];
    toolbar.delegate = controller;
    toolbar.displayMode = icons ? NSToolbarDisplayModeIconOnly : NSToolbarDisplayModeLabelOnly;
    if (dark) window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    if (@available(macOS 11.0, *)) window.toolbarStyle = NSWindowToolbarStyleUnified;
    NSSize size = ctx.metalView.bounds.size;
    window.toolbar = toolbar;
    [window setContentSize:size];
    [window layoutIfNeeded];
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
    return 1;
  }
}

void nb_host_window_toolbar_enable(int64_t window_handle, uint32_t mask) {
  if (!window_handle) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    NbToolbar *controller = ctx.toolbarController;
    if (!controller || controller.enabledMask == mask) return;
    controller.enabledMask = mask;
    for (NSToolbarItem *item in ctx.nsWindow.toolbar.items) {
      if (item.target == controller) item.enabled = (mask & (1U << item.tag)) != 0;
    }
  }
}

static void *kNbTitlebarKVOContext = &kNbTitlebarKVOContext;

static void nb_clear_traffic_light_observers(NbWindowContext *ctx) {
  for (id tok in ctx.trafficLightObservers) [NSNotificationCenter.defaultCenter removeObserver:tok];
  [ctx.trafficLightObservers removeAllObjects];
}

static void nb_apply_traffic_light_position(NbWindowContext *ctx) {
  if (!ctx || !ctx.nsWindow || !ctx.hasTrafficLightOrigin || ctx.applyingTrafficLights) return;
  if (ctx.nsWindow.styleMask & NSWindowStyleMaskFullScreen) return;
  NSWindowButton btns[3] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
  NSButton *first = [ctx.nsWindow standardWindowButton:btns[0]];
  if (!first || !first.superview) return;
  if (!ctx.hasSavedTrafficLights) {
    NSMutableArray<NSValue *> *saved = [NSMutableArray arrayWithCapacity:3];
    for (int i = 0; i < 3; i++) {
      NSButton *b = [ctx.nsWindow standardWindowButton:btns[i]];
      [saved addObject:[NSValue valueWithPoint:b ? b.frame.origin : NSZeroPoint]];
    }
    ctx.savedTrafficLights = saved;
    ctx.hasSavedTrafficLights = YES;
  }
  if (!ctx.trafficLightObservers.count) {
    __weak NbWindowContext *weakCtx = ctx;
    void (^onFrame)(NSNotification *) = ^(NSNotification *n) { (void)n; nb_apply_traffic_light_position(weakCtx); };
    NSView *views[4] = {first.superview, first, [ctx.nsWindow standardWindowButton:btns[1]], [ctx.nsWindow standardWindowButton:btns[2]]};
    for (int i = 0; i < 4; i++) {
      if (!views[i]) continue;
      views[i].postsFrameChangedNotifications = YES;
      [ctx.trafficLightObservers addObject:[NSNotificationCenter.defaultCenter
          addObserverForName:NSViewFrameDidChangeNotification object:views[i] queue:nil usingBlock:onFrame]];
    }
  }
  ctx.applyingTrafficLights = YES;
  CGFloat baseX = [ctx.savedTrafficLights[0] pointValue].x, sh = NSHeight(first.superview.bounds);
  CGFloat firstX = ctx.trafficLightOrigin.x;
  // Right to left, the close button is the last one and the distance counts from the right edge.
  if ([ctx.savedTrafficLights[1] pointValue].x < baseX)
    firstX = NSWidth(first.superview.bounds) - firstX - NSWidth(first.frame);
  for (int i = 0; i < 3; i++) {
    NSButton *b = [ctx.nsWindow standardWindowButton:btns[i]];
    if (!b) continue;
    CGFloat x = firstX + ([ctx.savedTrafficLights[i] pointValue].x - baseX);
    CGFloat y = first.superview.isFlipped ? ctx.trafficLightOrigin.y : sh - ctx.trafficLightOrigin.y - NSHeight(b.frame);
    [b setFrameOrigin:NSMakePoint(x, y)];
  }
  ctx.applyingTrafficLights = NO;
}

static int32_t nb_resize_edge_at_point(NbWindowContext *ctx, NSPoint pt) {
  if (!ctx || !ctx.resizeRectsData || ctx.resizeRectsMetricsGen != ctx.metricsGen) return 0;
  const float *p = (const float *)ctx.resizeRectsData.bytes;
  NSUInteger n = ctx.resizeRectsData.length / (5 * sizeof(float));
  for (NSUInteger i = 0; i < n; i++, p += 5)
    if (p[2] > 0 && p[3] > 0 && NSPointInRect(pt, NSMakeRect(p[0], p[1], p[2], p[3]))) return (int32_t)p[4];
  return 0;
}

static void nb_drag_resize_window(NbWindowContext *ctx, NSPoint sp) {
  NSWindow *w = ctx.nsWindow;
  if (!w || !ctx.resizingEdge) return;
  CGFloat dx = sp.x - ctx.resizeStartScreen.x, dy = sp.y - ctx.resizeStartScreen.y;
  NSRect f = ctx.resizeStartFrame;
  int32_t e = ctx.resizingEdge;
  BOOL l = e == 10 || e == 13 || e == 16, r = e == 11 || e == 14 || e == 17;
  BOOL t = e == 12 || e == 13 || e == 14, b = e == 15 || e == 16 || e == 17;
  if (l) { f.origin.x += dx; f.size.width -= dx; }
  if (r) f.size.width += dx;
  if (t) f.size.height += dy;
  if (b) { f.origin.y += dy; f.size.height -= dy; }
  NSSize mn = [w frameRectForContentRect:NSMakeRect(0, 0, fmax(w.contentMinSize.width, 1), fmax(w.contentMinSize.height, 1))].size;
  if (f.size.width < mn.width) { if (l) f.origin.x -= mn.width - f.size.width; f.size.width = mn.width; }
  if (f.size.height < mn.height) { if (b) f.origin.y -= mn.height - f.size.height; f.size.height = mn.height; }
  if (w.contentMaxSize.width > 0 && w.contentMaxSize.width < 1e7) {
    CGFloat mxW = [w frameRectForContentRect:NSMakeRect(0, 0, w.contentMaxSize.width, 1)].size.width;
    if (f.size.width > mxW) { if (l) f.origin.x += f.size.width - mxW; f.size.width = mxW; }
  }
  if (w.contentMaxSize.height > 0 && w.contentMaxSize.height < 1e7) {
    CGFloat mxH = [w frameRectForContentRect:NSMakeRect(0, 0, 1, w.contentMaxSize.height)].size.height;
    if (f.size.height > mxH) { if (b) f.origin.y += f.size.height - mxH; f.size.height = mxH; }
  }
  if (w.contentAspectRatio.width > 0 && w.contentAspectRatio.height > 0) {
    CGFloat ratio = w.contentAspectRatio.width / w.contentAspectRatio.height;
    NSRect cr = [w contentRectForFrameRect:f];
    CGFloat cw0 = f.size.width - cr.size.width, ch0 = f.size.height - cr.size.height;
    CGFloat loW = fmax(fmax(1.0, ratio), fmax(w.contentMinSize.width, w.contentMinSize.height * ratio));
    CGFloat hiW = (w.contentMaxSize.width > 0 && w.contentMaxSize.width < 1e7)
        ? fmin(w.contentMaxSize.width, w.contentMaxSize.height * ratio) : 1e6;
    CGFloat cw = fmax(loW, fmin(hiW, (e == 12 || e == 15) ? cr.size.height * ratio : cr.size.width));
    CGFloat nw = cw + cw0, nh = cw / ratio + ch0;
    if (l) f.origin.x += f.size.width - nw;
    if (b) f.origin.y += f.size.height - nh;
    f.size.width = nw; f.size.height = nh;
  }
  [w setFrame:f display:YES];
}

static void nb_measure_titlebar_insets(
    NbWindowContext *ctx, float *out_titlebar_h, float *out_safe_left, float *out_safe_right) {
  float titlebar_h = 0.0f;
  float safe_left = 0.0f, safe_right = 0.0f;
  if (ctx != nil && ctx.nsWindow != nil && ctx.metalView != nil) {
    NSRect layoutInView = [ctx.metalView convertRect:ctx.nsWindow.contentLayoutRect fromView:nil];
    if (layoutInView.origin.y > 0.0) {
      titlebar_h = (float)layoutInView.origin.y;
    }
    NSWindowButton btns[3] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
    for (int i = 0; i < 3; i++) {
      NSButton *b = [ctx.nsWindow standardWindowButton:btns[i]];
      if (b != nil && !b.hidden && b.superview != nil) {
        NSRect br = [ctx.metalView convertRect:b.frame fromView:b.superview];
        if (NSApp.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft) {
          safe_right = fmaxf(safe_right, (float)(NSWidth(ctx.metalView.bounds) - NSMinX(br) + 8.0));
        } else {
          safe_left = fmaxf(safe_left, (float)(NSMaxX(br) + 8.0));
        }
      }
    }
  }
  if (out_titlebar_h != NULL) *out_titlebar_h = titlebar_h;
  if (out_safe_right != NULL) *out_safe_right = safe_right;
  if (out_safe_left != NULL) *out_safe_left = safe_left;
}

static void nb_record_pending_edit_watermark(
    NbWindowContext *ctx, uint64_t group_handle, uint64_t edit_seq) {
  if (ctx == nil || ctx.app == nil || group_handle == 0ULL || edit_seq == 0ULL) return;
  NbPendingEditWatermark *wm = [[NbPendingEditWatermark alloc] init];
  wm.groupHandle = group_handle;
  wm.editSeq = edit_seq;
  [ctx.pendingEditSeqs addObject:wm];
}

static inline BOOL nb_is_high_surrogate(unichar c) {
  return c >= 0xD800 && c <= 0xDBFF;
}

static inline BOOL nb_is_low_surrogate(unichar c) {
  return c >= 0xDC00 && c <= 0xDFFF;
}

static NSRange nb_align_surrogate_range(NSString *s, NSUInteger start, NSUInteger end) {
  NSUInteger len = s.length;
  if (start > len) start = len;
  if (end > len) end = len;
  if (end < start) end = start;
  if (start > 0 && start < len &&
      nb_is_low_surrogate([s characterAtIndex:start]) &&
      nb_is_high_surrogate([s characterAtIndex:start - 1])) {
    start -= 1;
  }
  if (end > 0 && end < len &&
      nb_is_low_surrogate([s characterAtIndex:end]) &&
      nb_is_high_surrogate([s characterAtIndex:end - 1])) {
    end += 1;
  }
  return NSMakeRange(start, end - start);
}

static NSRange nb_resolve_ime_target_range(NbWindowContext *ctx, NSRange replacementRange) {
  NSUInteger len = ctx.imeMirrorText.length;
  if (replacementRange.location != NSNotFound) {
    NSUInteger start = (replacementRange.location > len) ? len : replacementRange.location;
    NSUInteger end = (replacementRange.length > len - start) ? len : (start + replacementRange.length);
    return nb_align_surrogate_range(ctx.imeMirrorText, start, end);
  }
  if (ctx.imeMarkedRange.location != NSNotFound) {
    NSUInteger start = (ctx.imeMarkedRange.location > len) ? len : ctx.imeMarkedRange.location;
    NSUInteger end = (ctx.imeMarkedRange.length > len - start) ? len : (start + ctx.imeMarkedRange.length);
    return nb_align_surrogate_range(ctx.imeMirrorText, start, end);
  }
  NSUInteger start = (ctx.imeSelectedRange.location > len) ? len : ctx.imeSelectedRange.location;
  NSUInteger end = (ctx.imeSelectedRange.length > len - start) ? len : (start + ctx.imeSelectedRange.length);
  return nb_align_surrogate_range(ctx.imeMirrorText, start, end);
}

static uint32_t nb_selector_code_from_sel(SEL selector) {
  if (selector == NULL || selector == @selector(noop:)) {
    return 0U;
  }
  if (selector == @selector(moveLeft:)) return 1U;
  if (selector == @selector(moveRight:)) return 2U;
  if (selector == @selector(moveUp:)) return 3U;
  if (selector == @selector(moveDown:)) return 4U;
  if (selector == @selector(deleteBackward:)) return 5U;
  if (selector == @selector(deleteForward:)) return 6U;
  if (selector == @selector(insertNewline:) ||
      selector == @selector(insertNewlineIgnoringFieldEditor:)) return 7U;
  if (selector == @selector(insertTab:)) return 8U;
  if (selector == @selector(insertBacktab:)) return 9U;
  if (selector == @selector(cancelOperation:)) return 10U;
  if (selector == @selector(moveToBeginningOfLine:) ||
      selector == @selector(moveToLeftEndOfLine:) ||
      selector == @selector(moveToBeginningOfParagraph:)) return 11U;
  if (selector == @selector(moveToEndOfLine:) ||
      selector == @selector(moveToRightEndOfLine:) ||
      selector == @selector(moveToEndOfParagraph:)) return 12U;
  if (selector == @selector(moveLeftAndModifySelection:)) return 13U;
  if (selector == @selector(moveRightAndModifySelection:)) return 14U;
  if (selector == @selector(moveUpAndModifySelection:)) return 15U;
  if (selector == @selector(moveDownAndModifySelection:)) return 16U;
  if (selector == @selector(deleteWordBackward:)) return 17U;
  if (selector == @selector(deleteWordForward:)) return 18U;
  if (selector == @selector(deleteToBeginningOfLine:)) return 19U;
  if (selector == @selector(moveWordLeft:)) return 20U;
  if (selector == @selector(moveWordRight:)) return 21U;
  if (selector == @selector(moveToBeginningOfLineAndModifySelection:) ||
      selector == @selector(moveToLeftEndOfLineAndModifySelection:)) return 22U;
  if (selector == @selector(moveToEndOfLineAndModifySelection:) ||
      selector == @selector(moveToRightEndOfLineAndModifySelection:)) return 23U;
  return 0U; // Drop unknown selectors so unbound Cmd+* chords fall through to app shortcuts
}

static NSData *nb_extract_marked_clauses_all(id string, NSUInteger max_u16_len) {
  if (string == nil || max_u16_len == 0U) {
    return [NSData data];
  }
  NSMutableData *out = [NSMutableData data];
  if (![string isKindOfClass:[NSAttributedString class]]) {
    NSString *s = (NSString *)string;
    NSUInteger len = (s.length < max_u16_len) ? s.length : max_u16_len;
    if (len == 0U) {
      return out;
    }
    NbWireClause c = {0U, (uint32_t)len, 0U};
    [out appendBytes:&c length:sizeof(c)];
    return out;
  }
  NSAttributedString *as = (NSAttributedString *)string;
  NSUInteger len = (as.length < max_u16_len) ? as.length : max_u16_len;
  if (len == 0U) {
    return out;
  }
  NSInteger prev_seg = -2;
  uint32_t prev_style = 0xFFFFFFFFU;
  NSUInteger pos = 0U;
  while (pos < len) {
    NSRange rSeg = NSMakeRange(0, 0);
    NSRange rUnd = NSMakeRange(0, 0);
    NSNumber *segNum = [as attribute:NSMarkedClauseSegmentAttributeName atIndex:pos effectiveRange:&rSeg];
    NSNumber *undNum = [as attribute:NSUnderlineStyleAttributeName atIndex:pos effectiveRange:&rUnd];
    NSUInteger end = len;
    if (rSeg.length > 0 && NSMaxRange(rSeg) < end) {
      end = NSMaxRange(rSeg);
    }
    if (rUnd.length > 0 && NSMaxRange(rUnd) < end) {
      end = NSMaxRange(rUnd);
    }
    if (end <= pos) {
      end = pos + 1U;
    }
    NSInteger seg = (segNum != nil) ? segNum.integerValue : -1;
    NSInteger und = (undNum != nil) ? undNum.integerValue : 0;
    uint32_t style = ((und & 0x0F) >= NSUnderlineStyleThick) ? 1U : 0U;
    NSUInteger count = out.length / sizeof(NbWireClause);
    NbWireClause *arr = (count > 0U) ? (NbWireClause *)out.mutableBytes : NULL;
    if (count > 0U && seg == prev_seg && style == prev_style &&
        arr[count - 1U].start + arr[count - 1U].len == (uint32_t)pos) {
      arr[count - 1U].len += (uint32_t)(end - pos);
    } else {
      NbWireClause c = {(uint32_t)pos, (uint32_t)(end - pos), style};
      [out appendBytes:&c length:sizeof(c)];
      prev_seg = seg;
      prev_style = style;
    }
    pos = end;
  }
  return out;
}

// The resize cursors macOS 15 draws, by API name so that older SDKs and systems keep building and
// running: nil without them.
static NSCursor *nb_nscursor_divider(BOOL column) {
#if defined(__MAC_15_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_15_0
  if (@available(macOS 15.0, *)) {
    return column ? [NSCursor columnResizeCursor] : [NSCursor rowResizeCursor];
  }
#endif
  (void)column;
  return nil;
}

static NSCursor *nb_nscursor_corner(BOOL top_left) {
#if defined(__MAC_15_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_15_0
  if (@available(macOS 15.0, *)) {
    return [NSCursor
        frameResizeCursorFromPosition:top_left ? NSCursorFrameResizePositionTopLeft
                                               : NSCursorFrameResizePositionTopRight
                         inDirections:NSCursorFrameResizeDirectionsAll];
  }
#endif
  (void)top_left;
  return nil;
}

// By CursorKind::code (nb_host_core.h).
static NSCursor *nb_nscursor_for_kind(int32_t cursor_kind) {
  switch (cursor_kind) {
    case 1:
      return [NSCursor IBeamCursor];
    case 2:
      return [NSCursor pointingHandCursor];
    case 3:
      return [NSCursor crosshairCursor];
    case 4:
      return [NSCursor openHandCursor];
    case 5:
      return [NSCursor closedHandCursor];
    case 6:
      return [NSCursor resizeLeftRightCursor];
    case 7:
      return [NSCursor resizeUpDownCursor];
    case 8:
      return nb_nscursor_corner(YES) ?: [NSCursor arrowCursor];
    case 9:
      return nb_nscursor_corner(NO) ?: [NSCursor arrowCursor];
    case 10:
      return nb_nscursor_divider(YES) ?: [NSCursor resizeLeftRightCursor];
    case 11:
      return nb_nscursor_divider(NO) ?: [NSCursor resizeUpDownCursor];
    case 12:
      return [NSCursor operationNotAllowedCursor];
    case 13:
      return [NSCursor dragCopyCursor];
    case 14:
      return [NSCursor dragLinkCursor];
    case 15:
      return [NSCursor contextualMenuCursor];
    default:
      return [NSCursor arrowCursor];
  }
}

static BOOL nb_point_in_valid_drag_rects(NbWindowContext *ctx, NSPoint pt) {
  if (ctx == nil || ctx.dragRects.count == 0 || ctx.dragRectsMetricsGen != ctx.metricsGen) {
    return NO;
  }
  for (NSValue *val in ctx.dragRects) {
    NSRect r = val.rectValue;
    if (NSPointInRect(pt, r)) {
      return YES;
    }
  }
  return NO;
}

static void nb_window_discard_ime_internal(NbWindowContext *ctx) {
  if (ctx == nil) return;
  BOOL was_discarding = ctx.imeDiscardingMarked;
  ctx.imeDiscardingMarked = YES;
  if (ctx.metalView != nil) {
    [[ctx.metalView inputContext] discardMarkedText];
  }
  // SDK NSTextInputContext.h:57-59 explicitly requires the client to clear its own markedRange.
  ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
  ctx.imeDiscardingMarked = was_discarding;
}

static uint8_t nb_wire_button_from_number(NSInteger buttonNumber) {
  return (uint8_t)buttonNumber;
}

static NSPoint nb_event_point(NSView *view, NSEvent *event) {
  NSPoint pt = event.locationInWindow;
  if (event.window && event.window != view.window)
    pt = [view.window convertPointFromScreen:[event.window convertPointToScreen:pt]];
  return [view convertPoint:pt fromView:nil];
}

#include "nb_pointer_lock.inc.m"
#include "nb_promises.inc.m"
#include "nb_export.inc.m"
@implementation NbMetalView

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)acceptsFirstResponder {
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.isInspectorPanel) {
    return NO;
  }
  return !ctx.plane.nativeFocus;
}

- (BOOL)resignFirstResponder {
  if (self.winCtx.plane && self.hasMarkedText) nb_window_discard_ime_internal(self.winCtx);
  return [super resignFirstResponder];
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || event == nil) {
    return NO;
  }
  if (ctx.isInspectorPanel) {
    return YES;
  }
  NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
  return nb_point_in_valid_drag_rects(ctx, pt);
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (self.trackingArea != nil) {
    [self removeTrackingArea:self.trackingArea];
  }
  NbWindowContext *ctx = self.winCtx;
  NSTrackingAreaOptions activeOpt =
      (ctx != nil && ctx.isInspectorPanel) ? NSTrackingActiveAlways : NSTrackingActiveInKeyWindow;
  NSTrackingAreaOptions opts = activeOpt |
                               NSTrackingCursorUpdate |
                               NSTrackingMouseMoved |
                               NSTrackingMouseEnteredAndExited |
                               NSTrackingInVisibleRect;
  self.trackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                   options:opts
                                                     owner:self
                                                  userInfo:nil];
  [self addTrackingArea:self.trackingArea];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
  return context == NSDraggingContextOutsideApplication ? NSDragOperationCopy : NSDragOperationNone;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)op {
  self.dragResult = op == NSDragOperationCopy ? 1 : -1;
  [self.exporting ended:self.dragResult==1];
  self.exporting=nil;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
  (void)sender;
  self.filePaths = nil;
  self.fileTypes = nil;
  NbWindowContext *ctx = self.winCtx;
  if (ctx.fileHover && self.visit) ctx.fileHover((int64_t)(__bridge void *)ctx,0,0,0,self.visit==2 ? -3 : 0);
  self.visit=0;
  self.promise=nil;
  nb_post_wake_if_blocking(ctx.app);
}

- (NSDragOperation)nbFileDropOperation:(id<NSDraggingInfo>)sender {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || !ctx.acceptsFileDrops || sender == nil ||
      (sender.draggingSourceOperationMask & NSDragOperationCopy) == 0) {
    return NSDragOperationNone;
  }
  if (!self.filePaths || self.fileSequence != sender.draggingSequenceNumber) {
    self.fileSequence = sender.draggingSequenceNumber;
    self.promise=nil;
    NSDictionary *opts = @{NSPasteboardURLReadingFileURLsOnlyKey : @YES};
    NSArray *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:opts];
    NSMutableArray *paths = [NSMutableArray array], *types = [NSMutableArray array];
    for (NSURL *url in urls) {
      if (paths.count >= NB_FILE_DROP_MAX_PATHS) break;
      if (![url isKindOfClass:NSURL.class] || !url.path.length) { [paths removeAllObjects]; break; }
      [paths addObject:url.path];
      [types addObject:url.lastPathComponent];
      [types addObject:[UTType typeWithFilenameExtension:url.pathExtension].preferredMIMEType ?: @""];
    }
    self.filePaths = paths;
    self.fileTypes = [[types componentsJoinedByString:@"\0"] dataUsingEncoding:NSUTF8StringEncoding];
    if (ctx.fileHover) {
      NSPasteboard *pb = sender.draggingPasteboard;
      if ([[NSSet setWithArray:pb.types] intersectsSet:[NSSet setWithArray:NSFilePromiseReceiver.readableDraggedTypes]]) {
        NbPromise *p=[NbPromise new];
        p->app=ctx.app;
        p->sources=[pb readObjectsForClasses:@[NSFilePromiseReceiver.class] options:@{}];
        p->types=[NSMutableArray array];
        for (NSFilePromiseReceiver *r in p->sources) {
          if (r.fileTypes.count>128-p->types.count) { [p->types removeAllObjects]; break; }
          [p->types addObjectsFromArray:r.fileTypes];
        }
        if (p->types.count) self.promise=p;
      }
      NSString *value = urls.count ? nil : [pb stringForType:NSPasteboardTypeURL] ?: [pb stringForType:NSPasteboardTypeString];
      if (value.length && value.length <= 32767) {
        self.filePaths = @[value];
        self.fileTypes = [@"text/plain" dataUsingEncoding:NSUTF8StringEncoding];
      }
    }
  }
  if (self.promise && ctx.fileHover) {
    NSPoint pt=[self convertPoint:sender.draggingLocation fromView:nil];
    nb_post_wake_if_blocking(ctx.app);
    int64_t h=(int64_t)(__bridge void *)ctx;
    if (ctx.fileHover(h,pt.x,pt.y,(int64_t)(__bridge void *)self.promise,-1)) {
      if (self.visit==1) ctx.fileHover(h,0,0,0,0);
      self.visit=2;
      return NSDragOperationCopy;
    }
    if (self.visit==2) ctx.fileHover(h,0,0,0,-3);
  }
  self.visit=0;
  if (!self.filePaths.count) return NSDragOperationNone;
  if (ctx.fileHover) {
    NSData *bytes = self.fileTypes;
    nb_post_wake_if_blocking(ctx.app);
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    if (!ctx.fileHover((int64_t)(__bridge void *)ctx, (float)pt.x, (float)pt.y,
                       (int64_t)bytes.bytes, (int32_t)bytes.length)) return NSDragOperationNone;
  }
  self.visit=1;
  return NSDragOperationCopy;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
  return [self nbFileDropOperation:sender];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
  return [self nbFileDropOperation:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
  return [self nbFileDropOperation:sender] != NSDragOperationNone;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
  NbWindowContext *ctx = self.winCtx;
  if ([self nbFileDropOperation:sender] == NSDragOperationNone || ctx.app == nil) {
    return NO;
  }
  NSArray *paths = self.filePaths;
  NbPromise *p=self.visit==2 ? self.promise : nil;
  self.visit=0;
  self.promise=nil;
  self.filePaths=nil;
  if (p) {
    NSPoint pt=[self convertPoint:sender.draggingLocation fromView:nil];
    if (!ctx.fileHover((int64_t)(__bridge void *)ctx,pt.x,pt.y,(int64_t)(__bridge void *)p,-2)) return NO;
    [p start];
    return YES;
  }
  BOOL text = [self.fileTypes isEqualToData:[@"text/plain" dataUsingEncoding:NSUTF8StringEncoding]];
  self.fileTypes = nil;
  NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
  return nb_ledger_push_host_command(
             ctx.app, NB_HOST_CMD_FILES_DROPPED, ctx.windowId, 0ULL, text, (float)pt.x,
             (float)pt.y, 0U, paths, YES) != 0ULL;
}

static void nb_scene_cursor(NbWindowContext *ctx) {
  if (ctx.plane && [ctx.plane nativeHit:[ctx.metalView convertPoint:ctx.nsWindow.mouseLocationOutsideOfEventStream fromView:nil]]) return;
  [nb_nscursor_for_kind(ctx.desiredCursorKind) set];
}

- (void)cursorUpdate:(NSEvent *)event {
  (void)event;
  // H3: never call [super cursorUpdate:], which immediately resets custom cursors to arrowCursor.
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil) {
    nb_scene_cursor(ctx);
  }
}

- (void)leavePointer {
  NbWindowContext *ctx = self.winCtx;
  if (!ctx.pointerInside && !ctx.pendingLeave) return;
  ctx.pointerInside = NO;
  ctx.pendingLeave = ctx.activePointerSeqs.count != 0;
  if (!ctx.pendingLeave && ctx.app != nil) {
    nb_event_append_pointer(ctx.app, ctx.windowId, nb_host_now_ns(), 0U, 1U, 0U, 0U, -1.0f, -1.0f);
  }
}

- (void)mouseEntered:(NSEvent *)event {
  (void)event;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil) {
    ctx.pointerInside = YES;
    ctx.pendingLeave = NO;
    if (ctx.isInspectorPanel || (ctx.nsWindow != nil && ctx.nsWindow.isKeyWindow)) {
      nb_scene_cursor(ctx);
    }
  }
}

- (void)mouseExited:(NSEvent *)event {
  (void)event;
  [self leavePointer];
}

- (CALayer *)makeBackingLayer {
  CAMetalLayer *layer = [CAMetalLayer layer];
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.app != nil && ctx.app.device != nil) {
    layer.device = ctx.app.device;
  }
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  layer.framebufferOnly = (ctx.presentTracker.damage == nil);
  layer.maximumDrawableCount = NB_UPLOAD_RING_SLOTS;
  layer.presentsWithTransaction = NO;
  layer.contentsGravity = kCAGravityTopLeft;
  return layer;
}

- (CAMetalLayer *)metalLayer {
  return (CAMetalLayer *)self.layer;
}

- (void)syncDrawableMetricsAndEmit:(BOOL)emitSignal {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil) return;
  CGFloat scale = (self.window != nil && self.window.backingScaleFactor > 0.0)
                      ? self.window.backingScaleFactor
                      : 1.0;
  NSRect bounds = self.bounds;
  if (ctx.effects.count) {
    NbMaterial m = { .clear = ctx.presentTracker.material.clear };
    BOOL solid = nb_host_prefers_reduced_transparency();
    for (NSNumber *key in ctx.effects) {
      NbBackdrop *b = ctx.effects[key];
      NSRect r = NSIsEmptyRect(b.rect) ? bounds : b.rect;
      NSRect c = NSIntersectionRect(bounds, ctx.singleMaterial ? r : b.clip);
      CGFloat radius = MIN(b.radius, MIN(NSWidth(r), NSHeight(r)) / 2);
      b.frame = [self convertRect:c toView:self.superview];
      b.effect.frame = NSOffsetRect(r, -NSMinX(c), -NSMinY(c));
      b.effect.layer.cornerRadius = radius;
      m.count = MAX(m.count, key.unsignedIntValue + 1);
      m.slots[key.intValue] = (NbRegion){
        {NSMinX(r)*scale, NSMinY(r)*scale, NSMaxX(r)*scale, NSMaxY(r)*scale},
        {NSMinX(c)*scale, NSMinY(c)*scale, NSMaxX(c)*scale, NSMaxY(c)*scale},
        ctx.presentTracker.material.slots[key.intValue].surface, solid ? 1 : b.tint, radius*scale, 0};
    }
    ctx.presentTracker.material = m;
  }
  int32_t w_px = (int32_t)llround(bounds.size.width * scale);
  int32_t h_px = (int32_t)llround(bounds.size.height * scale);
  if (w_px < 1) w_px = 1;
  if (h_px < 1) h_px = 1;

  CAMetalLayer *layer = [self metalLayer];
  if (layer != nil) {
    if (layer.device == nil && ctx.app != nil) {
      layer.device = ctx.app.device;
    }
    layer.contentsScale = scale;
    layer.drawableSize = CGSizeMake((CGFloat)w_px, (CGFloat)h_px);
  }

  BOOL unified = (ctx.nsWindow != nil) &&
                 ((ctx.nsWindow.styleMask & NSWindowStyleMaskFullSizeContentView) != 0);
  float titlebar_h = 0.0f;
  float safe_left = 0.0f;
  float safe_right = 0.0f;
  nb_measure_titlebar_insets(ctx, &titlebar_h, &safe_left, &safe_right);

  BOOL changed = (ctx.widthPx != w_px || ctx.heightPx != h_px ||
                  fabsf(ctx.scaleFactor - (float)scale) > 1e-4f ||
                  ctx.unifiedTitlebar != unified ||
                  fabsf(ctx.titlebarH - titlebar_h) > 1e-3f ||
                  fabsf(ctx.safeLeft - safe_left) > 1e-3f || fabsf(ctx.safeRight - safe_right) > 1e-3f);
  ctx.widthPx = w_px;
  ctx.heightPx = h_px;
  ctx.scaleFactor = (float)scale;
  ctx.unifiedTitlebar = unified;
  ctx.titlebarH = titlebar_h;
  ctx.safeLeft = safe_left;
  ctx.safeRight = safe_right;
  if (changed) {
    ctx.metricsGen += 1U;
    if (ctx.metricsGen == 0U) {
      ctx.metricsGen = 1U;
    }
  }

  if (changed && ctx.inLiveResize) {
    ctx.liveResizeDirty = YES;
  }

  if (emitSignal && (changed || ctx.metricsGen != ctx.lastNotifiedMetricsGen) &&
      ctx.app != nil) {
    ctx.lastNotifiedMetricsGen = ctx.metricsGen;
    // packages/nativebit/engine/events.mbt ViewportChanged decodes arg0=u32 width_px, arg1=f32 height_px, arg2=f32 scale
    nb_event_append_signal(
        ctx.app, ctx.windowId, nb_host_now_ns(), 4U, (uint32_t)w_px, (float)h_px, (float)scale);
    nb_window_emit_origin(ctx);
  }
}

- (void)layout {
  [super layout];
  [self syncDrawableMetricsAndEmit:YES];
}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  [self syncDrawableMetricsAndEmit:YES];
}

- (void)viewDidChangeBackingProperties {
  [super viewDidChangeBackingProperties];
  [self syncDrawableMetricsAndEmit:YES];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  NSAppearanceName match = [self.effectiveAppearance
      bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
  uint32_t is_dark = [match isEqualToString:NSAppearanceNameDarkAqua] ? 1U : 0U;
  nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), 0U, is_dark, 0.0f, 0.0f);
}

- (void)enqueuePointerFromEvent:(NSEvent *)event
                          phase:(uint8_t)phase
                   buttonNumber:(NSInteger)buttonNumber
                   useActiveSeq:(BOOL)useActiveSeq {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  if (buttonNumber < 0 || buttonNumber > 4) return;
  if (nbLocked == ctx && phase == 1U) {
    nb_event_append_pointer(ctx.app, ctx.windowId, nb_host_now_ns(), nbGeneration,
                            1, 0, 0x8000, (float)event.deltaX, (float)event.deltaY);
    return;
  }
  NSPoint pt = nb_event_point(self, event);
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  uint8_t wire_btn = nb_wire_button_from_number(buttonNumber);
  NSNumber *key = @(buttonNumber);
  uint32_t seq_id = 0U;
  if (buttonNumber == 1) {
    if (phase == 0U) {
      // Fresh Secondary Down always clears any prior popup late-Up suppression (never swallows next click).
      ctx.suppressedSecondarySeqId = 0U;
    } else if (phase == 1U) {
      if (ctx.activePointerSeqs[key] == nil && ctx.suppressedSecondarySeqId != 0U) {
        return;
      }
    } else if (phase == 2U) {
      if (ctx.activePointerSeqs[key] == nil && ctx.suppressedSecondarySeqId != 0U) {
        // Suppress strictly this one late Secondary Up from the popup-triggering press.
        ctx.suppressedSecondarySeqId = 0U;
        return;
      }
    }
  }
  if (phase == 0U) { // Down
    seq_id = ctx.app.nextPointerSeqId++;
    if (seq_id == 0U) seq_id = ctx.app.nextPointerSeqId++;
    ctx.activePointerSeqs[key] = @(seq_id);
  } else if (phase == 1U) { // Move / Drag
    seq_id = useActiveSeq ? ctx.activePointerSeqs[key].unsignedIntValue : 0U;
  } else if (phase == 2U || phase == 3U) { // Up or Cancel
    seq_id = ctx.activePointerSeqs[key].unsignedIntValue;
    [ctx.activePointerSeqs removeObjectForKey:key];
  }
  if (buttonNumber == 0 && phase != 1U) self.dragEvent = nil;
  nb_event_append_pointer(
      ctx.app, ctx.windowId, nb_host_now_ns(), seq_id, phase, wire_btn, mods,
      (float)pt.x, (float)pt.y);
  BOOL inside = event.window && event.window != self.window
      ? NSPointInRect(event.locationInWindow, event.window.contentView.bounds) : NSPointInRect(pt, self.bounds);
  if ((phase == 2U || phase == 3U) && (ctx.pendingLeave || !inside)) {
    ctx.pendingLeave = YES;
    [self leavePointer];
  } else if (phase != 2U && !ctx.pendingLeave) {
    ctx.pointerInside = YES;
  }
}

- (void)mouseDown:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil) {
    ctx.swallowingPrimaryGesture = NO;
    // Active IME composition: if TSM consumes the click inside marked text, swallow the gesture.
    if ([self hasMarkedText] && [[self inputContext] handleEvent:event]) {
      ctx.swallowingPrimaryGesture = YES;
      return;
    }
    // H4: Versioned titlebar drag rects — single left click with zero active pointer captures.
    if (ctx.activePointerSeqs.count == 0) {
      NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
      int32_t edge = nb_resize_edge_at_point(ctx, pt);
      if (edge != 0 && (self.window.styleMask & NSWindowStyleMaskResizable) &&
          !(self.window.styleMask & NSWindowStyleMaskFullScreen)) {
        ctx.swallowingPrimaryGesture = YES;
        ctx.resizingEdge = edge;
        ctx.resizeStartScreen = [self.window convertPointToScreen:event.locationInWindow];
        ctx.resizeStartFrame = self.window.frame;
        return;
      }
      if (nb_point_in_valid_drag_rects(ctx, pt)) {
        if (event.clickCount == 2) {
          ctx.swallowingPrimaryGesture = YES;
          NSString *action =
              [[NSUserDefaults standardUserDefaults] stringForKey:@"AppleActionOnDoubleClick"];
          if ([action isEqualToString:@"Minimize"]) {
            [self.window performMiniaturize:nil];
          } else if (![action isEqualToString:@"None"]) {
            [self.window performZoom:nil];
          }
          return;
        }
        if (event.clickCount == 1) {
          ctx.swallowingPrimaryGesture = YES;
          [self.window performWindowDragWithEvent:event];
          return;
        }
      }
    }
  }
  [self enqueuePointerFromEvent:event phase:0U buttonNumber:0 useActiveSeq:YES];
}

- (void)mouseDragged:(NSEvent *)event {
  self.dragEvent = event;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.swallowingPrimaryGesture) {
    if (ctx.resizingEdge != 0) {
      nb_drag_resize_window(ctx, [self.window convertPointToScreen:event.locationInWindow]);
      return;
    }
    if ([self hasMarkedText]) {
      [[self inputContext] handleEvent:event];
    }
    return;
  }
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:0 useActiveSeq:YES];
}

- (void)mouseUp:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.swallowingPrimaryGesture) {
    ctx.resizingEdge = 0;
    ctx.swallowingPrimaryGesture = NO;
    if ([self hasMarkedText]) {
      [[self inputContext] handleEvent:event];
    }
    return;
  }
  [self enqueuePointerFromEvent:event phase:2U buttonNumber:0 useActiveSeq:YES];
}

- (void)rightMouseDown:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:0U buttonNumber:1 useActiveSeq:YES];
}

- (void)rightMouseDragged:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:1 useActiveSeq:YES];
}

- (void)rightMouseUp:(NSEvent *)event {
  [self enqueuePointerFromEvent:event phase:2U buttonNumber:1 useActiveSeq:YES];
}

- (void)otherMouseDown:(NSEvent *)event {
  NSInteger bn = (event.buttonNumber >= 2) ? event.buttonNumber : 2;
  [self enqueuePointerFromEvent:event phase:0U buttonNumber:bn useActiveSeq:YES];
}

- (void)otherMouseDragged:(NSEvent *)event {
  NSInteger bn = (event.buttonNumber >= 2) ? event.buttonNumber : 2;
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:bn useActiveSeq:YES];
}

- (void)otherMouseUp:(NSEvent *)event {
  NSInteger bn = (event.buttonNumber >= 2) ? event.buttonNumber : 2;
  [self enqueuePointerFromEvent:event phase:2U buttonNumber:bn useActiveSeq:YES];
}

- (void)mouseMoved:(NSEvent *)event {
  if (self.winCtx != nil) self.winCtx.cursorHiddenWhileTyping = NO;
  [self enqueuePointerFromEvent:event phase:1U buttonNumber:0 useActiveSeq:NO];
}

// The scroll ledger preserves ordering against clicks and magnification.
- (void)nbTrackpad:(NSEvent *)event pressure:(BOOL)pressure {
  NbWindowContext *ctx = self.winCtx;
  uint8_t phase = nb_scroll_phase_from_ns(event.phase);
  if (!ctx.app || !phase) return;
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  nb_event_append_scroll(ctx.app, ctx.windowId, nb_host_now_ns(), phase, 0, 1,
      pressure ? 0x1000 : 0x2000, p.x, p.y, pressure ? event.stage : 0,
      pressure ? event.pressure : event.rotation);
}
- (void)quickLookWithEvent:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  NSPoint pt = nb_event_point(self, event);
  nb_event_append_scroll(ctx.app, ctx.windowId, nb_host_now_ns(), 0, 0, 1,
                         0x0800, pt.x, pt.y, 0, 0);
}
- (void)rotateWithEvent:(NSEvent *)event { [self nbTrackpad:event pressure:NO]; }
- (void)pressureChangeWithEvent:(NSEvent *)event { [self nbTrackpad:event pressure:YES]; }

- (void)nbMagnify:(NSEvent *)event smart:(BOOL)smart {
  NbWindowContext *ctx = self.winCtx;
  if (!ctx.app) return;
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  float factor = smart ? 1.0f : 1.0f + (float)event.magnification;
  if (!isfinite(factor) || factor <= 0) factor = 1;
  nb_event_append_scroll(ctx.app, ctx.windowId, nb_host_now_ns(),
      smart ? 0 : nb_scroll_phase_from_ns(event.phase), 0, !smart, smart ? 0x4000 : 0x8000,
      (float)p.x, (float)p.y, 0, factor);
}
- (void)magnifyWithEvent:(NSEvent *)event { [self nbMagnify:event smart:NO]; }
- (void)smartMagnifyWithEvent:(NSEvent *)event { [self nbMagnify:event smart:YES]; }

- (void)scrollWheel:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  NSPoint pt = nb_event_point(self, event);
  uint8_t sp = nb_scroll_phase_from_ns(event.phase);
  uint8_t mp = nb_momentum_phase_from_ns(event.momentumPhase);
  uint8_t precise = event.hasPreciseScrollingDeltas ? 1U : 0U;
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  // macOS scrollingDeltaY < 0 moves content upward (increasing scroll_y in Y-down UI).
  float mult = precise ? 1.0f : 32.0f;
  float dx_pt = (float)(-event.scrollingDeltaX) * mult;
  float dy_pt = (float)(-event.scrollingDeltaY) * mult;
  nb_event_append_scroll(
      ctx.app, ctx.windowId, nb_host_now_ns(), sp, mp, precise, mods,
      (float)pt.x, (float)pt.y, dx_pt, dy_pt);
}

static NSString *nb_truncate_unmod_u16(NSString *s) {
  if (s == nil || s.length == 0U) return @"";
  if (s.length <= 1024U) return s;
  NSUInteger ulen = 1024U;
  unichar last_c = [s characterAtIndex:(ulen - 1U)];
  if (last_c >= 0xD800 && last_c <= 0xDBFF) {
    ulen -= 1U;
  }
  return [s substringToIndex:ulen];
}

// P2.7 F3: call charactersByApplyingModifiers: ONCE per real key event, separating wire
// fallback from Cmd+Q authorization (`docs/phase2-batch2-spec.md` §2.1).
NSString *nb_key_base_chars(NSEvent *event, uint16_t mods, BOOL *outTranslatedCommandQ) {
  if (outTranslatedCommandQ != NULL) {
    *outTranslatedCommandQ = NO;
  }
  if (event == nil) {
    return @"";
  }
  BOOL has_cmd = (mods & 8U) != 0U;
  NSEventModifierFlags query_mask = has_cmd ? NSEventModifierFlagCommand : 0;
  NSString *translated = [event charactersByApplyingModifiers:query_mask];
  if (has_cmd && translated != nil && translated.length == 1U) {
    unichar ch = [translated characterAtIndex:0];
    if (ch == 'q' || ch == 'Q') {
      if (outTranslatedCommandQ != NULL) {
        *outTranslatedCommandQ = YES;
      }
    }
  }
  NSString *raw = (translated != nil && translated.length > 0U)
                      ? translated
                      : event.charactersIgnoringModifiers;
  if (raw && !raw.length && event.keyCode < 48) {
    TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
    if (source) {
      CFDataRef data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
      UniChar out[8]; UInt32 dead = 0; UniCharCount count = 0;
      if (data && UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), event.keyCode,
          kUCKeyActionDown, 0, LMGetKbdType(), 0, &dead, 8, &count, out) == noErr && !dead)
        raw = [NSString stringWithCharacters:out length:count];
      CFRelease(source);
    }
  }
  return nb_truncate_unmod_u16(raw);
}

// AppKit routes Command-modified keys through performKeyEquivalent: and drops them with a beep
// instead of calling keyDown: when no main-menu item claims the shortcut. Forwarding unclaimed
// Command chords here lets Runtime handle L2 TextInput A/C/X/V, Cmd+Arrow, and app keymaps.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil || event == nil || event.type != NSEventTypeKeyDown) {
    return NO;
  }
  if (ctx.isInspectorPanel) {
    return NO;
  }
  if ((event.modifierFlags & NSEventModifierFlagCommand) == 0) {
    return NO;
  }
  if (self.window == nil || self.window.firstResponder != self) {
    return NO;
  }
  [self keyDown:event];
  return YES;
}

- (void)keyDown:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  BOOL translated_cmd_q = NO;
  NSString *wire_chars = nb_key_base_chars(event, mods, &translated_cmd_q);
  (void)translated_cmd_q;
  // P3.1: Cmd+Q is routed solely via default NSApplication.mainMenu -> terminate: ->
  // applicationShouldTerminate: -> HostCommand::AppQuitRequested(token) (zero window-local fallback).
  uint8_t kphase = event.isARepeat ? 2U : 0U;
  BOOL composing_before = [self hasMarkedText];
  uint8_t kflags = composing_before ? NB_KEY_FLAG_COMPOSING_BEFORE : 0U;
  if (ctx.imeActive || composing_before) {
    uint64_t seq_before = ctx.hostEditSeq;
    NSUInteger unmod_len = wire_chars.length;
    NSUInteger padded_unmod = ((unmod_len * 2U) + 3U) & ~(NSUInteger)3;
    NSUInteger base_bytes = 16U + 24U + padded_unmod;
    ctx.imeCapturedBudgetRemaining =
        (NB_MAX_EVENT_RECORD_BYTES > base_bytes) ? (NB_MAX_EVENT_RECORD_BYTES - base_bytes) : 0U;
    [ctx.imeCapturedInterps removeAllObjects];
    ctx.imeCapturingKey = YES;
    [self interpretKeyEvents:@[event]];
    ctx.imeCapturingKey = NO;
    ctx.imeCapturedBudgetRemaining = 0U;
    uint64_t edit_seq = (ctx.hostEditSeq > seq_before) ? ctx.hostEditSeq : 0ULL;
    uint64_t gh = nb_event_append_key_with_interps(
        ctx.app, ctx.windowId, nb_host_now_ns(), (uint32_t)event.keyCode, mods,
        kphase, kflags, ctx.imeSessionId, edit_seq, wire_chars,
        ctx.imeCapturedInterps);
    if (edit_seq > 0ULL && gh != 0ULL) {
      nb_record_pending_edit_watermark(ctx, gh, edit_seq);
    }
    [ctx.imeCapturedInterps removeAllObjects];
  } else {
    (void)nb_event_append_key_with_interps(
        ctx.app, ctx.windowId, nb_host_now_ns(), (uint32_t)event.keyCode, mods,
        kphase, 0U, 0U, 0ULL, wire_chars, nil);
  }
}

- (void)flagsChanged:(NSEvent *)event {
  static const NSUInteger masks[] = {NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK,
      NX_DEVICELSHIFTKEYMASK, NSEventModifierFlagCapsLock, NX_DEVICELALTKEYMASK,
      NX_DEVICELCTLKEYMASK, NX_DEVICERSHIFTKEYMASK, NX_DEVICERALTKEYMASK, NX_DEVICERCTLKEYMASK};
  NbWindowContext *ctx = self.winCtx;
  unsigned key = event.keyCode;
  if (!ctx.app || key < 54 || key > 62) return;
  nb_event_append_key(ctx.app, ctx.windowId, nb_host_now_ns(), key,
      nb_modifiers_from_ns(event.modifierFlags), !(event.modifierFlags & masks[key-54]), 0, @"");
}

- (void)keyUp:(NSEvent *)event {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  uint16_t mods = nb_modifiers_from_ns(event.modifierFlags);
  NSString *wire_chars = nb_key_base_chars(event, mods, NULL);
  nb_event_append_key(
      ctx.app, ctx.windowId, nb_host_now_ns(), (uint32_t)event.keyCode, mods,
      1U, [self hasMarkedText] ? 1U : 0U, wire_chars);
}

// Route the responder chain's Edit commands to the same Signal actions as their keys.
- (void)nbEdit:(NSString *)key code:(uint32_t)code redo:(BOOL)redo {
  NbWindowContext *ctx = self.winCtx;
  if (!ctx.app || [self hasMarkedText]) return;
  uint16_t mods = nb_modifiers_from_ns(NSEventModifierFlagCommand | (redo ? NSEventModifierFlagShift : 0));
  for (uint8_t phase = 0; phase <= 1; ++phase)
    nb_event_append_key(ctx.app, ctx.windowId, nb_host_now_ns(), code, mods, phase, 0, key);
}
- (void)undo:(id)sender { (void)sender; [self nbEdit:@"z" code:6 redo:NO]; }
- (void)redo:(id)sender { (void)sender; [self nbEdit:@"z" code:6 redo:YES]; }
- (void)cut:(id)sender { (void)sender; [self nbEdit:@"x" code:7 redo:NO]; }
- (void)copy:(id)sender { (void)sender; [self nbEdit:@"c" code:8 redo:NO]; }
- (void)paste:(id)sender { (void)sender; [self nbEdit:@"v" code:9 redo:NO]; }
- (void)selectAll:(id)sender { (void)sender; [self nbEdit:@"a" code:0 redo:NO]; }

// --- H1: NSTextInputClient with synchronous UTF-16 mirror & zero re-entrancy ---

- (void)nb_emit_or_capture_interp:(NSData *)subRec
                  composingBefore:(BOOL)composingBefore
                   recordEditSeq:(BOOL)recordEditSeq {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil || subRec == nil) return;
  if (ctx.imeCapturingKey) {
    if (subRec.length <= ctx.imeCapturedBudgetRemaining) {
      ctx.imeCapturedBudgetRemaining -= subRec.length;
    } else {
      ctx.imeCapturedBudgetRemaining = 0U;
    }
    [ctx.imeCapturedInterps addObject:subRec];
  } else {
    uint8_t flags = NB_KEY_FLAG_SYNTHETIC_IME_ONLY |
                    (composingBefore ? NB_KEY_FLAG_COMPOSING_BEFORE : 0U);
    uint64_t edit_seq = recordEditSeq ? ctx.hostEditSeq : 0ULL;
    uint64_t gh = nb_event_append_key_with_interps(
        ctx.app, ctx.windowId, nb_host_now_ns(), NB_KEY_CODE_SYNTHETIC_IME, 0U,
        0U, flags, ctx.imeSessionId, edit_seq, @"", @[subRec]);
    if (recordEditSeq && gh != 0ULL) {
      nb_record_pending_edit_watermark(ctx, gh, edit_seq);
    }
  }
}

static void nb_hide_cursor_for_typing(NbWindowContext *ctx) {
  if (ctx == nil || !ctx.imeActive) return;
  ctx.cursorHiddenWhileTyping = YES;
  if (ctx.nsWindow != nil && ctx.nsWindow.isVisible) {
    [NSCursor setHiddenUntilMouseMoves:YES];
  }
}

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.imeDiscardingMarked || !ctx.imeActive) return;
  NSString *str = [string isKindOfClass:[NSAttributedString class]]
                      ? [(NSAttributedString *)string string]
                      : (string != nil ? (NSString *)string : @"");
  if (str.length > (NSUInteger)0x3FFFFFFF) return;
  if (str.length > 0U) nb_hide_cursor_for_typing(ctx);
  BOOL composingBefore = [self hasMarkedText];

  // Normalize replacement range once so host mirror and wire share identical clamped bounds.
  NSRange target = nb_resolve_ime_target_range(ctx, replacementRange);
  int32_t wire_repl_start = -1;
  int32_t wire_repl_len = 0;
  if (replacementRange.location != NSNotFound) {
    wire_repl_start = (target.location <= (NSUInteger)INT32_MAX) ? (int32_t)target.location : INT32_MAX;
    wire_repl_len = (target.length <= (NSUInteger)INT32_MAX) ? (int32_t)target.length : INT32_MAX;
  }

  // Apply the FULL text atomically to the mirror and advance hostEditSeq ONCE.
  // Payloads exceeding the inline budget transfer losslessly via a one-shot SpillRef (tag=4).
  NSUInteger total = str.length;
  [ctx.imeMirrorText replaceCharactersInRange:target withString:str];
  ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
  ctx.imeSelectedRange = NSMakeRange(target.location + total, 0);
  ctx.hostEditSeq += 1ULL;

  NSUInteger padded_u16 = ((total * 2U) + 3U) & ~(NSUInteger)3;
  NSUInteger inline_sub_len = 16U + padded_u16;
  BOOL can_inline = (total <= 28000U && inline_sub_len <= 56000U);
  if (can_inline && ctx.imeCapturingKey) {
    // Keep 4096B headroom so multiple callbacks in one keyDown: stay in a single atomic Key record.
    can_inline = (inline_sub_len + 4096U <= ctx.imeCapturedBudgetRemaining);
  }
  NSData *sub = nil;
  if (can_inline) {
    sub = nb_encode_interp_insert_text(wire_repl_start, wire_repl_len, str);
  } else {
    uint64_t sid = nb_store_ime_spill(
        ctx.app, 0, ctx.windowId, ctx.imeSessionId, wire_repl_start, wire_repl_len, 0, 0, str, nil);
    sub = nb_encode_interp_spill_ref(sid);
  }
  [self nb_emit_or_capture_interp:sub composingBefore:composingBefore recordEditSeq:YES];
}

- (void)doCommandBySelector:(SEL)selector {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.imeDiscardingMarked || !ctx.imeActive) return;
  uint32_t code = nb_selector_code_from_sel(selector);
  if (code == 0U) {
    // Drop noop: and unknown selectors individually without discarding sibling interps.
    return;
  }
  NSData *sub = nb_encode_interp_selector(code);
  [self nb_emit_or_capture_interp:sub composingBefore:[self hasMarkedText] recordEditSeq:NO];
}

- (void)setMarkedText:(id)string
        selectedRange:(NSRange)selectedRange
     replacementRange:(NSRange)replacementRange {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.imeDiscardingMarked || !ctx.imeActive) return;
  NSString *str = [string isKindOfClass:[NSAttributedString class]]
                      ? [(NSAttributedString *)string string]
                      : (string != nil ? (NSString *)string : @"");
  if (str.length > (NSUInteger)0x3FFFFFFF) return;
  if (str.length > 0U) nb_hide_cursor_for_typing(ctx);
  BOOL composingBefore = [self hasMarkedText];

  // Normalize replacement & relative selection ranges ONCE and share identically across mirror & wire.
  NSRange target = nb_resolve_ime_target_range(ctx, replacementRange);
  int32_t wire_repl_start = -1;
  int32_t wire_repl_len = 0;
  if (replacementRange.location != NSNotFound) {
    wire_repl_start = (target.location <= (NSUInteger)INT32_MAX) ? (int32_t)target.location : INT32_MAX;
    wire_repl_len = (target.length <= (NSUInteger)INT32_MAX) ? (int32_t)target.length : INT32_MAX;
  }

  [ctx.imeMirrorText replaceCharactersInRange:target withString:str];
  int32_t wire_sel_start = 0;
  int32_t wire_sel_len = 0;
  if (str.length == 0) {
    ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
    ctx.imeSelectedRange = NSMakeRange(target.location, 0);
  } else {
    ctx.imeMarkedRange = NSMakeRange(target.location, str.length);
    NSRange aligned_rel;
    if (selectedRange.location == NSNotFound) {
      aligned_rel = NSMakeRange(str.length, 0);
    } else {
      NSUInteger rel_s = (selectedRange.location > str.length) ? str.length : selectedRange.location;
      NSUInteger rel_e = (selectedRange.length > str.length - rel_s) ? str.length : (rel_s + selectedRange.length);
      aligned_rel = nb_align_surrogate_range(str, rel_s, rel_e);
    }
    ctx.imeSelectedRange = NSMakeRange(target.location + aligned_rel.location, aligned_rel.length);
    wire_sel_start = (int32_t)aligned_rel.location;
    wire_sel_len = (int32_t)aligned_rel.length;
  }
  ctx.hostEditSeq += 1ULL;

  // Extract ALL clauses losslessly; spill via one-shot SpillRef (tag=4) when text or clauses
  // exceed the inline uint16 sub-record budget so neither text nor clause styles are ever lost.
  NSData *clausesData = nb_extract_marked_clauses_all(string, str.length);
  NSUInteger clause_count_full = clausesData.length / sizeof(NbWireClause);
  if (clause_count_full > (NSUInteger)0x1FFFFFFF) {
    clause_count_full = (NSUInteger)0x1FFFFFFF;
  }
  NSUInteger padded_u16 = ((str.length * 2U) + 3U) & ~(NSUInteger)3;
  NSUInteger inline_sub_len = 24U + padded_u16 + clause_count_full * 12U;
  BOOL can_inline =
      (str.length <= 28000U && clause_count_full <= 256U && inline_sub_len <= 56000U);
  if (can_inline && ctx.imeCapturingKey) {
    can_inline = (inline_sub_len + 4096U <= ctx.imeCapturedBudgetRemaining);
  }
  NSData *sub = nil;
  if (can_inline) {
    sub = nb_encode_interp_set_marked(
        wire_repl_start,
        wire_repl_len,
        wire_sel_start,
        wire_sel_len,
        str,
        (const NbWireClause *)clausesData.bytes,
        (uint32_t)clause_count_full);
  } else {
    uint64_t sid = nb_store_ime_spill(
        ctx.app,
        2,
        ctx.windowId,
        ctx.imeSessionId,
        wire_repl_start,
        wire_repl_len,
        wire_sel_start,
        wire_sel_len,
        str,
        clausesData);
    sub = nb_encode_interp_spill_ref(sid);
  }
  [self nb_emit_or_capture_interp:sub composingBefore:composingBefore recordEditSeq:YES];
}

- (void)unmarkText {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.imeDiscardingMarked || !ctx.imeActive) return;
  BOOL composingBefore = [self hasMarkedText];
  if (ctx.imeMarkedRange.location != NSNotFound) {
    NSUInteger end_pos = ctx.imeMarkedRange.location + ctx.imeMarkedRange.length;
    if (end_pos > ctx.imeMirrorText.length) {
      end_pos = ctx.imeMirrorText.length;
    }
    ctx.imeSelectedRange = NSMakeRange(end_pos, 0);
  }
  ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
  ctx.hostEditSeq += 1ULL;
  NSData *sub = nb_encode_interp_unmark();
  [self nb_emit_or_capture_interp:sub composingBefore:composingBefore recordEditSeq:YES];
}

- (NSRange)selectedRange {
  NbWindowContext *ctx = self.winCtx;
  return (ctx != nil) ? ctx.imeSelectedRange : NSMakeRange(0, 0);
}

- (NSRange)markedRange {
  NbWindowContext *ctx = self.winCtx;
  return (ctx != nil) ? ctx.imeMarkedRange : NSMakeRange(NSNotFound, 0);
}

- (BOOL)hasMarkedText {
  NbWindowContext *ctx = self.winCtx;
  return (ctx != nil && ctx.imeMarkedRange.location != NSNotFound && ctx.imeMarkedRange.length > 0);
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range
                                                actualRange:(NSRangePointer)actualRange {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || range.location == NSNotFound || ctx.imeMirrorText.length == 0) {
    if (actualRange != NULL) *actualRange = NSMakeRange(NSNotFound, 0);
    return nil;
  }
  NSUInteger len = ctx.imeMirrorText.length;
  if (range.location >= len) {
    if (actualRange != NULL) *actualRange = NSMakeRange(NSNotFound, 0);
    return nil;
  }
  NSUInteger end = (range.length > len - range.location) ? len : (range.location + range.length);
  NSRange clamped = nb_align_surrogate_range(ctx.imeMirrorText, range.location, end);
  if (clamped.length == 0) {
    if (actualRange != NULL) *actualRange = NSMakeRange(NSNotFound, 0);
    return nil;
  }
  if (actualRange != NULL) {
    *actualRange = clamped;
  }
  NSString *sub = [ctx.imeMirrorText substringWithRange:clamped];
  return [[NSAttributedString alloc] initWithString:sub];
}

- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText {
  return @[NSMarkedClauseSegmentAttributeName, NSUnderlineStyleAttributeName];
}

- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
  (void)range;
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || self.window == nil || !ctx.imeGeometryValid ||
      ctx.imeGeometrySessionId != ctx.imeSessionId || ctx.imeCaretUtf16 == NSNotFound ||
      ctx.imeCaretUtf16 > ctx.imeMirrorText.length) {
    if (actualRange != NULL) {
      *actualRange = NSMakeRange(NSNotFound, 0);
    }
    return NSZeroRect;
  }
  if (actualRange != NULL) {
    // Atomically report the zero-length caret offset matching the published caretRect.
    *actualRange = NSMakeRange(ctx.imeCaretUtf16, 0);
  }
  NSRect winRect = [self convertRect:ctx.imeCaretRectPt toView:nil];
  return [self.window convertRectToScreen:winRect];
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point {
  (void)point;
  return NSNotFound;
}

@end

// --- P3.1: IME-safe MainMenu, Non-modal Quit Delegate, and Per-Screen ProMotion CADisplayLink ---

@interface NbMainMenu : NSMenu
@property(nonatomic, weak) NSMenu *services;
@property(nonatomic, weak) NSMenu *windows;
@end

@implementation NbMainMenu
- (BOOL)performKeyEquivalent:(NSEvent *)event {
  NSWindow *kw = [NSApp keyWindow];
  NSResponder *fr = kw.firstResponder;
  if ([fr conformsToProtocol:@protocol(NSTextInputClient)]) {
    id<NSTextInputClient> client = (id<NSTextInputClient>)fr;
    if ([client hasMarkedText]) {
      return NO;
    }
  }
  return [super performKeyEquivalent:event];
}
@end

// Register these only when the validated, possibly deferred menu becomes live.
static void nb_set_main_menu(NSMenu *menu) {
  NbMainMenu *main = (NbMainMenu *)menu;
  NSApp.mainMenu = menu;
  NSApp.servicesMenu = main.services;
  NSApp.windowsMenu = main.windows;
}

@interface NbAppDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, weak) NbAppContext *app;
@property(nonatomic) NSAppleEventManagerSuspensionID quitReply;
- (void)answerQuit:(BOOL)accepted;
@end

@implementation NbAppDelegate
- (void)applicationDidChangeScreenParameters:(NSNotification *)note {
  (void)note;
  nb_post_wake_if_blocking(self.app);
}
- (void)answerQuit:(BOOL)accepted {
  NSAppleEventManagerSuspensionID sid = self.quitReply;
  if (!sid) return;
  self.quitReply = 0;
  NSAppleEventManager *manager = NSAppleEventManager.sharedAppleEventManager;
  NSAppleEventDescriptor *reply = [manager replyAppleEventForSuspensionID:sid];
  if (reply.descriptorType != typeNull) {
    // AppKit may already have written the error for NSTerminateCancel.
    if (accepted) [reply removeParamDescriptorWithKeyword:keyErrorNumber];
    else [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithInt32:userCanceledErr]
                        forKeyword:keyErrorNumber];
  }
  [manager resumeWithSuspensionID:sid];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
  (void)sender;
  NbAppContext *app = self.app;
  if (app == nil) {
    return NSTerminateNow;
  }
  if (app.authorizedQuitToken != 0ULL && app.authorizedQuitToken == app.pendingQuitToken) {
    app.authorizedQuitToken = 0ULL;
    app.pendingQuitToken = 0ULL;
    return NSTerminateNow;
  }
  if (app.pendingQuitToken == 0ULL) {
    uint64_t tok = app.nextQuitToken + 1ULL;
    if (tok == 0ULL) tok = 1ULL;
    app.nextQuitToken = tok;
    uint64_t h = nb_ledger_push_host_command(
        app, NB_HOST_CMD_APP_QUIT_REQUESTED, 0U, tok, 0U, 0.0f, 0.0f, 0U, nil, YES);
    if (h != 0ULL) {
      app.pendingQuitToken = tok;
    }
  }
  // The first event can join a pending Cmd+Q. AppKit cancels any further events.
  if (app.pendingQuitToken && !self.quitReply) {
    NSAppleEventManager *manager = NSAppleEventManager.sharedAppleEventManager;
    NSAppleEventDescriptor *event = manager.currentAppleEvent;
    if (event.eventClass == kCoreEventClass && event.eventID == kAEQuitApplication) {
      switch ([event paramDescriptorForKeyword:kAEQuitReason].enumCodeValue) {
        case kAELogOut: case kAEReallyLogOut: app.quitReason = 1; break;
        case kAEShutDown: app.quitReason = 2; break;
        case kAERestart: app.quitReason = 3; break;
        default: app.quitReason = 0;
      }
      self.quitReply = [manager suspendCurrentAppleEvent];
    }
  }
  // Never return NSTerminateLater (enters NSModalPanelRunLoopMode inside sendEvent: -> deadlock).
  return NSTerminateCancel;
}
@end

@interface NbDisplayLinkEntry : NSObject
@property(nonatomic, weak) NbAppContext *app;
@property(nonatomic, assign) uint32_t displayId;
@property(nonatomic, assign) uint64_t generation;
@property(nonatomic, assign) uint64_t displayTickSerial;
@property(nonatomic, strong) id displayLink; // CADisplayLink on macOS 14+
- (void)onDisplayLink:(id)sender;
@end

@implementation NbDisplayLinkEntry
- (void)onDisplayLink:(id)sender {
  (void)sender;
  NbAppContext *app = self.app;
  if (app == nil) return;
  BOOL shouldWake = NO;
  os_unfair_lock_lock(&app->_lock);
  NbDisplayLinkEntry *cur = (NbDisplayLinkEntry *)app.displayLinks[@(self.displayId)];
  if (cur == self && cur.generation == self.generation) {
    cur.displayTickSerial += 1ULL;
    app.pendingDisplaySerial += 1ULL;
    if (app.pumpBlocking) {
      app.pumpBlocking = NO;
      shouldWake = YES;
    }
  }
  os_unfair_lock_unlock(&app->_lock);
  if (shouldWake) {
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                       location:NSZeroPoint
                                  modifierFlags:0
                                      timestamp:0
                                   windowNumber:0
                                        context:nil
                                        subtype:NB_WAKE_EVENT_SUBTYPE
                                          data1:0
                                          data2:0];
    if (wake != nil) {
      [NSApp postEvent:wake atStart:NO];
    }
  }
}
@end

static uint32_t nb_screen_display_id(NSScreen *screen) {
  if (screen == nil) return 0U;
  NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
  return (num != nil) ? num.unsignedIntValue : 0U;
}

static void nb_invalidate_all_display_links(NbAppContext *app) {
  if (app == nil) return;
  NSArray *entries = nil;
  os_unfair_lock_lock(&app->_lock);
  entries = [app.displayLinks.allValues copy];
  [app.displayLinks removeAllObjects];
  os_unfair_lock_unlock(&app->_lock);
  for (NbDisplayLinkEntry *entry in entries) {
    if (@available(macOS 14.0, *)) {
      CADisplayLink *dl = (CADisplayLink *)entry.displayLink;
      if (dl != nil) {
        [dl invalidate];
      }
    }
    entry.displayLink = nil;
  }
}

static void nb_reconcile_display_links(NbAppContext *app) {
  if (app == nil) return;
  if (@available(macOS 14.0, *)) {
    NSMutableDictionary<NSNumber *, NSScreen *> *needed = [NSMutableDictionary dictionary];
    for (NbWindowContext *w in app.windows.allValues) {
      if (w.frameDemandActive && w.nsWindow != nil) {
        NSScreen *sc = w.nsWindow.screen ?: [NSScreen mainScreen];
        uint32_t did = nb_screen_display_id(sc);
        if (sc != nil && did != 0U) {
          needed[@(did)] = sc;
        }
      }
    }
    NSMutableArray<NbDisplayLinkEntry *> *toInvalidate = [NSMutableArray array];
    os_unfair_lock_lock(&app->_lock);
    NSArray<NSNumber *> *existingKeys = [app.displayLinks.allKeys copy];
    for (NSNumber *k in existingKeys) {
      if (needed[k] == nil) {
        NbDisplayLinkEntry *e = (NbDisplayLinkEntry *)app.displayLinks[k];
        if (e != nil) {
          [toInvalidate addObject:e];
        }
        [app.displayLinks removeObjectForKey:k];
      }
    }
    os_unfair_lock_unlock(&app->_lock);
    for (NbDisplayLinkEntry *e in toInvalidate) {
      CADisplayLink *dl = (CADisplayLink *)e.displayLink;
      if (dl != nil) {
        [dl invalidate];
      }
      e.displayLink = nil;
    }
    for (NSNumber *k in needed) {
      os_unfair_lock_lock(&app->_lock);
      BOOL exists = (app.displayLinks[k] != nil);
      os_unfair_lock_unlock(&app->_lock);
      if (exists) {
        continue;
      }
      NSScreen *sc = needed[k];
      NbDisplayLinkEntry *entry = [[NbDisplayLinkEntry alloc] init];
      entry.app = app;
      entry.displayId = k.unsignedIntValue;
      CADisplayLink *dl = [sc displayLinkWithTarget:entry selector:@selector(onDisplayLink:)];
      if (dl == nil) {
        continue;
      }
      os_unfair_lock_lock(&app->_lock);
      app.nextDisplayLinkGen += 1ULL;
      entry.generation = app.nextDisplayLinkGen;
      entry.displayLink = dl;
      app.displayLinks[k] = entry;
      os_unfair_lock_unlock(&app->_lock);
      [dl addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSDefaultRunLoopMode];
    }
  }
}

static void nb_live_resize_begin(NbWindowContext *ctx) {
  if (ctx == nil || ctx.app == nil || ctx.inLiveResize) {
    return;
  }
  NbAppContext *app = ctx.app;
  ctx.inLiveResize = YES;
  ctx.liveResizeDirty = YES;
  ctx.liveResizeLastSubmit = -1;
  // P3.1 deterministic multi-window governance: disable liveResize trampoline whenever
  // >= 2 windows are alive or native menu tracking is active; Metal stretches the last
  // Accepted drawable via kCAGravityResize and refreshes immediately on mouse-up.
  BOOL allowTrampoline = (app.windows.count < 2U) && !app.inMenuTracking;
  ctx.liveResizeTrampolineActive = allowTrampoline;
  CAMetalLayer *layer = [ctx.metalView metalLayer];
  if (layer != nil) {
    layer.presentsWithTransaction = allowTrampoline || ctx.plane != nil;
    layer.contentsGravity = (allowTrampoline || ctx.plane) ? kCAGravityTopLeft : kCAGravityResize;
  }
  if (!allowTrampoline) {
    return;
  }
  app.liveResizeActiveCount += 1;
  if (app.liveResizeObserver == NULL) {
    __weak NbAppContext *weakApp = app;
    CFRunLoopObserverRef obs = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault,
        kCFRunLoopBeforeWaiting,
        true,
        0, // Execute before CoreAnimation's CA::Transaction::commit (order 2000000)
        ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
          (void)observer;
          (void)activity;
          NbAppContext *strongApp = weakApp;
          if (strongApp == nil || g_nb_in_live_resize_tick ||
              strongApp.liveResizeCallback == NULL ||
              strongApp.windows.count >= 2U || strongApp.inMenuTracking) {
            return;
          }
          NSMutableArray<NbWindowContext *> *dirtyWins = [NSMutableArray array];
          for (NbWindowContext *w in strongApp.windows.allValues) {
            if (w.inLiveResize && w.liveResizeTrampolineActive && w.liveResizeDirty) {
              w.liveResizeLastSubmit = -1;
              w.liveResizeFrameRequested = NO;
              [dirtyWins addObject:w];
            }
          }
          if (dirtyWins.count == 0) {
            return;
          }
          NSUInteger before_ev_len = strongApp.dispatchLedger.length;
          int64_t app_handle = (int64_t)(uintptr_t)(__bridge void *)strongApp;
          g_nb_in_live_resize_tick = YES;
          strongApp.liveResizeCallback(app_handle);
          g_nb_in_live_resize_tick = NO;
          NSUInteger after_ev_len = strongApp.dispatchLedger.length;
          BOOL has_more_events = (after_ev_len > 0 && after_ev_len < before_ev_len);

          BOOL needRetryTimer = NO;
          for (NbWindowContext *w in dirtyWins) {
            if (!w.inLiveResize) {
              continue;
            }
            if (w.liveResizeFrameRequested || has_more_events ||
                w.liveResizeLastSubmit == NB_SUBMIT_RETRY ||
                w.liveResizeLastSubmit == NB_SUBMIT_NEED_FULL ||
                w.liveResizeLastSubmit == NB_SUBMIT_NEED_RESHAPE) {
              needRetryTimer = YES;
            } else {
              w.liveResizeDirty = NO;
            }
          }
          if (needRetryTimer && strongApp.liveResizeRetryTimer == nil &&
              strongApp.liveResizeActiveCount > 0) {
            NSTimer *t = [NSTimer timerWithTimeInterval:0.008
                                                repeats:NO
                                                  block:^(NSTimer *timer) {
                                                    (void)timer;
                                                    NbAppContext *a = weakApp;
                                                    if (a != nil) {
                                                      a.liveResizeRetryTimer = nil;
                                                    }
                                                  }];
            strongApp.liveResizeRetryTimer = t;
            [[NSRunLoop mainRunLoop] addTimer:t forMode:NSEventTrackingRunLoopMode];
          }
        });
    if (obs != NULL) {
      app.liveResizeObserver = obs;
      CFRunLoopAddObserver(
          CFRunLoopGetMain(), obs, (__bridge CFStringRef)NSEventTrackingRunLoopMode);
    }
  }
}

static void nb_live_resize_end(NbWindowContext *ctx) {
  if (ctx == nil || !ctx.inLiveResize) {
    return;
  }
  BOOL wasTrampoline = ctx.liveResizeTrampolineActive;
  ctx.inLiveResize = NO;
  ctx.liveResizeTrampolineActive = NO;
  ctx.liveResizeDirty = NO;
  ctx.liveResizeLastSubmit = -1;
  CAMetalLayer *layer = [ctx.metalView metalLayer];
  if (layer != nil) {
    layer.presentsWithTransaction = ctx.plane != nil;
    layer.contentsGravity = kCAGravityTopLeft;
  }
  NbAppContext *app = ctx.app;
  if (wasTrampoline && app != nil) {
    if (app.liveResizeActiveCount > 0) {
      app.liveResizeActiveCount -= 1;
    }
    if (app.liveResizeActiveCount == 0) {
      if (app.liveResizeRetryTimer != nil) {
        [app.liveResizeRetryTimer invalidate];
        app.liveResizeRetryTimer = nil;
      }
      if (app.liveResizeObserver != NULL) {
        CFRunLoopObserverInvalidate(app.liveResizeObserver);
        CFRelease(app.liveResizeObserver);
        app.liveResizeObserver = NULL;
      }
    }
  }
  if (!wasTrampoline && ctx.metalView != nil && ctx.windowInitialized) {
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
  nb_ax_flush_deferred_notifications(ctx);
}

static void nb_install_main_menu_for_window(NbWindowContext *ctx);

static void nb_window_present_first_exposure(NbWindowContext *ctx);

static BOOL nb_window_has_presented(NbWindowContext *ctx) {
  NbPresentTracker *tracker = ctx.presentTracker;
  if (tracker == nil) {
    return YES;
  }
  os_unfair_lock_lock(&tracker->_lock);
  BOOL presented = tracker.presentCount > 0ULL;
  os_unfair_lock_unlock(&tracker->_lock);
  return presented;
}

#include "nb_popup_macos.inc.m"

// Reports the window's content origin in screen points (top-left, y down) as
// HostSignal 6 (WindowMoved) whenever it changes, for dock tear-off coordinates.
// `contentRectForFrameRect:` already works in screen coordinates.
static void nb_window_emit_origin(NbWindowContext *ctx) {
  if (ctx == nil || ctx.app == nil || ctx.nsWindow == nil) return;
  NSRect screenRect = [ctx.nsWindow contentRectForFrameRect:[ctx.nsWindow frame]];
  NSArray<NSScreen *> *screens = [NSScreen screens];
  CGFloat primaryH = screens.count > 0 ? NSMaxY(screens[0].frame) : 0.0;
  float x = (float)screenRect.origin.x;
  float y = (float)(primaryH - NSMaxY(screenRect));
  if (ctx.originValid && fabsf(ctx.originXPt - x) < 0.01f && fabsf(ctx.originYPt - y) < 0.01f) {
    return;
  }
  ctx.originXPt = x;
  ctx.originYPt = y;
  ctx.originValid = YES;
  uint32_t bits = 0;
  memcpy(&bits, &x, sizeof(bits));
  nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), 6U, bits, y, 0.0f);
}

@implementation NbWindowDelegate
- (void)windowDidMove:(NSNotification *)n {
  (void)n;
  nb_window_emit_origin(self.winCtx);
  nb_post_wake_if_blocking(self.winCtx.app);
}
- (void)windowDidMiniaturize:(NSNotification *)n { (void)n; nb_post_wake_if_blocking(self.winCtx.app); }
- (void)windowDidDeminiaturize:(NSNotification *)n { (void)n; nb_post_wake_if_blocking(self.winCtx.app); }

- (void)windowWillStartLiveResize:(NSNotification *)notification {
  (void)notification;
  nb_live_resize_begin(self.winCtx);
}

- (void)windowDidEndLiveResize:(NSNotification *)notification {
  (void)notification;
  nb_live_resize_end(self.winCtx);
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
  (void)sender;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.app != nil) {
    nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), 1U, 0U, 0.0f, 0.0f);
  }
  // Never destroy NSWindow behind MoonBit's back; MoonBit handles CloseRequested cleanly.
  return NO;
}

- (void)windowDidResize:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.metalView != nil) {
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
}

- (void)windowDidChangeBackingProperties:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.metalView != nil) {
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
}

- (void)windowDidChangeOcclusionState:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil || ctx.nsWindow == nil) return;
  BOOL visible = (ctx.nsWindow.occlusionState & NSWindowOcclusionStateVisible) != 0;
  if (visible) {
    nb_window_present_first_exposure(ctx);
  }
  if (!visible) [ctx.metalView leavePointer];
  uint32_t skind = visible ? 3U : 2U; // 3=WindowExposed, 2=WindowOccluded
  nb_event_append_signal(ctx.app, ctx.windowId, nb_host_now_ns(), skind, 0U, 0.0f, 0.0f);
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ctx.app == nil) return;
  if (!ctx.isInspectorPanel) {
    ctx.app.lastKeyPeerWindowId = ctx.windowId;
    nb_install_main_menu_for_window(ctx);
  }
  nb_event_append_signal_ex(ctx.app, ctx.windowId, nb_host_now_ns(), 5U, 1U, 0.0f, 0.0f, YES);
}

- (void)windowWillClose:(NSNotification *)notification {
  (void)notification;
  nb_unlock(self.winCtx, NO);
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.activeContextMenu != nil) {
    [ctx.activeContextMenu cancelTracking];
    ctx.activeContextMenu = nil;
  }
}

- (void)windowDidResignKey:(NSNotification *)notification {
  (void)notification;
  nb_unlock(self.winCtx, NO);
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil) return;
  ctx.swallowingPrimaryGesture = NO;
  if (ctx.app == nil) return;
  if (ctx.activePointerSeqs.count > 0) {
    NSArray<NSNumber *> *keys =
        [ctx.activePointerSeqs.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber *k in keys) {
      uint32_t seq = ctx.activePointerSeqs[k].unsignedIntValue;
      if (seq != 0U) {
        uint8_t wire_btn = nb_wire_button_from_number(k.integerValue);
        nb_event_append_pointer(
            ctx.app, ctx.windowId, nb_host_now_ns(), seq, 3U, wire_btn, 0U, 0.0f, 0.0f);
      }
    }
    [ctx.activePointerSeqs removeAllObjects];
  }
  [ctx.metalView leavePointer];
  // Always notify Runtime of key-window loss and enforce focus barrier before any later keyDown.
  nb_event_append_signal_ex(ctx.app, ctx.windowId, nb_host_now_ns(), 5U, 0U, 0.0f, 0.0f, YES);
}

- (void)windowDidChangeScreen:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.app != nil) {
    nb_reconcile_display_links(ctx.app);
  }
}

- (void)windowDidEnterFullScreen:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.metalView != nil) {
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
}

- (void)windowDidExitFullScreen:(NSNotification *)notification {
  (void)notification;
  NbWindowContext *ctx = self.winCtx;
  if (ctx != nil && ctx.metalView != nil) {
    nb_apply_traffic_light_position(ctx);
    [ctx.metalView syncDrawableMetricsAndEmit:YES];
  }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
  if (context == kNbTitlebarKVOContext) {
    NbWindowContext *ctx = self.winCtx;
    if (ctx != nil && ctx.metalView != nil && ctx.windowInitialized) {
      [ctx.metalView syncDrawableMetricsAndEmit:YES];
    }
    return;
  }
  [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

@end

static void nb_flush_pending_menus_after_tracking(NbAppContext *app);
static void nb_dialog_cancel_for_window_destroy(NbAppContext *app, NbWindowContext *ctx);
static void nb_dialog_cleanup_all_on_app_destroy(NbAppContext *app);

@interface NbMenuItemMeta : NSObject
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint64_t menuRevision;
@property(nonatomic, assign) uint32_t itemId;
@property(nonatomic, assign) BOOL isContextMenu;
@end

@implementation NbMenuItemMeta
@end

@interface NbMenuTarget : NSObject
@property(nonatomic, weak) NbAppContext *app;
- (void)onMenuItem:(id)sender;
@end

@implementation NbMenuTarget
- (void)onMenuItem:(id)sender {
  NbAppContext *app = self.app;
  if (app == nil || ![sender isKindOfClass:[NSMenuItem class]]) return;
  NSMenuItem *item = (NSMenuItem *)sender;
  id rep = item.representedObject;
  if (![rep isKindOfClass:[NbMenuItemMeta class]]) return;
  NbMenuItemMeta *meta = (NbMenuItemMeta *)rep;
  if (meta.windowId != 0U && app.windows[@(meta.windowId)] == nil) {
    return;
  }
  // Enqueue into the 64-bit sequenced dispatch ledger with focus barrier (never call MoonBit synchronously).
  (void)nb_ledger_push_host_command(
      app, NB_HOST_CMD_MENU_COMMAND, meta.windowId, meta.menuRevision, meta.itemId,
      0.0f, 0.0f, 0U, nil, YES);
}
@end

BOOL nb_bootstrap_nsapp_if_needed(NbAppContext *app) {
  if (app == nil) {
    return NO;
  }
  // Enforce single foreground AppKit pump owner per process (offscreen contexts never call this).
  NbAppContext *existingOwner = g_nb_foreground_app;
  if (existingOwner != nil && existingOwner != app) {
    return NO;
  }
  if (app.appBootstrapped) {
    return YES;
  }
  g_nb_foreground_app = app;
  app.ownsForegroundPump = YES;

  NSApplication *nsapp = [NSApplication sharedApplication];
  if ([NSBundle.mainBundle.infoDictionary[@"LSUIElement"] boolValue])
    [nsapp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  else [nsapp setActivationPolicy:NSApplicationActivationPolicyRegular];

  NbAppDelegate *del = [[NbAppDelegate alloc] init];
  del.app = app;
  app.appDelegate = del;
  nsapp.delegate = del;

  NbMenuTarget *mTarget = [[NbMenuTarget alloc] init];
  mTarget.app = app;
  app.menuTarget = mTarget;

  // Minimal default menu bar with App -> Quit (Cmd+Q -> terminate:) so Cmd+Q routes exclusively
  // through applicationShouldTerminate: -> non-modal quit-token handshake.
  NbMainMenu *mainMenu = [[NbMainMenu alloc] initWithTitle:@"MainMenu"];
  mainMenu.autoenablesItems = NO;
  NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"NativeBit" action:nil keyEquivalent:@""];
  NSMenu *appSub = [[NSMenu alloc] initWithTitle:@"NativeBit"];
  appSub.autoenablesItems = NO;
  NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit NativeBit"
                                                    action:@selector(terminate:)
                                             keyEquivalent:@"q"];
  quitItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
  [appSub addItem:quitItem];
  [appItem setSubmenu:appSub];
  [mainMenu addItem:appItem];
  app.defaultMainMenu = mainMenu;
  nsapp.mainMenu = mainMenu;

  [nsapp finishLaunching];
  // Wire AppKit menu tracking notifications so liveResize trampoline deterministically stands down
  // whenever any native menu (main menu or context menu) is actively tracking.
  __weak NbAppContext *weakApp = app;
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  app.menuBeginObserver = [nc addObserverForName:NSMenuDidBeginTrackingNotification
                                          object:nil
                                           queue:nil
                                      usingBlock:^(NSNotification *n) {
                                        (void)n;
                                        NbAppContext *a = weakApp;
                                        if (a != nil) {
                                          a.menuTrackingDepth += 1;
                                          a.inMenuTracking = YES;
                                        }
                                      }];
  app.menuEndObserver = [nc addObserverForName:NSMenuDidEndTrackingNotification
                                        object:nil
                                         queue:nil
                                    usingBlock:^(NSNotification *n) {
                                      (void)n;
                                      NbAppContext *a = weakApp;
                                      if (a != nil) {
                                        if (a.menuTrackingDepth > 0) {
                                          a.menuTrackingDepth -= 1;
                                        }
                                        a.inMenuTracking = (a.menuTrackingDepth > 0);
                                        if (!a.inMenuTracking) {
                                          nb_flush_pending_menus_after_tracking(a);
                                        }
                                      }
                                    }];
  app.appBootstrapped = YES;
  return YES;
}

int32_t nb_host_prepare_pump(int64_t handle) {
  @autoreleasepool {
    return nb_bootstrap_nsapp_if_needed((__bridge NbAppContext *)(void *)(uintptr_t)handle);
  }
}

void nb_apple_cleanup_app_on_destroy(NbAppContext *app) {
  if (app == nil) return;
  [app.appDelegate answerQuit:NO];
  nb_invalidate_all_display_links(app);
  nb_dialog_cleanup_all_on_app_destroy(app);
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  if (app.menuBeginObserver != nil) {
    [nc removeObserver:app.menuBeginObserver];
    app.menuBeginObserver = nil;
  }
  if (app.menuEndObserver != nil) {
    [nc removeObserver:app.menuEndObserver];
    app.menuEndObserver = nil;
  }
  app.menuTrackingDepth = 0;
  app.inMenuTracking = NO;
  app.pendingDeferredEvent = nil;
  [app.outstandingBarriers removeAllObjects];
  app.barrierPendingSerial = 0ULL;
  app.barrierWindowId = 0U;
  if (app.ownsForegroundPump) {
    if (g_nb_foreground_app == app) {
      g_nb_foreground_app = nil;
    }
    NSApplication *nsapp = [NSApplication sharedApplication];
    if (app.appDelegate != nil && nsapp.delegate == app.appDelegate) {
      nsapp.delegate = nil;
    }
    BOOL ownsMainMenu = (app.defaultMainMenu != nil && nsapp.mainMenu == app.defaultMainMenu);
    if (!ownsMainMenu) {
      for (NbWindowContext *w in app.windows.allValues) {
        if (w.cachedMainMenu != nil && nsapp.mainMenu == w.cachedMainMenu) {
          ownsMainMenu = YES;
          break;
        }
      }
    }
    if (ownsMainMenu) {
      nb_set_main_menu(nil);
    }
    app.ownsForegroundPump = NO;
  }
  app.appDelegate = nil;
  app.defaultMainMenu = nil;
  app.menuTarget = nil;
}

int32_t nb_host_window_present_timestamps(
    int64_t window_handle,
    uint64_t *out_ns,
    int32_t cap,
    uint64_t *out_meta3) {
  if (window_handle == 0 || out_meta3 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    NbPresentTracker *tr = (ctx != nil) ? ctx.presentTracker : nil;
    if (tr == nil) {
      out_meta3[0] = 0ULL;
      out_meta3[1] = 0ULL;
      out_meta3[2] = 0ULL;
      return 0;
    }
    os_unfair_lock_lock(&tr->_lock);
    uint64_t total = tr.presentCount;
    out_meta3[0] = total;
    out_meta3[1] = tr.skippedCount;
    out_meta3[2] = tr.firstPresentNs;
    int32_t avail = (total < (uint64_t)NB_PRESENT_RING_CAP)
                        ? (int32_t)total
                        : NB_PRESENT_RING_CAP;
    int32_t take = (out_ns != NULL && cap > 0) ? ((avail < cap) ? avail : cap) : 0;
    if (take > 0) {
      uint64_t start_idx = total - (uint64_t)take;
      for (int32_t i = 0; i < take; i++) {
        out_ns[i] = tr->_ringNs[(start_idx + (uint64_t)i) % NB_PRESENT_RING_CAP];
      }
    }
    os_unfair_lock_unlock(&tr->_lock);
    return take;
  }
}

void nb_host_window_present_reset(int64_t window_handle) {
  if (window_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx != nil && ctx.presentTracker != nil) {
      if (ctx.firstExposurePending && nb_window_has_presented(ctx)) {
        ctx.firstExposurePending = NO;
        ctx.firstExposureBase = nil;
        ctx.firstExposureSidecar = nil;
      }
      [ctx.presentTracker reset];
    }
  }
}

int32_t nb_host_window_display_hz(int64_t window_handle) {
  if (window_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx == nil || ctx.nsWindow == nil) {
      return 0;
    }
    NSScreen *sc = ctx.nsWindow.screen;
    if (sc == nil) {
      sc = [NSScreen mainScreen];
    }
    if (sc == nil) {
      return 0;
    }
    return (int32_t)[sc maximumFramesPerSecond];
  }
}

// Phase 5.3 soak telemetry: weak, main-thread-only registries of every context and AppKit object
// a window ever created, so a sampler can count how many outlived their destroy call.
static NSHashTable *g_nb_bench_live[5];
static NSHashTable<NbGpuSubmitGate *> *g_nb_bench_gates;

static void nb_bench_track(NbAppContext *app, NbWindowContext *ctx) {
  if (g_nb_bench_live[0] == nil) {
    g_nb_bench_gates = [NSHashTable weakObjectsHashTable];
    for (int i = 0; i < 5; i++) {
      g_nb_bench_live[i] = [NSHashTable weakObjectsHashTable];
    }
  }
  [g_nb_bench_live[0] addObject:app];
  [g_nb_bench_gates addObject:app.gpuGate];
  [g_nb_bench_live[1] addObject:ctx];
  if (ctx.domain != nil) [g_nb_bench_live[2] addObject:ctx.domain];
  if (ctx.nsWindow != nil) [g_nb_bench_live[3] addObject:ctx.nsWindow];
  if (ctx.metalView != nil) [g_nb_bench_live[4] addObject:ctx.metalView];
}

int64_t nb_host_window_create_ex(
    int64_t app_handle,
    uint32_t role,
    uint32_t domain_policy,
    uint32_t owner_window_id,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt) {
  if (app_handle == 0 || width_pt <= 0 || height_pt <= 0 || g_nb_in_live_resize_tick) {
    return 0;
  }
  if (role != NB_WINDOW_ROLE_PEER && role != NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING) {
    return 0;
  }
  if (domain_policy != NB_DOMAIN_MAIN_SHARED && domain_policy != NB_DOMAIN_NEW_ISOLATED) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (owner_window_id != 0U && app.windows[@(owner_window_id)] == nil) {
      return 0;
    }
    // Monotonic non-zero uint32_t window ID; fail allocation cleanly on exhaustion (never wrap).
    if (app.windowIdExhausted || app.nextWindowId == 0U) {
      return 0;
    }
    if (g_nb_foreground_app != nil && g_nb_foreground_app != app) {
      return 0;
    }
    // Connecting to the window server overlaps the device that `NbAppContext` creates off the
    // main thread. Nothing is claimed (foreground pump, delegate, menu) until the pipelines are
    // ready, so a context without Metal leaves the process free for another one.
    (void)[NSApplication sharedApplication];
    os_unfair_lock_lock(&app->_lock);
    BOOL pipes_ok = [app ensurePipelinesReady];
    os_unfair_lock_unlock(&app->_lock);
    if (!pipes_ok) {
      return 0;
    }
    if (!nb_bootstrap_nsapp_if_needed(app)) {
      return 0;
    }

    BOOL isAux = (role == NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING);
    NSString *title = isAux ? @"Inspector" : @"NativeBit";
    if (title_utf8 != NULL && title_len > 0) {
      NSString *decoded = [[NSString alloc] initWithBytes:title_utf8
                                                   length:(NSUInteger)title_len
                                                 encoding:NSUTF8StringEncoding];
      if (decoded != nil) {
        title = decoded;
      }
    }

    NbResourceDomain *domain = nil;
    if (domain_policy == NB_DOMAIN_NEW_ISOLATED) {
      domain = [[NbResourceDomain alloc] initWithApp:app];
      if (domain == nil) {
        return 0;
      }
    } else {
      domain = app.mainDomain;
      if (domain == nil) {
        return 0;
      }
    }

    NSRect frame = NSMakeRect(0, 0, (CGFloat)width_pt, (CGFloat)height_pt);
    NSWindow *nsWin = nil;
    if (isAux) {
      NSWindowStyleMask style = NSWindowStyleMaskNonactivatingPanel |
                                NSWindowStyleMaskTitled |
                                NSWindowStyleMaskClosable |
                                NSWindowStyleMaskResizable;
      NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
                                                  styleMask:style
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      if (panel == nil) {
        return 0;
      }
      panel.becomesKeyOnlyIfNeeded = YES;
      panel.hidesOnDeactivate = NO;
      panel.floatingPanel = NO;
      nsWin = panel;
    } else {
      NSWindowStyleMask style = NSWindowStyleMaskTitled |
                                NSWindowStyleMaskClosable |
                                NSWindowStyleMaskMiniaturizable |
                                NSWindowStyleMaskResizable;
      nsWin = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:style
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
      if (nsWin == nil) {
        return 0;
      }
    }
    [nsWin setReleasedWhenClosed:NO];
    [nsWin setTitle:title];
    [nsWin setAcceptsMouseMovedEvents:YES];
    if (!isAux) {
      [nsWin center];
    }

    uint32_t wid = app.nextWindowId;
    if (wid == UINT32_MAX) {
      app.windowIdExhausted = YES;
    } else {
      app.nextWindowId = wid + 1U;
    }

    NbWindowContext *ctx = [[NbWindowContext alloc] init];
    ctx.app = app;
    ctx.domain = domain;
    ctx.presentTracker = [[NbPresentTracker alloc] init];
    ctx.presentTracker.damage = [NbMetalDamage fromEnvironment];
    ctx.firstExposurePending = YES;
    ctx.role = role;
    ctx.ownerWindowId = owner_window_id;
    ctx.isInspectorPanel = isAux;
    ctx.windowId = wid;
    ctx.nsWindow = nsWin;

    NbMetalView *view = [[NbMetalView alloc] initWithFrame:frame];
    view.winCtx = ctx;
    view.layerContentsPlacement = NSViewLayerContentsPlacementTopLeft;
    view.wantsLayer = YES;
    ctx.metalView = view;

    NbWindowDelegate *del = [[NbWindowDelegate alloc] init];
    del.winCtx = ctx;
    ctx.delegate = del;

    [nsWin setDelegate:del];
    [nsWin setContentView:view];
    if (!isAux) {
      [nsWin makeFirstResponder:view];
    }
    [view syncDrawableMetricsAndEmit:NO];
    ctx.lastNotifiedMetricsGen = ctx.metricsGen;
    ctx.windowInitialized = YES;

    if (!isAux) {
      [nsWin addObserver:del
              forKeyPath:@"contentLayoutRect"
                 options:0
                 context:kNbTitlebarKVOContext];
      NSWindowButton kvoBtns[3] = {
          NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
      for (int i = 0; i < 3; i++) {
        NSButton *b = [nsWin standardWindowButton:kvoBtns[i]];
        if (b != nil) {
          [b addObserver:del forKeyPath:@"hidden" options:0 context:kNbTitlebarKVOContext];
          [b addObserver:del forKeyPath:@"frame" options:0 context:kNbTitlebarKVOContext];
          [ctx.observedTitlebarButtons addObject:b];
        }
      }
      ctx.titlebarKvoRegistered = YES;
    }

    app.windows[@(wid)] = ctx;
    nb_bench_track(app, ctx);
    return (int64_t)(uintptr_t)CFBridgingRetain(ctx);
  }
}

int64_t nb_host_window_create(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt) {
  return nb_host_window_create_ex(
      app_handle, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0U,
      title_utf8, title_len, width_pt, height_pt);
}

int64_t nb_host_panel_create_isolated(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt) {
  return nb_host_window_create_ex(
      app_handle, NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING, NB_DOMAIN_NEW_ISOLATED, 0U,
      title_utf8, title_len, width_pt, height_pt);
}

int64_t nb_host_window_resource_domain(int64_t window_handle) {
  if (window_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.domain == nil) {
      return 0;
    }
    return (int64_t)(uintptr_t)(__bridge void *)ctx.domain;
  }
}

int32_t nb_host_window_is_key(int64_t window_handle) {
  if (window_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    return (ctx.nsWindow != nil && ctx.nsWindow.isKeyWindow) ? 1 : 0;
  }
}

void nb_host_window_show(int64_t window_handle) {
  if (window_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.nsWindow != nil) {
      if (ctx.isInspectorPanel || ctx.quietShow) {
        ctx.quietShow = NO;
        [ctx.nsWindow orderFront:nil];
      } else {
        [ctx.nsWindow makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
      }
      if (ctx.metalView != nil) {
        [ctx.metalView syncDrawableMetricsAndEmit:ctx.windowInitialized];
      }
      // Commit the ordered-in window now rather than at the end of the next run-loop pass, so
      // the window server can show it (and accept its drawables) about one AppKit pass sooner.
      [CATransaction flush];
    }
  }
}

static void nb_purge_stale_session_events(
    NbAppContext *app, NbWindowContext *ctx, uint32_t new_session_id);

void nb_host_window_destroy(int64_t window_handle) {
  if (window_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    nb_unlock(ctx, NO);
    ctx.windowInitialized = NO;
    nb_popup_finish(window_handle, 0);
    ctx.popupPanels = nil;
    [ctx.plane closeViews];
    ctx.plane = nil;
    nb_ax_invalidate_window(ctx);
    nb_live_resize_end(ctx);
    if (ctx.activeContextMenu != nil) {
      [ctx.activeContextMenu cancelTracking];
      ctx.activeContextMenu = nil;
    }
    nb_clear_traffic_light_observers(ctx);
    if (ctx.app != nil) {
      // Cancel ONLY a Pending file dialog sheet on this window; NEVER overwrite finalized Selected!
      nb_dialog_cancel_for_window_destroy(ctx.app, ctx);
      if (ctx.app.lastKeyPeerWindowId == ctx.windowId) {
        ctx.app.lastKeyPeerWindowId = 0U;
      }
      if (ctx.cachedMainMenu != nil &&
          [NSApplication sharedApplication].mainMenu == ctx.cachedMainMenu) {
        nb_set_main_menu((NSMenu *)ctx.app.defaultMainMenu);
      }
      ctx.cachedMainMenu = nil;
      ctx.pendingMainMenu = nil;
    }
    if (ctx.titlebarKvoRegistered && ctx.delegate != nil) {
      if (ctx.nsWindow != nil) {
        [ctx.nsWindow removeObserver:ctx.delegate
                          forKeyPath:@"contentLayoutRect"
                             context:kNbTitlebarKVOContext];
      }
      for (NSButton *b in ctx.observedTitlebarButtons) {
        [b removeObserver:ctx.delegate forKeyPath:@"hidden" context:kNbTitlebarKVOContext];
        [b removeObserver:ctx.delegate forKeyPath:@"frame" context:kNbTitlebarKVOContext];
      }
      [ctx.observedTitlebarButtons removeAllObjects];
      ctx.titlebarKvoRegistered = NO;
    }
    if (ctx.toolbarController) {
      ctx.nsWindow.toolbar.delegate = nil;
      ctx.nsWindow.toolbar = nil;
      ctx.toolbarController = nil;
    }
    if (ctx.app != nil) {
      ctx.frameDemandActive = NO;
      nb_purge_stale_session_events(ctx.app, ctx, UINT32_MAX);
      // Drop ALL queued and already-polled-untaken payloads belonging to the destroyed window.
      NSMutableArray<NSNumber *> *deadGroups = [NSMutableArray array];
      for (NSNumber *k in ctx.app.eventGroups) {
        if (ctx.app.eventGroups[k].windowId == ctx.windowId) {
          [deadGroups addObject:k];
        }
      }
      if (deadGroups.count > 0U) {
        [ctx.app.eventGroups removeObjectsForKeys:deadGroups];
      }
      NSMutableArray<NSNumber *> *deadCmds = [NSMutableArray array];
      for (NSNumber *k in ctx.app.hostCommands) {
        NbHostCommandRecord *crec = ctx.app.hostCommands[k];
        if (crec.windowId == ctx.windowId && crec.kind != NB_HOST_CMD_DIALOG_COMPLETED) {
          [deadCmds addObject:k];
        }
      }
      if (deadCmds.count > 0U) {
        [ctx.app.hostCommands removeObjectsForKeys:deadCmds];
      }
      // Tombstone any remaining ledger entries targeting the destroyed window.
      NSUInteger total = ctx.app.dispatchLedger.length / sizeof(NbDispatchEntry);
      NbDispatchEntry *entries = (NbDispatchEntry *)ctx.app.dispatchLedger.mutableBytes;
      for (NSUInteger i = 0; i < total; i++) {
        if (entries[i].window_id == ctx.windowId && entries[i].payload_handle != 0ULL) {
          entries[i].payload_handle = 0ULL;
        }
      }
      // Remove ONLY barriers owned by the destroyed window, preserving unacknowledged barriers
      // belonging to other still-live windows (even if already polled from dispatchLedger).
      NSMutableArray<NSNumber *> *deadBarriers = [NSMutableArray array];
      for (NSNumber *sKey in ctx.app.outstandingBarriers) {
        if (ctx.app.outstandingBarriers[sKey].unsignedIntValue == ctx.windowId) {
          [deadBarriers addObject:sKey];
        }
      }
      if (deadBarriers.count > 0U) {
        [ctx.app.outstandingBarriers removeObjectsForKeys:deadBarriers];
      }
      nb_recompute_barrier_from_outstanding(ctx.app);
      if (ctx.app.pendingDeferredEvent != nil && ctx.nsWindow != nil) {
        NSEvent *defEv = (NSEvent *)ctx.app.pendingDeferredEvent;
        if (defEv.windowNumber == ctx.nsWindow.windowNumber) {
          ctx.app.pendingDeferredEvent = nil;
        }
      }
      [ctx.app.windows removeObjectForKey:@(ctx.windowId)];
      nb_reconcile_display_links(ctx.app);
    }
    if (ctx.nsWindow != nil) {
      [ctx.nsWindow setDelegate:nil];
      [ctx.nsWindow orderOut:nil];
      [ctx.nsWindow close];
      ctx.nsWindow = nil;
    }
    if (ctx.metalView != nil) {
      ctx.metalView.winCtx = nil;
      ctx.metalView = nil;
    }
    ctx.delegate = nil;
    CFTypeRef ref = (CFTypeRef)(uintptr_t)window_handle;
    CFRelease(ref);
  }
}

uint32_t nb_host_window_id(int64_t window_handle) {
  if (window_handle == 0) {
    return 0U;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    return ctx.windowId;
  }
}

int32_t nb_host_window_get_metrics(
    int64_t window_handle, int32_t *out_px_wh, float *out_scale) {
  if (window_handle == 0 || out_px_wh == NULL || out_scale == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.metalView != nil) {
      [ctx.metalView syncDrawableMetricsAndEmit:ctx.windowInitialized];
    }
    out_px_wh[0] = ctx.widthPx;
    out_px_wh[1] = ctx.heightPx;
    out_scale[0] = (ctx.scaleFactor > 0.0f) ? ctx.scaleFactor : 1.0f;
    return 1;
  }
}

BOOL nb_window_owns_point(NSView *top, NSPoint pt) {
  NbWindowContext *ctx = ((NbMetalView *)top).winCtx;
  return ctx.activePointerSeqs.count || nb_point_in_valid_drag_rects(ctx, pt);
}

NSView *nb_window_metal_view(int64_t handle) {
  return ((__bridge NbWindowContext *)(void *)(uintptr_t)handle).metalView;
}

NSView<NbHostPlane> *nb_window_plane(int64_t handle) {
  return ((__bridge NbWindowContext *)(void *)(uintptr_t)handle).plane;
}

BOOL nb_window_install_plane(int64_t handle, NSView<NbHostPlane> *plane) {
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)handle;
  if (!ctx.metalView || ctx.plane || ctx.passThrough || ctx.effects.count || !plane || ctx.nsWindow.visible) return NO;
  NbMetalView *top = ctx.metalView;
  ctx.plane = plane;
  // The damage cache keys only the packet. Native readiness can change a
  // placeholder to a hole without changing any of those bytes.
  ctx.presentTracker.damage = nil;
  plane.frame = top.frame;
  plane.wantsLayer = YES;
  ctx.nsWindow.contentView = plane;
  top.frame = plane.bounds;
  top.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [plane addSubview:top];
  top.metalLayer.opaque = NO;
  top.metalLayer.presentsWithTransaction = YES;
  if (!ctx.isInspectorPanel) [ctx.nsWindow makeFirstResponder:top];
  [top syncDrawableMetricsAndEmit:NO];
  return YES;
}

int32_t nb_host_window_submit_ext(
    int64_t window_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len) {
  if (window_handle == 0) {
    return NB_SUBMIT_RETRY;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app == nil || ctx.domain == nil || ctx.metalView == nil) {
      if (ctx != nil) {
        ctx.liveResizeLastSubmit = NB_SUBMIT_RETRY;
      }
      return NB_SUBMIT_RETRY;
    }
    CAMetalLayer *layer = [ctx.metalView metalLayer];
    if (layer == nil) {
      ctx.liveResizeLastSubmit = NB_SUBMIT_RETRY;
      return NB_SUBMIT_RETRY;
    }
    int32_t expected_w = (int32_t)llround(layer.drawableSize.width);
    int32_t expected_h = (int32_t)llround(layer.drawableSize.height);
    if (expected_w <= 0) expected_w = ctx.widthPx;
    if (expected_h <= 0) expected_h = ctx.heightPx;
    float expected_scale = (float)layer.contentsScale;
    if (!(expected_scale > 0.0f)) {
      expected_scale = (ctx.scaleFactor > 0.0f) ? ctx.scaleFactor : 1.0f;
    }
    os_unfair_lock_lock(&ctx.app->_lock);
    BOOL pipes_ok = [ctx.app ensurePipelinesReady];
    uint32_t host_caps = pipes_ok ? ctx.app.supportedCaps : NB_CAP_NONE;
    os_unfair_lock_unlock(&ctx.app->_lock);

    // Validate base + sidecar structure, caps, viewport, scale, and FULL_CLEAR BEFORE nextDrawable.
    int32_t precheck = nb_metal_precheck_window_packet_ext(
        base_bytes, base_len, sidecar_bytes, sidecar_len, host_caps,
        expected_w, expected_h, expected_scale);
    if (precheck != NB_SUBMIT_ACCEPTED) {
      ctx.liveResizeLastSubmit = precheck;
      return precheck;
    }
    // The window server sees alpha only for drawables actually presented.
    __attribute__((objc_precise_lifetime)) NSMutableData *transparent = nil;
    if (ctx.effects.count) {
      NbMaterial m = ctx.presentTracker.material;
      memcpy(&m.clear, base_bytes + offsetof(NbFrameHeader, clear_rgba), sizeof(m.clear));
      ctx.presentTracker.material = m;
    }
    if (ctx.passThrough || ctx.effects.count) {
      transparent = [NSMutableData dataWithBytes:base_bytes length:base_len];
      ((NbFrameHeader *)transparent.mutableBytes)->clear_rgba = 0;
      base_bytes = transparent.bytes;
    }
    // A blur reads the window back. The layer then stays readable: changing it costs new drawables.
    if (layer.framebufferOnly && sidecar_len >= (int32_t)sizeof(NbSidecarHeader)) {
      NbSidecarHeader sc;
      memcpy(&sc, sidecar_bytes, sizeof(sc));
      if ((sc.required_caps & NB_CAP_BACKDROP_BLUR) || (sc.flags && (sc.required_caps & NB_CAP_GROUP))) {
        layer.framebufferOnly = NO;
      }
    }
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    if (drawable == nil || drawable.texture == nil) {
      ctx.liveResizeLastSubmit = NB_SUBMIT_RETRY;
      return NB_SUBMIT_RETRY;
    }
    int32_t dw = (int32_t)drawable.texture.width;
    int32_t dh = (int32_t)drawable.texture.height;
    NSView<NbHostPlane> *plane = ctx.plane;
    if (plane) {
      const NbMetalHoles *holes = [plane prepare:base_bytes metrics:ctx.metricsGen replay:ctx.replayingViews];
      if (!holes) return ctx.liveResizeLastSubmit = NB_SUBMIT_NEED_FULL;
      ctx.presentTracker.holes = holes;
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
    }
    BOOL present_with_tx = (plane || ctx.inLiveResize) && layer.presentsWithTransaction;
    int32_t res = nb_metal_submit_ext_to_texture(
        ctx.app, ctx.domain, drawable.texture, drawable, dw, dh, expected_scale,
        present_with_tx, base_bytes, base_len, sidecar_bytes, sidecar_len, nil,
        ctx.presentTracker);
    if (plane) {
      ctx.presentTracker.holes = NULL;
      if (res == NB_SUBMIT_ACCEPTED) [plane publish];
      [CATransaction commit];
    }
    ctx.liveResizeLastSubmit = res;
    if (res == NB_SUBMIT_ACCEPTED && ctx.firstExposurePending &&
        (ctx.presentTracker.damage != nil || nb_window_has_presented(ctx))) {
      ctx.firstExposurePending = NO;
      ctx.firstExposureBase = nil;
      ctx.firstExposureSidecar = nil;
    }
    if (res == NB_SUBMIT_ACCEPTED && ctx.firstExposurePending) {
      ctx.firstExposureMetricsGen = ctx.metricsGen;
      ctx.firstExposureBase = [NSData dataWithBytes:base_bytes length:(NSUInteger)base_len];
      ctx.firstExposureSidecar =
          (sidecar_bytes != NULL && sidecar_len > 0)
              ? [NSData dataWithBytes:sidecar_bytes length:(NSUInteger)sidecar_len]
              : nil;
    }
    return res;
  }
}

static void nb_window_present_first_exposure(NbWindowContext *ctx) {
  if (!ctx.firstExposurePending) {
    return;
  }
  ctx.firstExposurePending = NO;
  NSData *base = ctx.firstExposureBase;
  NSData *sidecar = ctx.firstExposureSidecar;
  ctx.firstExposureBase = nil;
  ctx.firstExposureSidecar = nil;
  if (base == nil || ctx.inLiveResize || ctx.firstExposureMetricsGen != ctx.metricsGen ||
      nb_window_has_presented(ctx)) {
    return;
  }
  // The same packet was already Accepted; a non-Accepted result here (metrics changed, shapes
  // evicted) only means the app's next frame is the first one shown.
  ctx.replayingViews = ctx.plane != nil;
  (void)nb_host_window_submit_ext(
      (int64_t)(uintptr_t)(__bridge void *)ctx, (const uint8_t *)base.bytes, (int32_t)base.length,
      (const uint8_t *)sidecar.bytes, (int32_t)sidecar.length);
  ctx.replayingViews = NO;
}

int32_t nb_host_window_submit(
    int64_t window_handle, const uint8_t *packet_bytes, int32_t packet_len) {
  return nb_host_window_submit_ext(window_handle, packet_bytes, packet_len, NULL, 0);
}

void nb_host_set_live_resize_callback(int64_t app_handle, NbLiveResizeCallback cb) {
  if (app_handle == 0) {
    return;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    app.liveResizeCallback = cb;
  }
}

void nb_host_clear_live_resize_callback(int64_t app_handle) {
  nb_host_set_live_resize_callback(app_handle, NULL);
}

static BOOL nb_event_is_focus_barrier(NSEvent *ev) {
  if (ev == nil) return NO;
  switch (ev.type) {
    case NSEventTypeLeftMouseDown:
    case NSEventTypeRightMouseDown:
    case NSEventTypeOtherMouseDown:
      return YES;
    case NSEventTypeKeyDown:
      return (ev.keyCode == 48); // Tab / Shift+Tab can shift focus to/from a TextInput
    default:
      return NO;
  }
}

static void nb_dispatch_single_nsevent(NbAppContext *app, NSEvent *ev) {
  if (app == nil || ev == nil) return;
  if (ev.type == NSEventTypeApplicationDefined && ev.subtype == NB_WAKE_EVENT_SUBTYPE) {
    return;
  }
  if (ev.type == NSEventTypeLeftMouseDown) nb_popup_owner_down(ev.window, ev.locationInWindow);
  BOOL preBarrier = nb_event_is_focus_barrier(ev);
  NSUInteger countBefore = app.dispatchLedger.length / sizeof(NbDispatchEntry);
  [NSApp sendEvent:ev];
  if (preBarrier && app.barrierPendingSerial == 0ULL) {
    NSUInteger countAfter = app.dispatchLedger.length / sizeof(NbDispatchEntry);
    if (countAfter > countBefore) {
      // Stamp the final emitted entry with a full 64-bit barrier serial if sendEvent didn't already.
      NbDispatchEntry *entries = (NbDispatchEntry *)app.dispatchLedger.mutableBytes;
      NbDispatchEntry *last = &entries[countAfter - 1U];
      uint64_t serial = nb_arm_barrier(app, last->window_id);
      last->barrier_serial = serial;
      if (last->channel == NB_DISPATCH_CHAN_EVENT_RING && last->payload_handle != 0ULL) {
        NbEventGroup *grp = app.eventGroups[@(last->payload_handle)];
        if (grp != nil) {
          grp.barrierSerial = serial;
        }
      }
    }
  }
}

static void nb_pump_appkit_events(NbAppContext *app, int32_t wait_ms) {
  if (app == nil || !app.appBootstrapped || g_nb_in_live_resize_tick) {
    return;
  }
  // Never pump new OS keyboard/input events while an earlier ledger batch or focus barrier is pending.
  if (app.dispatchLedger.length > 0U || app.barrierPendingSerial != 0ULL) {
    return;
  }

  // 1. Replay any real NSEvent that was already dequeued with dequeue:YES before a post-wait barrier.
  if (app.pendingDeferredEvent != nil) {
    NSEvent *defEv = (NSEvent *)app.pendingDeferredEvent;
    app.pendingDeferredEvent = nil;
    nb_dispatch_single_nsevent(app, defEv);
    if (app.barrierPendingSerial != 0ULL) {
      [NSApp updateWindows];
      return;
    }
  }

  // 2. Lock-unified wake check: never sleep if a CADisplayLink or surface wake fired since last check.
  BOOL hadPendingWake = NO;
  os_unfair_lock_lock(&app->_lock);
  if (app.pendingDisplaySerial != app.observedDisplaySerial ||
      app.pendingSurfaceSerial != app.observedSurfaceSerial) {
    app.observedDisplaySerial = app.pendingDisplaySerial;
    app.observedSurfaceSerial = app.pendingSurfaceSerial;
    hadPendingWake = YES;
  }
  os_unfair_lock_unlock(&app->_lock);

  if (wait_ms != 0 && !hadPendingWake && app.dispatchLedger.length == 0U &&
      app.barrierPendingSerial == 0ULL) {
    NSDate *until = (wait_ms < 0)
                        ? [NSDate distantFuture]
                        : [NSDate dateWithTimeIntervalSinceNow:((double)wait_ms / 1000.0)];
    BOOL shouldSleep = NO;
    os_unfair_lock_lock(&app->_lock);
    if (app.pendingDisplaySerial != app.observedDisplaySerial ||
        app.pendingSurfaceSerial != app.observedSurfaceSerial) {
      app.observedDisplaySerial = app.pendingDisplaySerial;
      app.observedSurfaceSerial = app.pendingSurfaceSerial;
    } else {
      app.pumpBlocking = YES;
      shouldSleep = YES;
    }
    os_unfair_lock_unlock(&app->_lock);

    if (shouldSleep) {
      NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                       untilDate:until
                                          inMode:NSDefaultRunLoopMode
                                         dequeue:YES];
      os_unfair_lock_lock(&app->_lock);
      app.pumpBlocking = NO;
      app.observedDisplaySerial = app.pendingDisplaySerial;
      app.observedSurfaceSerial = app.pendingSurfaceSerial;
      os_unfair_lock_unlock(&app->_lock);

      if (ev != nil &&
          !(ev.type == NSEventTypeApplicationDefined && ev.subtype == NB_WAKE_EVENT_SUBTYPE)) {
        // If a barrier was armed during the blocking wait (e.g. timer/delegate/quit/AX),
        // retain this already-dequeued NSEvent and replay it verbatim after ack_barrier!
        if (app.barrierPendingSerial != 0ULL) {
          app.pendingDeferredEvent = ev;
          [NSApp updateWindows];
          return;
        }
        nb_dispatch_single_nsevent(app, ev);
      }
    }
  }

  // 3. Non-blocking drain stopping immediately once any focus barrier is armed.
  while (app.barrierPendingSerial == 0ULL) {
    NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                     untilDate:nil
                                        inMode:NSDefaultRunLoopMode
                                       dequeue:YES];
    if (ev == nil) {
      break;
    }
    if (ev.type == NSEventTypeApplicationDefined && ev.subtype == NB_WAKE_EVENT_SUBTYPE) {
      continue;
    }
    // If nextEventMatchingMask: itself invoked a run-loop/AE callback that armed a barrier,
    // defer this already-dequeued NSEvent for verbatim replay after ack_barrier.
    if (app.barrierPendingSerial != 0ULL) {
      app.pendingDeferredEvent = ev;
      break;
    }
    nb_dispatch_single_nsevent(app, ev);
    if (app.barrierPendingSerial != 0ULL) {
      break;
    }
  }
  [NSApp updateWindows];
}

static void nb_advance_edit_watermark_on_group(NbAppContext *app, NbEventGroup *grp) {
  if (app == nil || grp == nil || grp.imeEditSeq == 0ULL) return;
  NbWindowContext *w = app.windows[@(grp.windowId)];
  if (w == nil) return;
  if (grp.imeEditSeq > w.drainedEditSeq) {
    w.drainedEditSeq = grp.imeEditSeq;
  }
  if (w.pendingEditSeqs.count > 0U) {
    NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < w.pendingEditSeqs.count; i++) {
      NbPendingEditWatermark *wm = w.pendingEditSeqs[i];
      if (wm.groupHandle == grp.handle) {
        [drop addIndex:i];
      }
    }
    if (drop.count > 0U) {
      [w.pendingEditSeqs removeObjectsAtIndexes:drop];
    }
  }
}

void nb_host_ack_barrier(int64_t app_handle, uint64_t acked_serial) {
  if (app_handle == 0 || acked_serial == 0ULL) return;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app.outstandingBarriers.count > 0U) {
      NSMutableArray<NSNumber *> *acked = [NSMutableArray array];
      for (NSNumber *sKey in app.outstandingBarriers) {
        if (sKey.unsignedLongLongValue <= acked_serial) {
          [acked addObject:sKey];
        }
      }
      if (acked.count > 0U) {
        [app.outstandingBarriers removeObjectsForKeys:acked];
      }
      nb_recompute_barrier_from_outstanding(app);
    } else if (app.barrierPendingSerial != 0ULL && acked_serial >= app.barrierPendingSerial) {
      app.barrierPendingSerial = 0ULL;
      app.barrierWindowId = 0U;
    }
  }
}

void nb_host_retire_barrier(int64_t app_handle, uint64_t exact_serial) {
  if (app_handle == 0 || exact_serial == 0ULL) return;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app.outstandingBarriers[@(exact_serial)] != nil) {
      [app.outstandingBarriers removeObjectForKey:@(exact_serial)];
      nb_recompute_barrier_from_outstanding(app);
    } else if (app.barrierPendingSerial == exact_serial) {
      app.barrierPendingSerial = 0ULL;
      app.barrierWindowId = 0U;
    }
  }
}

static BOOL nb_dispatch_entry_is_live(NbAppContext *app, const NbDispatchEntry *e) {
  if (e->payload_handle == 0ULL) return NO;
  if (e->channel == NB_DISPATCH_CHAN_EVENT_RING) {
    return app.eventGroups[@(e->payload_handle)] != nil;
  }
  if (e->channel == NB_DISPATCH_CHAN_HOST_CMD) {
    return app.hostCommands[@(e->payload_handle)] != nil;
  }
  if (e->channel == NB_DISPATCH_CHAN_AX_ACTION) {
    return app.axActions[@(e->payload_handle)] != nil;
  }
  return YES;
}

int32_t nb_host_peek_dispatch(
    int64_t app_handle,
    int32_t wait_ms,
    NbDispatchEntry *out_entries,
    int32_t max_entries) {
  if (app_handle == 0 || out_entries == NULL || max_entries <= 0) {
    return NB_POLL_ERROR;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    // Drop leading tombstones BEFORE pumping so tombstoned-only ledgers do not block OS pump.
    NSUInteger total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
    if (total > 0U) {
      const NbDispatchEntry *src0 = (const NbDispatchEntry *)app.dispatchLedger.bytes;
      NSUInteger leadDead = 0U;
      while (leadDead < total && !nb_dispatch_entry_is_live(app, &src0[leadDead])) {
        leadDead += 1U;
      }
      if (leadDead > 0U) {
        [app.dispatchLedger replaceBytesInRange:NSMakeRange(0U, leadDead * sizeof(NbDispatchEntry))
                                      withBytes:NULL
                                         length:0U];
      }
    }
    nb_pump_appkit_events(app, wait_ms);

    total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
    if (total == 0U) {
      return 0;
    }
    const NbDispatchEntry *src = (const NbDispatchEntry *)app.dispatchLedger.bytes;
    int32_t written = 0;
    for (NSUInteger i = 0; i < total && written < max_entries; i++) {
      if (!nb_dispatch_entry_is_live(app, &src[i])) {
        continue;
      }
      out_entries[written++] = src[i];
    }
    return written;
  }
}

static void nb_trim_leading_dispatch_tombstones(NbAppContext *app) {
  if (app == nil) return;
  NSUInteger total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
  if (total == 0U) return;
  const NbDispatchEntry *src = (const NbDispatchEntry *)app.dispatchLedger.bytes;
  NSUInteger leadDead = 0U;
  while (leadDead < total && src[leadDead].payload_handle == 0ULL) {
    leadDead += 1U;
  }
  if (leadDead > 0U) {
    [app.dispatchLedger replaceBytesInRange:NSMakeRange(0U, leadDead * sizeof(NbDispatchEntry))
                                  withBytes:NULL
                                     length:0U];
  }
}

void nb_host_consume_dispatch_entry(
    int64_t app_handle, uint32_t channel, uint64_t payload_handle) {
  if (app_handle == 0) return;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (payload_handle != 0ULL) {
      NSUInteger total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
      NbDispatchEntry *entries = (NbDispatchEntry *)app.dispatchLedger.mutableBytes;
      for (NSUInteger i = 0; i < total; i++) {
        if (entries[i].channel == channel && entries[i].payload_handle == payload_handle) {
          entries[i].payload_handle = 0ULL;
          break;
        }
      }
    }
    nb_trim_leading_dispatch_tombstones(app);
  }
}

int32_t nb_host_poll_dispatch(
    int64_t app_handle,
    int32_t wait_ms,
    NbDispatchEntry *out_entries,
    int32_t max_entries) {
  int32_t n = nb_host_peek_dispatch(app_handle, wait_ms, out_entries, max_entries);
  for (int32_t i = 0; i < n; i++) {
    nb_host_consume_dispatch_entry(app_handle, out_entries[i].channel, out_entries[i].payload_handle);
  }
  return n;
}

int32_t nb_host_take_event_group(
    int64_t app_handle,
    uint64_t group_handle,
    uint8_t *out_buf,
    int32_t out_cap,
    int32_t *out_required_bytes) {
  if (out_required_bytes != NULL) {
    *out_required_bytes = 0;
  }
  if (app_handle == 0 || out_buf == NULL || out_cap < 0) {
    return NB_POLL_ERROR;
  }
  if (group_handle == 0ULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbEventGroup *grp = app.eventGroups[@(group_handle)];
    if (grp == nil || grp.wireBytes == nil) {
      return 0;
    }
    NSUInteger len = grp.wireBytes.length;
    if (len > (NSUInteger)INT32_MAX) {
      return NB_POLL_ERROR;
    }
    if (out_required_bytes != NULL) {
      *out_required_bytes = (int32_t)len;
    }
    if (len > (NSUInteger)out_cap) {
      return NB_POLL_BUFFER_TOO_SMALL;
    }
    if (len > 0U) {
      memcpy(out_buf, grp.wireBytes.bytes, len);
    }
    [app.eventGroups removeObjectForKey:@(group_handle)];
    nb_advance_edit_watermark_on_group(app, grp);
    return (int32_t)len;
  }
}

int32_t nb_host_take_host_command(
    int64_t app_handle,
    uint64_t cmd_handle,
    uint32_t *out_meta4,
    uint64_t *out_u64,
    float *out_xy2,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes) {
  if (out_str_bytes != NULL) {
    *out_str_bytes = 0;
  }
  if (app_handle == 0 || out_meta4 == NULL || out_u64 == NULL || out_xy2 == NULL || str_cap < 0) {
    return NB_POLL_ERROR;
  }
  if (cmd_handle == 0ULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbHostCommandRecord *rec = app.hostCommands[@(cmd_handle)];
    if (rec == nil) {
      return 0;
    }
    NSMutableData *packed = [NSMutableData data];
    for (NSString *s in rec.strings) {
      NSData *u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
      uint32_t slen = (u8 != nil) ? (uint32_t)u8.length : 0U;
      nb_append_u32_le(packed, slen);
      if (slen > 0U) {
        [packed appendData:u8];
      }
    }
    if (packed.length > (NSUInteger)INT32_MAX) {
      return NB_POLL_ERROR;
    }
    if (out_str_bytes != NULL) {
      *out_str_bytes = (int32_t)packed.length;
    }
    if (packed.length > (NSUInteger)str_cap) {
      return NB_POLL_BUFFER_TOO_SMALL;
    }
    if (packed.length > 0U && out_str_buf != NULL) {
      memcpy(out_str_buf, packed.bytes, packed.length);
    }
    out_meta4[0] = rec.kind;
    out_meta4[1] = rec.windowId;
    out_meta4[2] = rec.u32Arg0;
    out_meta4[3] = (rec.kind == NB_HOST_CMD_FILES_DROPPED)
                       ? (uint32_t)rec.strings.count
                       : rec.status;
    out_u64[0] = rec.u64Arg0;
    out_xy2[0] = rec.xPt;
    out_xy2[1] = rec.yPt;
    [app.hostCommands removeObjectForKey:@(cmd_handle)];
    return 1;
  }
}

int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token) {
  if (app_handle == 0 || quit_token == 0ULL) return 0;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app.pendingQuitToken != quit_token) {
      return 0;
    }
    app.quitReason = 0;
    app.authorizedQuitToken = quit_token;
    [app.appDelegate answerQuit:YES];
    if (!app.testSuppressTerminateCall && app.appBootstrapped) {
      [NSApp terminate:nil];
    }
    return 1;
  }
}

static int32_t nb_finish_quit(int64_t app_handle, uint64_t quit_token, BOOL accepted) {
  if (app_handle == 0 || quit_token == 0ULL) return 0;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app.pendingQuitToken != quit_token) {
      return 0;
    }
    app.pendingQuitToken = 0ULL;
    app.authorizedQuitToken = 0ULL;
    app.quitReason = 0;
    [app.appDelegate answerQuit:accepted];
    return 1;
  }
}

int32_t nb_host_app_accept_quit(int64_t app_handle, uint64_t quit_token) {
  return nb_finish_quit(app_handle, quit_token, YES);
}

int32_t nb_host_app_cancel_quit(int64_t app_handle, uint64_t quit_token) {
  return nb_finish_quit(app_handle, quit_token, NO);
}

void nb_host_window_set_frame_demand(int64_t window_handle, int32_t active) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    BOOL want = (active != 0);
    // During tracking the default-mode display link cannot wake a deferred retry.
    if (g_nb_in_live_resize_tick && ctx.inLiveResize) {
      ctx.liveResizeFrameRequested = want;
    }
    if (ctx.frameDemandActive == want) {
      return;
    }
    ctx.frameDemandActive = want;
    nb_reconcile_display_links(ctx.app);
  }
}

int32_t nb_host_window_max_fps(int64_t window_handle) {
  if (window_handle == 0) return 60;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    NSScreen *sc = (ctx.nsWindow != nil) ? (ctx.nsWindow.screen ?: [NSScreen mainScreen])
                                         : [NSScreen mainScreen];
    NSInteger fps = (sc != nil) ? sc.maximumFramesPerSecond : 60;
    if (fps < 30) fps = 60;
    if (fps > 240) fps = 240;
    return (int32_t)fps;
  }
}

uint64_t nb_host_window_display_tick_serial(int64_t window_handle) {
  if (window_handle == 0) return 0ULL;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app == nil) return 0ULL;
    NSScreen *sc = (ctx.nsWindow != nil) ? (ctx.nsWindow.screen ?: [NSScreen mainScreen])
                                         : [NSScreen mainScreen];
    uint32_t did = nb_screen_display_id(sc);
    if (did == 0U) return 0ULL;
    uint64_t tick = 0ULL;
    os_unfair_lock_lock(&ctx.app->_lock);
    NbDisplayLinkEntry *entry = (NbDisplayLinkEntry *)ctx.app.displayLinks[@(did)];
    if (entry != nil) {
      tick = entry.displayTickSerial;
    }
    os_unfair_lock_unlock(&ctx.app->_lock);
    return tick;
  }
}

int32_t nb_host_app_active_display_links(int64_t app_handle) {
  if (app_handle == 0) return 0;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&app->_lock);
    int32_t cnt = (int32_t)app.displayLinks.count;
    os_unfair_lock_unlock(&app->_lock);
    return cnt;
  }
}

int32_t nb_host_poll_events(
    int64_t app_handle, int32_t wait_ms, uint8_t *out_buf, int32_t out_cap) {
  if (app_handle == 0 || out_buf == NULL || out_cap < 0) {
    return NB_POLL_ERROR;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    nb_pump_appkit_events(app, wait_ms);

    NSUInteger total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
    if (total == 0U) {
      return 0;
    }
    const NbDispatchEntry *src = (const NbDispatchEntry *)app.dispatchLedger.bytes;
    NSUInteger copied = 0U;
    NSUInteger consumed = 0U;
    NSMutableArray<NSNumber *> *consumedBarriers = [NSMutableArray array];
    BOOL hitNonEventCmd = NO;

    while (consumed < total) {
      NbDispatchEntry e = src[consumed];
      if (e.payload_handle == 0ULL) {
        consumed += 1U;
        continue;
      }
      // Stop before non-EventRing entries so callers never lose HostCommands / AxActions;
      // if nothing preceded it, signal NB_POLL_COMMAND_PENDING so legacy callers never wedge.
      if (e.channel != NB_DISPATCH_CHAN_EVENT_RING) {
        hitNonEventCmd = YES;
        break;
      }
      NbEventGroup *grp = app.eventGroups[@(e.payload_handle)];
      if (grp == nil || grp.wireBytes == nil) {
        consumed += 1U;
        continue;
      }
      NSUInteger glen = grp.wireBytes.length;
      if (copied + glen > (NSUInteger)out_cap) {
        if (copied == 0U) {
          return NB_POLL_BUFFER_TOO_SMALL;
        }
        break;
      }
      if (glen > 0U) {
        memcpy(out_buf + copied, grp.wireBytes.bytes, glen);
        copied += glen;
      }
      [app.eventGroups removeObjectForKey:@(e.payload_handle)];
      nb_advance_edit_watermark_on_group(app, grp);
      if (e.barrier_serial != 0ULL) {
        [consumedBarriers addObject:@(e.barrier_serial)];
      }
      consumed += 1U;
    }
    if (consumed > 0U) {
      [app.dispatchLedger replaceBytesInRange:NSMakeRange(0U, consumed * sizeof(NbDispatchEntry))
                                    withBytes:NULL
                                       length:0U];
    }
    // Retire ONLY the specific barriers actually consumed by this legacy poll call — NEVER
    // retire an earlier unacknowledged barrier owned by a separate poll_dispatch consumer.
    if (consumedBarriers.count > 0U) {
      [app.outstandingBarriers removeObjectsForKeys:consumedBarriers];
      nb_recompute_barrier_from_outstanding(app);
    }
    if (copied == 0U && hitNonEventCmd) {
      return NB_POLL_COMMAND_PENDING;
    }
    return (int32_t)copied;
  }
}

int32_t nb_host_test_enqueue_sample_events(int64_t app_handle, uint32_t window_id) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    uint64_t t = nb_host_now_ns();
    nb_event_append_pointer(app, window_id, t, 1U, 0U, 0U, 1U, 120.5f, 44.25f);
    nb_event_append_scroll(app, window_id, t + 1000ULL, 2U, 0U, 1U, 0U, 120.5f, 44.25f, 0.0f, 28.0f);
    nb_event_append_key(app, window_id, t + 2000ULL, 48U, 8U, 0U, 0U, @"🚀");
    nb_event_append_signal(app, window_id, t + 3000ULL, 4U, 1600U, 1200.0f, 2.0f);
    return 4;
  }
}

uint64_t nb_host_window_ime_edit_seq(int64_t window_handle) {
  if (window_handle == 0) return 0ULL;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    return ctx.drainedEditSeq;
  }
}

static BOOL nb_session_is_stale(uint32_t sess, uint32_t new_session_id) {
  if (new_session_id == UINT32_MAX) {
    return YES; // Window teardown drops all IME records and spills for this window.
  }
  return (sess > 0U && sess < new_session_id);
}

static void nb_purge_stale_session_events(
    NbAppContext *app, NbWindowContext *ctx, uint32_t new_session_id) {
  if (app == nil || ctx == nil) return;
  // 1. Remove any spills owned by this window's superseded sessions (exact same predicate as records).
  if (app.imeSpills.count > 0U) {
    NSMutableArray<NSNumber *> *deadKeys = [NSMutableArray array];
    for (NSNumber *k in app.imeSpills) {
      NbImeSpillPayload *p = app.imeSpills[k];
      if (p.windowId == ctx.windowId && nb_session_is_stale(p.imeSessionId, new_session_id)) {
        [deadKeys addObject:k];
      }
    }
    if (deadKeys.count > 0U) {
      [app.imeSpills removeObjectsForKeys:deadKeys];
    }
  }
  // 2. Purge ALL stale-session IME event groups (both still-queued AND already-polled-untaken!)
  //    directly from app.eventGroups by immutable handle, removing any associated barrier serials
  //    from outstandingBarriers and tombstoning matching ledger slots — zero handle shifting.
  NSMutableSet<NSNumber *> *purgedHandles = [NSMutableSet set];
  NSMutableArray<NSNumber *> *purgedBarriers = [NSMutableArray array];
  for (NSNumber *hKey in app.eventGroups) {
    NbEventGroup *grp = app.eventGroups[hKey];
    if (grp.windowId == ctx.windowId && grp.isStalePurgeableIme &&
        nb_session_is_stale(grp.imeSessionId, new_session_id)) {
      [purgedHandles addObject:hKey];
      if (grp.barrierSerial != 0ULL) {
        [purgedBarriers addObject:@(grp.barrierSerial)];
      }
    }
  }
  if (purgedHandles.count > 0U) {
    [app.eventGroups removeObjectsForKeys:purgedHandles.allObjects];
  }
  if (purgedBarriers.count > 0U) {
    [app.outstandingBarriers removeObjectsForKeys:purgedBarriers];
    nb_recompute_barrier_from_outstanding(app);
  }
  NSUInteger total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
  if (total > 0U && purgedHandles.count > 0U) {
    NbDispatchEntry *entries = (NbDispatchEntry *)app.dispatchLedger.mutableBytes;
    for (NSUInteger i = 0; i < total; i++) {
      if (entries[i].channel == NB_DISPATCH_CHAN_EVENT_RING && entries[i].payload_handle != 0ULL &&
          [purgedHandles containsObject:@(entries[i].payload_handle)]) {
        entries[i].payload_handle = 0ULL;
      }
    }
  }
}

void nb_host_window_sync_ime_model(
    int64_t window_handle,
    int32_t ime_active,
    uint32_t ime_session_id,
    uint64_t confirmed_edit_seq,
    const uint16_t *text_utf16,
    int32_t text_u16_len,
    int32_t sel_start_u16,
    int32_t sel_len_u16,
    int32_t marked_start_u16,
    int32_t marked_len_u16) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    // Monotonic session guard: reject stale older sessions (prevents resurrection e.g. 7 after 8).
    if (ime_session_id < ctx.imeSessionId) {
      return;
    }
    // Session 0 denotes "no IME session" and can never be active.
    BOOL effective_active = (ime_session_id > 0U && ime_active != 0);
    BOOL session_advanced = (ime_session_id > ctx.imeSessionId);
    if (session_advanced) {
      if (ctx.imeMarkedRange.location != NSNotFound) {
        nb_window_discard_ime_internal(ctx);
      }
      ctx.imeSessionId = ime_session_id;
      ctx.imeActive = effective_active;
      ctx.hostEditSeq = confirmed_edit_seq;
      ctx.drainedEditSeq = confirmed_edit_seq;
      ctx.imeGeometryValid = NO;
      ctx.imeCaretUtf16 = NSNotFound;
      [ctx.pendingEditSeqs removeAllObjects];
      nb_purge_stale_session_events(ctx.app, ctx, ime_session_id);
    } else {
      // Same session: ALWAYS update imeActive and discard composition/geometry immediately on
      // deactivation even if mirror update is fenced by newer in-flight edits.
      ctx.imeActive = effective_active;
      if (!ctx.imeActive) {
        if (ctx.imeMarkedRange.location != NSNotFound) {
          nb_window_discard_ime_internal(ctx);
        }
        ctx.imeGeometryValid = NO;
        ctx.imeCaretUtf16 = NSNotFound;
      }
      if (confirmed_edit_seq < ctx.hostEditSeq) {
        return;
      }
      if (confirmed_edit_seq > ctx.hostEditSeq) {
        ctx.hostEditSeq = confirmed_edit_seq;
      }
      if (ctx.pendingEditSeqs.count == 0U && confirmed_edit_seq > ctx.drainedEditSeq) {
        ctx.drainedEditSeq = confirmed_edit_seq;
      }
    }
    if (text_utf16 != NULL && text_u16_len > 0) {
      NSString *fresh = [[NSString alloc] initWithCharacters:text_utf16 length:(NSUInteger)text_u16_len];
      [ctx.imeMirrorText setString:(fresh != nil ? fresh : @"")];
    } else {
      [ctx.imeMirrorText setString:@""];
    }
    NSUInteger len = ctx.imeMirrorText.length;
    NSUInteger s0 = (sel_start_u16 > 0) ? (NSUInteger)sel_start_u16 : 0U;
    if (s0 > len) s0 = len;
    NSUInteger sl = (sel_len_u16 > 0) ? (NSUInteger)sel_len_u16 : 0U;
    if (sl > len - s0) sl = len - s0;
    ctx.imeSelectedRange = nb_align_surrogate_range(ctx.imeMirrorText, s0, s0 + sl);

    if (!ctx.imeActive || marked_start_u16 < 0 || marked_len_u16 <= 0) {
      ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
    } else {
      NSUInteger m0 = (NSUInteger)marked_start_u16;
      if (m0 > len) m0 = len;
      NSUInteger ml = (NSUInteger)marked_len_u16;
      if (ml > len - m0) ml = len - m0;
      NSRange aligned_m = nb_align_surrogate_range(ctx.imeMirrorText, m0, m0 + ml);
      ctx.imeMarkedRange = (aligned_m.length > 0) ? aligned_m : NSMakeRange(NSNotFound, 0);
    }
  }
}

void nb_host_window_sync_ime_geometry(
    int64_t window_handle,
    uint32_t ime_session_id,
    int32_t caret_utf16,
    float caret_x_pt,
    float caret_y_pt,
    float caret_w_pt,
    float caret_h_pt,
    int32_t invalidate_coords) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (!ctx.imeActive || ime_session_id != ctx.imeSessionId) {
      return;
    }
    if (caret_utf16 < 0) {
      ctx.imeGeometryValid = NO;
      ctx.imeCaretUtf16 = NSNotFound;
      return;
    }
    CGFloat x = isfinite(caret_x_pt) ? (CGFloat)caret_x_pt : 0.0;
    CGFloat y = isfinite(caret_y_pt) ? (CGFloat)caret_y_pt : 0.0;
    CGFloat w = (isfinite(caret_w_pt) && caret_w_pt > 0.0f) ? (CGFloat)caret_w_pt : 1.5;
    CGFloat h = (isfinite(caret_h_pt) && caret_h_pt > 0.0f) ? (CGFloat)caret_h_pt : 16.0;
    ctx.imeCaretRectPt = NSMakeRect(x, y, w, h);
    ctx.imeCaretUtf16 = (NSUInteger)caret_utf16;
    ctx.imeGeometrySessionId = ime_session_id;
    ctx.imeGeometryValid = YES;
    if (invalidate_coords != 0 && ctx.metalView != nil) {
      [[ctx.metalView inputContext] invalidateCharacterCoordinates];
    }
  }
}

int32_t nb_host_ime_spill_info(
    int64_t app_handle,
    uint64_t spill_id,
    int32_t *out_meta7) {
  if (app_handle == 0 || spill_id == 0ULL || out_meta7 == NULL) return 0;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbImeSpillPayload *p = app.imeSpills[@(spill_id)];
    if (p == nil) return 0;
    NSUInteger ulen = (p.text != nil) ? p.text.length : 0U;
    NSUInteger cl_count =
        (p.clausesData != nil) ? (p.clausesData.length / sizeof(NbWireClause)) : 0U;
    if (ulen > (NSUInteger)0x3FFFFFFF || cl_count > (NSUInteger)0x1FFFFFFF) {
      return 0;
    }
    out_meta7[0] = p.kind;
    out_meta7[1] = p.replStart;
    out_meta7[2] = p.replLen;
    out_meta7[3] = p.selStart;
    out_meta7[4] = p.selLen;
    out_meta7[5] = (int32_t)ulen;
    out_meta7[6] = (int32_t)cl_count;
    return 1;
  }
}

int32_t nb_host_ime_spill_take(
    int64_t app_handle,
    uint64_t spill_id,
    uint16_t *out_utf16,
    int32_t utf16_cap,
    uint32_t *out_clauses3,
    int32_t clause_cap) {
  if (app_handle == 0 || spill_id == 0ULL || utf16_cap < 0 || clause_cap < 0) return 0;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbImeSpillPayload *p = app.imeSpills[@(spill_id)];
    if (p == nil) return 0;
    NSUInteger ulen = (p.text != nil) ? p.text.length : 0U;
    NSUInteger cl_count =
        (p.clausesData != nil) ? (p.clausesData.length / sizeof(NbWireClause)) : 0U;
    if (ulen > (NSUInteger)utf16_cap || cl_count > (NSUInteger)clause_cap) {
      return 0;
    }
    if (ulen > 0U) {
      if (out_utf16 == NULL) return 0;
      [p.text getCharacters:out_utf16 range:NSMakeRange(0, ulen)];
    }
    if (cl_count > 0U) {
      if (out_clauses3 == NULL) return 0;
      const NbWireClause *cls = (const NbWireClause *)p.clausesData.bytes;
      for (NSUInteger i = 0U; i < cl_count; i++) {
        out_clauses3[i * 3U + 0U] = cls[i].start;
        out_clauses3[i * 3U + 1U] = cls[i].len;
        out_clauses3[i * 3U + 2U] = cls[i].style;
      }
    }
    [app.imeSpills removeObjectForKey:@(spill_id)];
    return 1;
  }
}

void nb_host_window_discard_ime(int64_t window_handle, uint32_t ime_session_id) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ime_session_id != 0U && ime_session_id != ctx.imeSessionId) {
      return;
    }
    nb_window_discard_ime_internal(ctx);
  }
}

void nb_host_window_set_cursor(int64_t window_handle, int32_t cursor_kind) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    ctx.desiredCursorKind = cursor_kind;
    // Only call [cursor set] immediately when this window is key and pointer is inside it.
    if (ctx.nsWindow != nil && ctx.nsWindow.isKeyWindow && ctx.pointerInside) {
      nb_scene_cursor(ctx);
    }
  }
}

int32_t nb_host_peer_point(int64_t window, int32_t mode, float x, float y, uint32_t *id, float *xy) {
  if (!window || mode || !isfinite(x) || !isfinite(y)) return -1;
  @autoreleasepool {
    NbWindowContext *src = (__bridge NbWindowContext *)(void *)window;
    NSPoint screen = [src.nsWindow convertPointToScreen:[src.metalView convertPoint:NSMakePoint(x,y) toView:nil]];
    NSInteger number = [NSWindow windowNumberAtPoint:screen belowWindowWithWindowNumber:0];
    for (NbWindowContext *w in src.app.windows.allValues) {
      if (!w.nsWindow.visible || w.nsWindow.windowNumber != number) continue;
      NSPoint p = [w.metalView convertPoint:[w.nsWindow convertPointFromScreen:screen] fromView:nil];
      if (!NSPointInRect(p,w.metalView.bounds)) break;
      *id = w.windowId;
      xy[0] = (float)p.x;
      xy[1] = (float)p.y;
      return 0;
    }
    return -1;
  }
}

void nb_host_file_hover(int64_t window, NbFileHover cb) {
  ((__bridge NbWindowContext *)(void *)window).fileHover = cb;
}

void nb_host_hover_bytes(int64_t ptr, uint8_t *out, int32_t count) {
  memcpy(out, (const void *)ptr, (size_t)count);
}

int32_t nb_host_window_set_file_drop(int64_t window_handle, int32_t enabled) {
  if (window_handle == 0) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.metalView == nil || ctx.isInspectorPanel) {
      return 0;
    }
    BOOL on = enabled != 0;
    if (ctx.acceptsFileDrops == on) {
      return 1;
    }
    ctx.acceptsFileDrops = on;
    if (!on) ctx.fileHover = NULL;
    if (on) {
      [ctx.metalView registerForDraggedTypes:[NSFilePromiseReceiver.readableDraggedTypes
          arrayByAddingObjectsFromArray:@[ NSPasteboardTypeFileURL, NSPasteboardTypeURL, NSPasteboardTypeString ]]];
    } else {
      [ctx.metalView unregisterDraggedTypes];
    }
    return 1;
  }
}

uint32_t nb_host_window_metrics_gen(int64_t window_handle) {
  if (window_handle == 0) return 0U;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    return ctx.metricsGen;
  }
}

void nb_host_window_set_drag_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *rects_xywh,
    int32_t rect_count) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (metrics_gen != ctx.metricsGen) {
      // Stale drag rects from an older resize/backing generation: drop safely.
      return;
    }
    [ctx.dragRects removeAllObjects];
    ctx.dragRectsMetricsGen = metrics_gen;
    if (rects_xywh == NULL || rect_count <= 0) {
      return;
    }
    int32_t capped = (rect_count > 256) ? 256 : rect_count;
    for (int32_t i = 0; i < capped; i++) {
      float x = rects_xywh[i * 4 + 0];
      float y = rects_xywh[i * 4 + 1];
      float w = rects_xywh[i * 4 + 2];
      float h = rects_xywh[i * 4 + 3];
      if (isfinite(x) && isfinite(y) && isfinite(w) && isfinite(h) && w > 0.0f && h > 0.0f) {
        [ctx.dragRects addObject:[NSValue valueWithRect:NSMakeRect(x, y, w, h)]];
      }
    }
  }
}

void nb_host_window_set_resize_rects(
    int64_t window_handle, uint32_t metrics_gen, const float *xywh_edge, int32_t count) {
  if (!window_handle) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (metrics_gen != ctx.metricsGen) return;
    ctx.resizeRectsMetricsGen = metrics_gen;
    int32_t n = (xywh_edge && count > 0) ? (count > 64 ? 64 : count) : 0;
    ctx.resizeRectsData = n ? [NSData dataWithBytes:xywh_edge length:(NSUInteger)n * 5 * sizeof(float)] : nil;
  }
}

int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets) {
  if (window_handle == 0 || out_insets == NULL) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.nsWindow == nil || ctx.metalView == nil) return 0;
    [ctx.metalView syncDrawableMetricsAndEmit:ctx.windowInitialized];
    out_insets[0] = ctx.titlebarH;
    out_insets[1] = ctx.safeLeft;
    out_insets[2] = ctx.safeRight;
    return 1;
  }
}

int32_t nb_macos_window_action(int64_t window_handle, int32_t action) {
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
  NSWindow *window = ctx.nsWindow;
  if (!window) return 0;
  if (action == 0) return window.isZoomed ? 1 : 0;
  if (action < 1 || action > 3) return 0;
  // AppKit may synchronously enter live resize. Finish dispatching the click first.
  dispatch_async(dispatch_get_main_queue(), ^{
    if (ctx.nsWindow != window) return;
    if (action == 1) [window performMiniaturize:nil];
    if (action == 2) [window zoom:nil];
    if (action == 3) [window performClose:nil];
  });
  return 1;
}

void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled) {
  if (window_handle == 0) return;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.nsWindow == nil) return;
    BOOL want = (enabled != 0);
    BOOL cur = ((ctx.nsWindow.styleMask & NSWindowStyleMaskFullSizeContentView) != 0);
    if (cur == want && ctx.unifiedTitlebar == want) {
      return;
    }
    NSWindowStyleMask mask = ctx.nsWindow.styleMask;
    if (want) {
      mask |= NSWindowStyleMaskFullSizeContentView;
      ctx.nsWindow.styleMask = mask;
      ctx.nsWindow.titlebarAppearsTransparent = YES;
      ctx.nsWindow.titleVisibility = NSWindowTitleHidden;
    } else {
      mask &= ~NSWindowStyleMaskFullSizeContentView;
      ctx.nsWindow.styleMask = mask;
      ctx.nsWindow.titlebarAppearsTransparent = NO;
      ctx.nsWindow.titleVisibility = NSWindowTitleVisible;
    }
    [ctx.nsWindow layoutIfNeeded];
    if (ctx.metalView != nil) {
      [ctx.metalView syncDrawableMetricsAndEmit:YES];
    }
  }
}

int nb_clip_cf_html(void) { return 0; }
@interface NbClipboard : NSObject
@property(nonatomic,weak) NbAppContext *app;
@property(nonatomic,strong) NSPasteboard *board;
@property(nonatomic,strong) NSTimer *timer, *expiry;
@property(nonatomic) NSInteger seen, secret;
@property(nonatomic) BOOL changed;
@end

// Only compare generations. Reading types or data here could trigger a privacy prompt.
static NSInteger nb_own_change = -1;
@implementation NbClipboard
- (void)tick {
  NSInteger next = self.board.changeCount;
  if (next != self.seen && next != nb_own_change) {
    self.changed = YES;
    if (self.app) nb_apple_notify_surface_changed(self.app);
  }
  self.seen = next;
}
- (void)expire {
  [self.expiry invalidate];
  self.expiry = nil;
  if (self.secret >= 0 && self.board.changeCount == self.secret)
    nb_own_change = [self.board clearContents];
  self.secret = -1;
}
@end

static NbClipboard *nb_clip(int64_t h) { return (__bridge NbClipboard *)(void *)h; }

int64_t nb_clip_open(int64_t app) {
  NbClipboard *c = [NbClipboard new];
  c.app = (__bridge NbAppContext *)(void *)app;
  c.secret = -1;
  c.board = NSPasteboard.generalPasteboard;
  return (int64_t)CFBridgingRetain(c);
}

void nb_clip_close(int64_t h) {
  NbClipboard *c = CFBridgingRelease((void *)h);
  [c.timer invalidate];
  [c expire];
}

int nb_clip_watch(int64_t h, int mode) {
  NbClipboard *c = nb_clip(h);
  BOOL changed = c.changed;
  c.changed = NO;
  if (mode == 2) return changed;
  [c.timer invalidate];
  c.timer = nil;
  if (mode) {
    c.seen = c.board.changeCount;
    c.timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { (void)t; [c tick]; }];
  }
  return 1;
}

static NSString *nb_clip_type(const uint8_t *name,int len) {
  NSString *s = [[NSString alloc] initWithBytes:name length:len encoding:NSASCIIStringEncoding];
  return [@"org.nativebit." stringByAppendingString:[s lastPathComponent]];
}

int nb_clip_read(int64_t h,const uint8_t *name,int len,uint8_t *out,int cap) {
  NSData *data = [nb_clip(h).board dataForType:nb_clip_type(name,len)];
  if (!data) return -1;
  if (data.length > (16u<<20)) return -4;
  if (out && data.length <= (NSUInteger)cap) [data getBytes:out length:data.length];
  return (int)data.length;
}

int nb_clip_offer(int64_t h,const uint8_t *name,int len,const uint8_t *bytes,int n,
                  const uint16_t *text,int units,const uint8_t *html,int size,int ttl) {
  NbClipboard *c = nb_clip(h);
  NSPasteboardItem *item = [NSPasteboardItem new];
  if (n<0 || n>(16<<20) || ![item setString:[NSString stringWithCharacters:text length:units]
                                     forType:NSPasteboardTypeString]) return 0;
  if (ttl) {
    if (![item setData:NSData.data forType:@"org.nspasteboard.ConcealedType"] ||
        ![item setData:NSData.data forType:@"org.nspasteboard.TransientType"]) return 0;
  } else {
    if (![item setData:[NSData dataWithBytes:bytes length:n] forType:nb_clip_type(name,len)]) return 0;
    if (size && ![item setData:[NSData dataWithBytes:html length:size] forType:NSPasteboardTypeHTML]) return 0;
  }
  [c.expiry invalidate];
  nb_own_change = [c.board clearContents];
  if (![c.board writeObjects:@[item]]) return 0;
  c.secret = ttl ? nb_own_change : -1;
  if (ttl) c.expiry = [NSTimer scheduledTimerWithTimeInterval:ttl/1000. repeats:NO block:^(NSTimer *t) { (void)t; [c expire]; }];
  return 1;
}

static int32_t nb_pasteboard_set_rich(
    NSPasteboard *pb, const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len) {
  if (pb == nil || len < 0 || html_len < 0) return 0;
  NSString *s = (utf16 != NULL && len > 0)
                    ? [[NSString alloc] initWithCharacters:utf16 length:(NSUInteger)len]
                    : @"";
  if (s == nil) return 0;
  nb_own_change = [pb clearContents];
  if (html != NULL && html_len > 0) {
    NSData *data = [NSData dataWithBytes:html length:(NSUInteger)html_len];
    [pb setData:data forType:NSPasteboardTypeHTML];
  }
  return [pb setString:s forType:NSPasteboardTypeString] ? 1 : 0;
}

static int32_t nb_pasteboard_set_utf16(NSPasteboard *pb, const uint16_t *utf16, int32_t len) {
  return nb_pasteboard_set_rich(pb, utf16, len, NULL, 0);
}

static int32_t nb_pasteboard_get_rich(
    NSPasteboard *pb, uint8_t *out_bytes, int32_t cap, int32_t max_html) {
  if (pb == nil) return -1;
  NSString *text = nil;
  NSData *html = nil;
  // Another app can write between two reads.
  for (int32_t i = 0; i < 4; i++) {
    const NSInteger version = pb.changeCount;
    text = [pb stringForType:NSPasteboardTypeString];
    // The text is that of all items, and the HTML of one.
    NSPasteboardItem *only = nil;
    NSUInteger items = 0;
    for (NSPasteboardItem *item in pb.pasteboardItems) {
      if ([item availableTypeFromArray:@[ NSPasteboardTypeHTML, NSPasteboardTypeString ]] != nil) {
        only = item;
        items++;
      }
    }
    html = (items == 1) ? [only dataForType:NSPasteboardTypeHTML] : nil;
    if (pb.changeCount == version) break;
    html = nil;
  }
  const NSUInteger html_len = (html.length <= (NSUInteger)MAX(max_html, 0)) ? html.length : 0;
  const NSUInteger text_bytes = text.length * sizeof(unichar);
  const NSUInteger total = sizeof(uint32_t) + text_bytes + html_len;
  if (total > (NSUInteger)INT32_MAX) return -1;
  if (out_bytes != NULL && cap >= (int32_t)total) {
    const uint32_t units = (uint32_t)text.length;
    memcpy(out_bytes, &units, sizeof(units));
    [text getCharacters:(unichar *)(void *)(out_bytes + sizeof(units))
                  range:NSMakeRange(0, text.length)];
    [html getBytes:out_bytes + sizeof(units) + text_bytes length:html_len];
  }
  return (int32_t)total;
}

static int32_t nb_pasteboard_get_utf16(NSPasteboard *pb, uint16_t *out_utf16, int32_t cap_u16) {
  if (pb == nil) return -1;
  NSString *s = [pb stringForType:NSPasteboardTypeString];
  if (s == nil) {
    return 0;
  }
  NSUInteger len = s.length;
  if (len > (NSUInteger)INT32_MAX) {
    return -1;
  }
  if (out_utf16 != NULL && cap_u16 > 0) {
    NSUInteger copy_n = (len < (NSUInteger)cap_u16) ? len : (NSUInteger)cap_u16;
    [s getCharacters:out_utf16 range:NSMakeRange(0, copy_n)];
  }
  return (int32_t)len;
}

int32_t nb_host_clipboard_set_utf16(const uint16_t *utf16, int32_t len) {
  @autoreleasepool {
    return nb_pasteboard_set_utf16([NSPasteboard generalPasteboard], utf16, len);
  }
}

int32_t nb_host_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16) {
  @autoreleasepool {
    return nb_pasteboard_get_utf16([NSPasteboard generalPasteboard], out_utf16, cap_u16);
  }
}

int32_t nb_host_clipboard_set_rich(
    const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len) {
  @autoreleasepool {
    return nb_pasteboard_set_rich(
        [NSPasteboard generalPasteboard], utf16, len, html, html_len);
  }
}

static NSBitmapImageRep *nb_clip_bitmap(NSData *data, NSUInteger limit) {
  if (!data.length || data.length > limit) return nil;
  CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
  if (!src) return nil;
  NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
  NSUInteger w = [p[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
  NSUInteger h = [p[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
  CGImageRef image = w && h && w <= limit / 4 / h ?
      CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
  CFRelease(src);
  if (!image) return nil;
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
  CGImageRelease(image);
  return rep;
}

@interface NbClipTIFF : NSObject <NSPasteboardItemDataProvider>
@property(nonatomic,strong) NSBitmapImageRep *bitmap;
@end
@implementation NbClipTIFF
- (void)pasteboard:(NSPasteboard *)pb item:(NSPasteboardItem *)item provideDataForType:(NSString *)type {
  [item setData:self.bitmap.TIFFRepresentation forType:type];
}
@end

static NSArray *nb_transfer_items(NSData *png, NSString *paths, NSString *text) {
  NSMutableArray *items = [NSMutableArray array];
  if (paths.length) {
    for (NSString *path in [paths componentsSeparatedByString:@"\0"]) {
      if (![path hasPrefix:@"/"]) return nil;
      NSPasteboardItem *file = [NSPasteboardItem new];
      NSURL *url = [NSURL fileURLWithPath:path];
      if (![file setString:url.absoluteString forType:NSPasteboardTypeFileURL]) return nil;
      [items addObject:file];
    }
  } else {
    NSPasteboardItem *item = [NSPasteboardItem new];
    if (png.length) {
      NbClipTIFF *provider = [NbClipTIFF new];
      provider.bitmap = nb_clip_bitmap(png, 64U << 20);
      if (!provider.bitmap || ![item setData:png forType:NSPasteboardTypePNG] ||
          ![item setDataProvider:provider forTypes:@[NSPasteboardTypeTIFF]]) return nil;
    }
    [items addObject:item];
  }
  if (text.length && ![items.firstObject setString:text forType:NSPasteboardTypeString]) return nil;
  return items;
}

static int32_t nb_write_data(NSPasteboard *pb, NSArray *items) {
  if (!items.count) return -2;
  nb_own_change = [pb clearContents];
  return [pb writeObjects:items] ? 1 : 0;
}

static int nb_begin_drag(NbMetalView *view,NSArray *items) {
    NSEvent *event = view.dragEvent;
    if (!items.count || !event || !view.winCtx.activePointerSeqs[@0]) return -1;
    NSPoint p = [view convertPoint:event.locationInWindow fromView:nil];
    p.x = fmin(fmax(p.x, 12), NSWidth(view.bounds) - 12);
    p.y = fmin(fmax(p.y, 12), NSHeight(view.bounds) - 12);
    NSMutableArray *drag = [NSMutableArray array];
    for (id<NSPasteboardWriting> item in items) {
      NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:item];
      [di setDraggingFrame:NSMakeRect(p.x - 12, p.y - 12, 24, 24) contents:[NSImage imageNamed:NSImageNameMultipleDocuments]];
      [drag addObject:di];
    }
    view.dragResult = 0;
    if (![view beginDraggingSessionWithItems:drag event:event source:view]) return -1;
    [view enqueuePointerFromEvent:event phase:3U buttonNumber:0 useActiveSeq:YES];
    return 1;
}

int32_t nb_host_transfer(int64_t window, int32_t kind, const uint8_t *png, int32_t n,
                         const uint16_t *paths, int32_t units, const uint16_t *text, int32_t length) {
  @autoreleasepool {
    NbMetalView *view = ((__bridge NbWindowContext *)(void *)(uintptr_t)window).metalView;
    if (kind < 0) return view.dragResult;
    NSString *s = [NSString stringWithCharacters:text length:length];
    NSArray *items = nb_transfer_items([NSData dataWithBytes:png length:n],
        [NSString stringWithCharacters:paths length:units], s);
    if (!kind) return nb_write_data(NSPasteboard.generalPasteboard, items);
    if (kind == 2 && ![items.firstObject setString:s forType:NSPasteboardTypeURL]) return -1;
    return nb_begin_drag(view,items);
  }
}

static int32_t nb_read_clip_data(NSPasteboard *pb, uint8_t *out, int32_t cap, NSUInteger limit) {
  // The size probe and fill run consecutively on the AppKit thread.
  static NSData *pending;
  static NSInteger version;
  NSData *data = cap > 0 && pending && version == pb.changeCount ? pending : nil;
  pending = nil;
  if (!data) {
    NSMutableData *paths = [NSMutableData data];
    for (NSURL *url in [pb readObjectsForClasses:@[NSURL.class]
                                        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}]) {
      NSData *path = [url.path dataUsingEncoding:NSUTF8StringEncoding];
      if (!path.length || paths.length + (paths.length ? 1 : 0) + path.length > limit) return 0;
      if (paths.length) [paths appendBytes:"" length:1];
      [paths appendData:path];
    }
    if (paths.length) {
      if (out && cap >= (int32_t)paths.length) [paths getBytes:out length:paths.length];
      return -(int32_t)paths.length;
    }
    // The text next to an image copied in Safari is only its address.
    if ([pb.types containsObject:NSPasteboardTypeString] && ![pb.types containsObject:NSPasteboardTypeURL]) return 0;
    data = [pb dataForType:NSPasteboardTypePNG];
    if (!data) {
      version = pb.changeCount;
      data = [nb_clip_bitmap([pb dataForType:NSPasteboardTypeTIFF], limit)
              representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
      if (!cap && data.length <= limit) pending = data;
    }
  }
  if (data.length > limit) return 0;
  int32_t n = (int32_t)data.length;
  if (out && cap >= n) [data getBytes:out length:data.length];
  return n;
}

int32_t nb_host_clipboard_get_data(uint8_t *out, int32_t cap, int32_t limit) {
  @autoreleasepool {
    return limit > 0 ? nb_read_clip_data(NSPasteboard.generalPasteboard, out, cap, (NSUInteger)limit) : 0;
  }
}

int32_t nb_host_clipboard_get_rich(uint8_t *out_bytes, int32_t cap, int32_t max_html) {
  @autoreleasepool {
    return nb_pasteboard_get_rich([NSPasteboard generalPasteboard], out_bytes, cap, max_html);
  }
}

int32_t nb_host_test_clipboard_set_rich(
    const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len) {
  @autoreleasepool {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:@"z23cc.nativebit.test.pasteboard"];
    return nb_pasteboard_set_rich(pb, utf16, len, html, html_len);
  }
}

int32_t nb_host_test_clipboard_get_rich(uint8_t *out_bytes, int32_t cap, int32_t max_html) {
  @autoreleasepool {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:@"z23cc.nativebit.test.pasteboard"];
    return nb_pasteboard_get_rich(pb, out_bytes, cap, max_html);
  }
}

int32_t nb_host_test_clipboard_set_utf16(const uint16_t *utf16, int32_t len) {
  @autoreleasepool {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:@"z23cc.nativebit.test.pasteboard"];
    return nb_pasteboard_set_utf16(pb, utf16, len);
  }
}

int32_t nb_host_test_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16) {
  @autoreleasepool {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:@"z23cc.nativebit.test.pasteboard"];
    return nb_pasteboard_get_utf16(pb, out_utf16, cap_u16);
  }
}

int32_t nb_host_test_ime_matches(int64_t window_handle, uint32_t session_id,
                                 const uint16_t *text, int32_t len, int32_t caret) {
  if (!window_handle || !text || len < 0 || caret < 0 || caret > len) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    NbMetalView *view = ctx.metalView;
    if (!view || !ctx.imeActive || ctx.imeSessionId != session_id || [view hasMarkedText]) return 0;
    NSRange selection = NSMakeRange((NSUInteger)caret, 0);
    if (!NSEqualRanges([view selectedRange], selection)) return 0;
    NSRange actual = NSMakeRange(NSNotFound, 0);
    NSRect rect = [view firstRectForCharacterRange:selection actualRange:&actual];
    if (!NSEqualRanges(actual, selection) || NSIsEmptyRect(rect)) return 0;
    NSString *expected = [[NSString alloc] initWithCharacters:text length:(NSUInteger)len];
    NSAttributedString *mirror = [view attributedSubstringForProposedRange:NSMakeRange(0, NSNotFound)
                                                               actualRange:NULL];
    return [(mirror.string ?: @"") isEqualToString:expected];
  }
}

int32_t nb_host_test_simulate_ime_session(int64_t window_handle) {
  if (window_handle == 0) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.metalView == nil || ctx.app == nil) return 0;
    NbMetalView *v = ctx.metalView;

    // 0a. Before activation (session 0, imeActive=NO), insertText MUST be rejected without
    //     mutating mirror, hostEditSeq, or dispatchLedger.
    NSUInteger bufBefore = ctx.app.dispatchLedger.length;
    [v insertText:@"X" replacementRange:NSMakeRange(NSNotFound, 0)];
    if (ctx.hostEditSeq != 0ULL || ctx.imeMirrorText.length != 0 ||
        ctx.app.dispatchLedger.length != bufBefore) {
      return -9;
    }

    // 0b. Initialize session 7 via public sync_ime_model and verify stale session 6 is rejected!
    const uint16_t init_hi[2] = {'H', 'i'};
    nb_host_window_sync_ime_model(window_handle, 1, 7U, 10ULL, init_hi, 2, 2, 0, -1, 0);
    const uint16_t stale_s6[1] = {'Z'};
    nb_host_window_sync_ime_model(window_handle, 1, 6U, 99ULL, stale_s6, 1, 1, 0, -1, 0);
    if (ctx.imeSessionId != 7U || ![ctx.imeMirrorText isEqualToString:@"Hi"]) {
      return -10;
    }

    // 1. Simulate keyDown capture with attributed SetMarkedText (2 clauses) + noop: (dropped) + all 23 selectors
    NSMutableAttributedString *marked = [[NSMutableAttributedString alloc] initWithString:@"nihao"];
    [marked addAttribute:NSMarkedClauseSegmentAttributeName value:@(0) range:NSMakeRange(0, 2)];
    [marked addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:NSMakeRange(0, 2)];
    [marked addAttribute:NSMarkedClauseSegmentAttributeName value:@(1) range:NSMakeRange(2, 3)];
    [marked addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleThick) range:NSMakeRange(2, 3)];

    uint64_t seq0 = ctx.hostEditSeq;
    ctx.imeCapturedBudgetRemaining = NB_MAX_EVENT_RECORD_BYTES - 44U;
    [ctx.imeCapturedInterps removeAllObjects];
    ctx.imeCapturingKey = YES;
    [v setMarkedText:marked selectedRange:NSMakeRange(2, 3) replacementRange:NSMakeRange(NSNotFound, 0)];
    SEL all_sels[24] = {
        @selector(moveLeft:),
        @selector(moveRight:),
        @selector(moveUp:),
        @selector(moveDown:),
        @selector(deleteBackward:),
        @selector(deleteForward:),
        @selector(insertNewline:),
        @selector(insertTab:),
        @selector(insertBacktab:),
        @selector(cancelOperation:),
        @selector(moveToLeftEndOfLine:),
        @selector(moveToRightEndOfLine:),
        @selector(noop:), // interleaved noop: MUST be dropped without dropping siblings
        @selector(moveLeftAndModifySelection:),
        @selector(moveRightAndModifySelection:),
        @selector(moveUpAndModifySelection:),
        @selector(moveDownAndModifySelection:),
        @selector(deleteWordBackward:),
        @selector(deleteWordForward:),
        @selector(deleteToBeginningOfLine:),
        @selector(moveWordLeft:),
        @selector(moveWordRight:),
        @selector(moveToLeftEndOfLineAndModifySelection:),
        @selector(moveToRightEndOfLineAndModifySelection:),
    };
    for (int i = 0; i < 24; i++) {
      [v doCommandBySelector:all_sels[i]];
    }
    ctx.imeCapturingKey = NO;
    uint64_t gh = nb_event_append_key_with_interps(
        ctx.app, ctx.windowId, nb_host_now_ns(), 45U, 0U, 0U, 0U, ctx.imeSessionId,
        ctx.hostEditSeq, @"n", ctx.imeCapturedInterps);
    if (ctx.hostEditSeq > seq0 && gh != 0ULL) {
      nb_record_pending_edit_watermark(ctx, gh, ctx.hostEditSeq);
    }
    [ctx.imeCapturedInterps removeAllObjects];

    // Verify synchronous mirror, attributedSubstringForProposedRange, and atomic firstRectForCharacterRange!
    NSRange actual = NSMakeRange(0, 0);
    NSAttributedString *sub = [v attributedSubstringForProposedRange:NSMakeRange(0, 7) actualRange:&actual];
    if (sub == nil || ![sub.string isEqualToString:@"Hinihao"] || actual.location != 0 || actual.length != 7) {
      return -1;
    }
    // Before sync_ime_geometry: firstRect MUST report unavailable {NSNotFound, 0} + NSZeroRect
    NSRange frBefore = NSMakeRange(0, 0);
    NSRect rectBefore = [v firstRectForCharacterRange:NSMakeRange(0, 5) actualRange:&frBefore];
    if (frBefore.location != NSNotFound || frBefore.length != 0 || !NSEqualRects(rectBefore, NSZeroRect)) {
      return -11;
    }
    nb_host_window_sync_ime_geometry(window_handle, 7U, 2, 40.0f, 60.0f, 1.5f, 18.0f, 0);
    NSRange frAfter = NSMakeRange(0, 0);
    (void)[v firstRectForCharacterRange:NSMakeRange(0, 5) actualRange:&frAfter];
    if (frAfter.location != 2 || frAfter.length != 0) {
      return -12;
    }

    // 2. Burst 2nd edit (external candidate-window mouse commit -> keycode=0xFFFFFFFF, SYNTHETIC_IME_ONLY)
    //    hostEditSeq goes 10 -> 11 -> 12; verify stale confirmed=10 and 11 are BOTH refused!
    [v insertText:@"你好" replacementRange:NSMakeRange(NSNotFound, 0)];
    if (![ctx.imeMirrorText isEqualToString:@"Hi你好"] || [v hasMarkedText] || ctx.hostEditSeq != 12ULL) {
      return -2;
    }
    nb_host_window_sync_ime_model(window_handle, 1, 7U, 10ULL, init_hi, 2, 2, 0, -1, 0);
    nb_host_window_sync_ime_model(window_handle, 1, 7U, 11ULL, init_hi, 2, 2, 0, -1, 0);
    if (![ctx.imeMirrorText isEqualToString:@"Hi你好"]) {
      return -3;
    }
    // Equal confirmed_edit_seq (12 == 12) MUST be accepted!
    const uint16_t ok_sync[3] = {'O', 'k', '!'};
    nb_host_window_sync_ime_model(window_handle, 1, 7U, 12ULL, ok_sync, 3, 3, 0, -1, 0);
    if (![ctx.imeMirrorText isEqualToString:@"Ok!"]) {
      return -4;
    }

    // 3. Oversized setMarkedText (28000 'a' + '🚀' = 28002 UTF-16) + 300 distinct alternating clauses:
    //    MUST transfer 100% LOSSLESSLY via SpillRef (zero truncation, zero clause loss!).
    NSMutableString *hugeStr = [NSMutableString stringWithCapacity:28002];
    for (int i = 0; i < 28000; i++) {
      [hugeStr appendString:@"a"];
    }
    [hugeStr appendString:@"🚀"];
    NSMutableAttributedString *hugeAttr = [[NSMutableAttributedString alloc] initWithString:hugeStr];
    for (int c = 0; c < 300; c++) {
      NSRange r = (c < 299) ? NSMakeRange((NSUInteger)c, 1U)
                            : NSMakeRange((NSUInteger)c, hugeStr.length - (NSUInteger)c);
      [hugeAttr addAttribute:NSMarkedClauseSegmentAttributeName value:@(c) range:r];
      NSUnderlineStyle st = (c % 2 == 1) ? NSUnderlineStyleThick : NSUnderlineStyleSingle;
      [hugeAttr addAttribute:NSUnderlineStyleAttributeName value:@(st) range:r];
    }
    [v setMarkedText:hugeAttr
        selectedRange:NSMakeRange(NSNotFound, 0)
     replacementRange:NSMakeRange(NSNotFound, 0)];
    if (ctx.imeMarkedRange.length != 28002 || ctx.imeSelectedRange.location != 3 + 28002 ||
        ![ctx.imeMirrorText hasSuffix:@"🚀"]) {
      return -5;
    }

    // 4. External UnmarkText: committed mirror MUST preserve all 28005 UTF-16 units including trailing '🚀'!
    [v unmarkText];
    if ([v hasMarkedText] || ctx.hostEditSeq != 14ULL ||
        ctx.imeMirrorText.length != 28005 || ![ctx.imeMirrorText hasSuffix:@"🚀"]) {
      return -6;
    }
    return 4;
  }
}

// ============================================================================
// Phase 3 P3.2: Native NSMenu (app menu bar + context popup) & Non-Blocking File Panels
// (`docs/phase3-spec.md` §2.2)
// ============================================================================

static const uint32_t NB_MENU_WIRE_MAGIC = 0x4E424D4EU; // "NBMN"
static const uint32_t NB_MENU_WIRE_VERSION = 1U;
static const uint32_t NB_MENU_MAX_ITEMS = 4096U;
static const uint32_t NB_MENU_MAX_TITLE_UTF8 = 1024U;
static const uint32_t NB_MENU_MAX_KEY_UTF8 = 16U;

static const uint32_t NB_DIALOG_SPEC_MAGIC = 0x4E424447U; // "NBDG"
static const uint32_t NB_DIALOG_SPEC_VERSION = 1U;
static const uint32_t NB_DIALOG_KIND_OPEN_ONE = 1U;
static const uint32_t NB_DIALOG_KIND_OPEN_MANY = 2U;
static const uint32_t NB_DIALOG_KIND_SAVE = 3U;
static const uint32_t NB_DIALOG_STATE_PENDING = 0U;
static const uint32_t NB_DIALOG_STATE_FINALIZED = 1U;
static const uint32_t NB_DIALOG_STATUS_CANCELLED = 0U;
static const uint32_t NB_DIALOG_STATUS_SELECTED = 1U;
static const uint32_t NB_DIALOG_STATUS_FAILED = 2U;

static inline uint16_t nb_rd_u16_le(const uint8_t *p) {
  return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static inline uint32_t nb_rd_u32_le(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline uint64_t nb_rd_u64_le(const uint8_t *p) {
  return (uint64_t)nb_rd_u32_le(p) | ((uint64_t)nb_rd_u32_le(p + 4) << 32);
}

static BOOL nb_valid_utf8_no_nul(const uint8_t *buf, NSUInteger len) {
  NSUInteger i = 0U;
  while (i < len) {
    uint8_t b0 = buf[i];
    if (b0 == 0U) {
      return NO;
    } else if (b0 < 0x80U) {
      i += 1U;
    } else if (b0 >= 0xC2U && b0 <= 0xDFU) {
      if (i + 1U >= len) return NO;
      if ((buf[i + 1U] & 0xC0U) != 0x80U) return NO;
      i += 2U;
    } else if (b0 >= 0xE0U && b0 <= 0xEFU) {
      if (i + 2U >= len) return NO;
      uint8_t b1 = buf[i + 1U];
      uint8_t b2 = buf[i + 2U];
      if ((b1 & 0xC0U) != 0x80U || (b2 & 0xC0U) != 0x80U) return NO;
      if ((b0 == 0xE0U && b1 < 0xA0U) || (b0 == 0xEDU && b1 >= 0xA0U)) return NO;
      i += 3U;
    } else if (b0 >= 0xF0U && b0 <= 0xF4U) {
      if (i + 3U >= len) return NO;
      uint8_t b1 = buf[i + 1U];
      uint8_t b2 = buf[i + 2U];
      uint8_t b3 = buf[i + 3U];
      if ((b1 & 0xC0U) != 0x80U || (b2 & 0xC0U) != 0x80U || (b3 & 0xC0U) != 0x80U) return NO;
      if ((b0 == 0xF0U && b1 < 0x90U) || (b0 == 0xF4U && b1 >= 0x90U)) return NO;
      i += 4U;
    } else {
      return NO;
    }
  }
  return YES;
}

static NSEventModifierFlags nb_ns_mods_from_wire(uint16_t m) {
  NSEventModifierFlags f = 0;
  if (m & 1U) f |= NSEventModifierFlagShift;
  if (m & 2U) f |= NSEventModifierFlagControl;
  if (m & 4U) f |= NSEventModifierFlagOption;
  if (m & 8U) f |= NSEventModifierFlagCommand;
  return f;
}

static SEL nb_standard_action(int code) {
  if (code == 1) return @selector(terminate:);
  if (code == 2) return @selector(hide:);
  if (code < 19 || code > 30) return NULL;
  NSArray *actions = @[@"orderFrontStandardAboutPanel:", @"hideOtherApplications:", @"unhideAllApplications:",
      @"undo:", @"redo:", @"cut:", @"copy:", @"paste:", @"selectAll:",
      @"performMiniaturize:", @"performZoom:", @"arrangeInFront:"];
  return NSSelectorFromString(actions[code - 19]);
}

static NSMenu *nb_validate_and_build_menu(
    NbAppContext *app,
    uint32_t win_id,
    BOOL is_main_menu,
    const uint8_t *bytes,
    int32_t len,
    uint64_t *out_revision, id serviceTarget) {
  if (app == nil || bytes == NULL || len < 24) {
    return nil;
  }
  NSUInteger totalLen = (NSUInteger)len;
  uint32_t magic = nb_rd_u32_le(bytes + 0);
  uint32_t ver = nb_rd_u32_le(bytes + 4);
  uint32_t hdr_flags = nb_rd_u32_le(bytes + 8);
  uint64_t revision = nb_rd_u64_le(bytes + 12);
  uint32_t count = nb_rd_u32_le(bytes + 20);
  if (magic != NB_MENU_WIRE_MAGIC || ver != NB_MENU_WIRE_VERSION ||
      hdr_flags != 0U || count > NB_MENU_MAX_ITEMS) {
    return nil;
  }
  NSMenu *root = is_main_menu ? [[NbMainMenu alloc] initWithTitle:@"MainMenu"]
                              : [[NSMenu alloc] initWithTitle:@"ContextMenu"];
  root.autoenablesItems = NO;

  NSMutableSet<NSNumber *> *seenIds = [NSMutableSet setWithCapacity:count];
  NSMutableDictionary<NSNumber *, NSMenu *> *submenus =
      [NSMutableDictionary dictionaryWithCapacity:16];
  NSMutableSet<NSString *> *seenSysShortcuts = [NSMutableSet set];

  NSUInteger off = 24U;
  for (uint32_t i = 0U; i < count; i++) {
    if (off + 16U > totalLen) {
      return nil;
    }
    uint32_t item_id = nb_rd_u32_le(bytes + off + 0);
    uint32_t parent_id = nb_rd_u32_le(bytes + off + 4);
    uint8_t kind = bytes[off + 8];
    uint8_t flags = bytes[off + 9];
    uint16_t key_mods = nb_rd_u16_le(bytes + off + 10);
    uint16_t title_len = nb_rd_u16_le(bytes + off + 12);
    uint16_t key_len = nb_rd_u16_le(bytes + off + 14);
    off += 16U;
    if (off + (NSUInteger)title_len + (NSUInteger)key_len > totalLen) {
      return nil;
    }
    uint8_t standard = 0;
    if (kind >= 16 && kind <= 30) {
      if ((!is_main_menu && !serviceTarget) || flags > 1) return nil;
      standard = kind;
      kind = standard <= 18;
    }
    if (kind > 2U || (flags & 0xC0U) != 0U) {
      return nil;
    }
    uint32_t role = (uint32_t)((flags >> 4) & 3U);
    if (role > 2U) {
      return nil;
    }
    NSMenu *parentMenu = nil;
    if (parent_id == 0U) {
      parentMenu = root;
    } else {
      parentMenu = submenus[@(parent_id)];
      if (parentMenu == nil) {
        return nil; // Parent-before-child violation
      }
    }
    if (kind != 2U && item_id == 0U) {
      return nil;
    }
    if (item_id != 0U) {
      if ([seenIds containsObject:@(item_id)]) {
        return nil; // Duplicate non-zero ID
      }
      [seenIds addObject:@(item_id)];
    }
    BOOL enabled = (flags & 1U) != 0U;
    BOOL checked = (flags & 2U) != 0U;
    BOOL has_sc = (flags & 4U) != 0U;
    BOOL sc_sys = (flags & 8U) != 0U;
    if (kind != 0U && (role != 0U || checked || has_sc || sc_sys)) {
      return nil;
    }
    if (kind == 2U && (enabled || title_len != 0U || key_len != 0U)) {
      return nil;
    }
    if (is_main_menu && parent_id == 0U && kind != 1U) {
      return nil; // Top-level macOS menu bar items must be Submenus
    }
    if (title_len > NB_MENU_MAX_TITLE_UTF8 || key_len > NB_MENU_MAX_KEY_UTF8) {
      return nil;
    }
    const uint8_t *title_ptr = bytes + off;
    if (!nb_valid_utf8_no_nul(title_ptr, title_len)) {
      return nil;
    }
    NSString *title = @"";
    if (title_len > 0U) {
      title = [[NSString alloc] initWithBytes:title_ptr
                                       length:title_len
                                     encoding:NSUTF8StringEncoding];
      if (title == nil) {
        return nil;
      }
    }
    off += title_len;

    const uint8_t *key_ptr = bytes + off;
    if (!nb_valid_utf8_no_nul(key_ptr, key_len)) {
      return nil;
    }
    NSString *keyEq = @"";
    if (key_len > 0U) {
      keyEq = [[NSString alloc] initWithBytes:key_ptr
                                       length:key_len
                                     encoding:NSUTF8StringEncoding];
      if (keyEq == nil) {
        return nil;
      }
    }
    off += key_len;

    if (!has_sc) {
      if (sc_sys || key_mods != 0U || key_len != 0U) {
        return nil;
      }
    } else if (sc_sys) {
      // Enforce §2.2.1 H2 single-owner whitelist identically to element/menu.mbt:
      // Cmd-only (key_mods == 8) single ASCII letter in {q, w, h, o, s}; Cmd+M forbidden!
      if (key_mods != 8U || key_len != 1U) {
        return nil;
      }
      uint8_t kb = key_ptr[0];
      if (kb >= 'A' && kb <= 'Z') {
        kb = (uint8_t)(kb + 32U);
      }
      if (kb != 'q' && kb != 'w' && kb != 'h' && kb != 'o' && kb != 's') {
        return nil;
      }
      NSString *normKey = [NSString stringWithFormat:@"%c", (char)kb];
      if ([seenSysShortcuts containsObject:normKey]) {
        return nil; // H2 duplicate System shortcut rejected
      }
      [seenSysShortcuts addObject:normKey];
      keyEq = normKey;
    } else {
      // Runtime-owned shortcut MUST carry empty native keyEquivalent & zero mods.
      if (key_mods != 0U || key_len != 0U) {
        return nil;
      }
    }

    if (kind == 2U) {
      [parentMenu addItem:[NSMenuItem separatorItem]];
    } else if (kind == 1U) {
      NSMenuItem *subItem = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
      subItem.enabled = enabled;
      NSMenu *subMenu = [[NSMenu alloc] initWithTitle:title];
      subMenu.autoenablesItems = standard != 0;
      if (is_main_menu && standard == 16) ((NbMainMenu *)root).services = subMenu;
      if (is_main_menu && standard == 18) ((NbMainMenu *)root).windows = subMenu;
      [subItem setSubmenu:subMenu];
      [parentMenu addItem:subItem];
      submenus[@(item_id)] = subMenu;
    } else {
      NSString *effKey = (has_sc && sc_sys) ? keyEq : @"";
      SEL act = @selector(onMenuItem:);
      id target = app.menuTarget;
      if (role == 1U) {
        act = @selector(terminate:);
        target = [NSApplication sharedApplication];
      } else if (role == 2U) {
        act = @selector(hide:);
        target = [NSApplication sharedApplication];
      }
      NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title action:act keyEquivalent:effKey];
      mi.target = target;
      mi.enabled = enabled;
      mi.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
      if (has_sc && sc_sys) {
        mi.keyEquivalentModifierMask = nb_ns_mods_from_wire(key_mods);
      } else {
        mi.keyEquivalentModifierMask = 0;
      }
      if (standard) {
        // H2: the runtime owns editing chords and Cmd+M. Only clicks use these selectors.
        mi.action = nb_standard_action(standard);
        mi.target = standard <= 21 || standard == 30 ? NSApp : nil;
      } else if (role == 0U) {
        NbMenuItemMeta *meta = [[NbMenuItemMeta alloc] init];
        meta.windowId = win_id;
        meta.menuRevision = revision;
        meta.itemId = item_id;
        meta.isContextMenu = !is_main_menu;
        mi.representedObject = meta;
      }
      if (serviceTarget) {
        mi.tag = item_id;
        mi.representedObject = (standard || role) ? NSStringFromSelector(mi.action) : nil;
        mi.action = @selector(onMenuItem:);
        mi.target = serviceTarget;
      }
      [parentMenu addItem:mi];
    }
  }
  if (off != totalLen) {
    return nil; // Trailing bytes rejected
  }
  if (out_revision != NULL) {
    *out_revision = revision;
  }
  return root;
}

// Tray and Dock menus take standard items too, and plain items at the top.
NSMenu *nb_service_menu(NbAppContext *app, id target, const uint8_t *bytes, int len) {
  return nb_validate_and_build_menu(app, 0, NO, bytes, len, NULL, target);
}

static void nb_install_main_menu_for_window(NbWindowContext *ctx) {
  if (ctx == nil || ctx.app == nil || ctx.isInspectorPanel || ctx.app.inMenuTracking ||
      !ctx.app.ownsForegroundPump) {
    return;
  }
  NSMenu *targetMenu = (ctx.cachedMainMenu != nil) ? ctx.cachedMainMenu
                                                   : (NSMenu *)ctx.app.defaultMainMenu;
  if (targetMenu != nil && [NSApplication sharedApplication].mainMenu != targetMenu) {
    nb_set_main_menu(targetMenu);
  }
}

static void nb_flush_pending_menus_after_tracking(NbAppContext *app) {
  if (app == nil || app.inMenuTracking) return;
  for (NbWindowContext *w in app.windows.allValues) {
    if (w.pendingMainMenu != nil) {
      w.cachedMainMenu = w.pendingMainMenu;
      w.cachedMenuRevision = w.pendingMenuRevision;
      w.pendingMainMenu = nil;
      w.pendingMenuRevision = 0ULL;
    }
  }
  NbWindowContext *activePeer = nil;
  NSWindow *keyWin = [NSApplication sharedApplication].keyWindow;
  if (keyWin != nil) {
    for (NbWindowContext *w in app.windows.allValues) {
      if (!w.isInspectorPanel && w.nsWindow == keyWin) {
        activePeer = w;
        break;
      }
    }
  }
  if (activePeer == nil && app.lastKeyPeerWindowId != 0U) {
    NbWindowContext *cand = app.windows[@(app.lastKeyPeerWindowId)];
    if (cand != nil && !cand.isInspectorPanel) {
      activePeer = cand;
    }
  }
  if (activePeer != nil) {
    // Always install activePeer.cachedMainMenu ?: app.defaultMainMenu so a Peer without a custom
    // menu never inherits another Peer's menu after menu tracking ends.
    nb_install_main_menu_for_window(activePeer);
  }
}

int32_t nb_host_menu_set(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len) {
  if (window_handle == 0 || menu_bytes == NULL || menu_len < 24 || g_nb_in_live_resize_tick) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app == nil || ctx.isInspectorPanel) {
      return 0;
    }
    NbAppContext *app = ctx.app;
    if (app.menuTarget == nil) {
      NbMenuTarget *mTarget = [[NbMenuTarget alloc] init];
      mTarget.app = app;
      app.menuTarget = mTarget;
    }
    uint64_t revision = 0ULL;
    NSMenu *built = nb_validate_and_build_menu(
        app, ctx.windowId, YES, menu_bytes, menu_len, &revision, nil);
    if (built == nil) {
      // Strict validation failed: retain previous valid menu untouched.
      return 0;
    }
    if (app.inMenuTracking) {
      // Freeze live NSApp.mainMenu while tracking; apply atomically on NSMenuDidEndTrackingNotification.
      ctx.pendingMainMenu = built;
      ctx.pendingMenuRevision = revision;
      return 1;
    }
    ctx.cachedMainMenu = built;
    ctx.cachedMenuRevision = revision;
    ctx.pendingMainMenu = nil;
    ctx.pendingMenuRevision = 0ULL;
    BOOL shouldInstall = (ctx.nsWindow != nil && ctx.nsWindow.isKeyWindow);
    if (!shouldInstall) {
      // If no Peer is currently key (e.g., initial setup before show), install if this is the sole Peer.
      NSUInteger peerCount = 0U;
      for (NbWindowContext *w in app.windows.allValues) {
        if (!w.isInspectorPanel) peerCount += 1U;
      }
      if (peerCount == 1U) {
        shouldInstall = YES;
      }
    }
    if (shouldInstall && app.ownsForegroundPump) {
      nb_set_main_menu(built);
    }
    return 1;
  }
}

static void nb_prepare_context_menu_popup_state(NbWindowContext *ctx, uint32_t trigger_seq_id) {
  if (ctx == nil) return;
  // Arm strict late-Up suppression ONLY if the triggering Secondary press has not yet received Up.
  NSNumber *activeSec = ctx.activePointerSeqs[@(1)];
  if (trigger_seq_id != 0U && activeSec != nil && activeSec.unsignedIntValue == trigger_seq_id) {
    ctx.suppressedSecondarySeqId = trigger_seq_id;
  } else {
    ctx.suppressedSecondarySeqId = 0U;
  }
  // Clear all active pointer sequences AFTER MoonBit outer Runtime::cancel_pointer_capture().
  [ctx.activePointerSeqs removeAllObjects];
  ctx.swallowingPrimaryGesture = NO;
}

int32_t nb_host_menu_popup(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len,
    float x_pt,
    float y_pt,
    uint32_t trigger_seq_id) {
  if (window_handle == 0 || menu_bytes == NULL || menu_len < 24 || g_nb_in_live_resize_tick) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app == nil || ctx.nsWindow == nil || ctx.metalView == nil) {
      return 0;
    }
    NbAppContext *app = ctx.app;
    if (app.menuTarget == nil) {
      NbMenuTarget *mTarget = [[NbMenuTarget alloc] init];
      mTarget.app = app;
      app.menuTarget = mTarget;
    }
    uint64_t revision = 0ULL;
    NSMenu *popup = nb_validate_and_build_menu(
        app, ctx.windowId, NO, menu_bytes, menu_len, &revision, nil);
    if (popup == nil) {
      return 0;
    }
    nb_prepare_context_menu_popup_state(ctx, trigger_seq_id);

    float sx = isfinite(x_pt) ? x_pt : 0.0f;
    float sy = isfinite(y_pt) ? y_pt : 0.0f;
    ctx.activeContextMenu = popup;
    app.menuTrackingDepth += 1;
    app.inMenuTracking = YES;
    (void)[popup popUpMenuPositioningItem:nil
                               atLocation:NSMakePoint((CGFloat)sx, (CGFloat)sy)
                                   inView:ctx.metalView];
    if (ctx.activeContextMenu == popup) {
      ctx.activeContextMenu = nil;
    }
    if (app.menuTrackingDepth > 0) {
      app.menuTrackingDepth -= 1;
    }
    app.inMenuTracking = (app.menuTrackingDepth > 0);
    if (!app.inMenuTracking) {
      nb_flush_pending_menus_after_tracking(app);
    }
    return 1;
  }
}

// --- Non-Blocking NSOpenPanel / NSSavePanel Sheets (AppContext-owned results) ---

@interface NbDialogRecord : NSObject
@property(nonatomic, assign) uint64_t reqId;
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint32_t kind;
@property(nonatomic, assign) uint32_t state;  // NB_DIALOG_STATE_*
@property(nonatomic, assign) uint32_t status; // NB_DIALOG_STATUS_*
@property(nonatomic, assign) uint64_t completionToken;
@property(nonatomic, copy) NSArray<NSString *> *paths;
@property(nonatomic, strong) NSSavePanel *panel;
@end

@implementation NbDialogRecord
@end

static BOOL nb_dialog_finalize_internal(
    NbAppContext *app,
    NbDialogRecord *rec,
    uint32_t status,
    NSArray<NSString *> *paths,
    BOOL end_sheet_if_attached) {
  if (app == nil || rec == nil || rec.state != NB_DIALOG_STATE_PENDING) {
    return NO;
  }
  rec.state = NB_DIALOG_STATE_FINALIZED;
  rec.status = status;
  rec.paths = (paths != nil) ? [paths copy] : @[];
  rec.completionToken += 1ULL;
  NSSavePanel *panel = rec.panel;
  rec.panel = nil;
  NbWindowContext *hostWin = app.windows[@(rec.windowId)];
  if (hostWin != nil) {
    if (hostWin.activeDialogReqId == rec.reqId) {
      hostWin.activeDialogReqId = 0ULL;
    }
    if (end_sheet_if_attached && panel != nil && hostWin.nsWindow != nil) {
      [hostWin.nsWindow endSheet:panel returnCode:NSModalResponseCancel];
    }
  }
  // Enqueue app-global (win_id=0) terminal DialogCompleted using the pre-reserved ledger slot,
  // so host window destruction can NEVER drop or overwrite a finalized Selected result!
  (void)nb_ledger_push_host_command_ex(
      app, NB_HOST_CMD_DIALOG_COMPLETED, 0U, rec.reqId, 0U, 0.0f, 0.0f,
      status, nil, YES, YES);
  return YES;
}

static void nb_dialog_cancel_for_window_destroy(NbAppContext *app, NbWindowContext *ctx) {
  if (app == nil || ctx == nil || ctx.activeDialogReqId == 0ULL) return;
  uint64_t reqId = ctx.activeDialogReqId;
  ctx.activeDialogReqId = 0ULL;
  NbDialogRecord *rec = (NbDialogRecord *)app.dialogs[@(reqId)];
  if (rec != nil && rec.state == NB_DIALOG_STATE_PENDING) {
    (void)nb_dialog_finalize_internal(app, rec, NB_DIALOG_STATUS_CANCELLED, nil, YES);
  }
}

static void nb_dialog_cleanup_all_on_app_destroy(NbAppContext *app) {
  if (app == nil) return;
  for (NSNumber *k in app.dialogs.allKeys) {
    NbDialogRecord *rec = (NbDialogRecord *)app.dialogs[k];
    if (rec != nil && rec.state == NB_DIALOG_STATE_PENDING) {
      rec.completionToken += 1ULL;
      rec.state = NB_DIALOG_STATE_FINALIZED;
      NbWindowContext *hostWin = app.windows[@(rec.windowId)];
      if (hostWin != nil && hostWin.nsWindow != nil && rec.panel != nil) {
        [hostWin.nsWindow endSheet:rec.panel returnCode:NSModalResponseCancel];
      }
      rec.panel = nil;
    }
  }
  [app.dialogs removeAllObjects];
  app.reservedDialogSlots = 0U;
}

static BOOL nb_read_len_prefixed_utf8(
    const uint8_t *buf, NSUInteger totalLen, NSUInteger *ioOff, NSString **outStr) {
  if (*ioOff + 4U > totalLen) return NO;
  uint32_t slen = nb_rd_u32_le(buf + *ioOff);
  *ioOff += 4U;
  if (slen > 65536U || *ioOff + (NSUInteger)slen > totalLen) return NO;
  if (!nb_valid_utf8_no_nul(buf + *ioOff, slen)) return NO;
  NSString *s = @"";
  if (slen > 0U) {
    s = [[NSString alloc] initWithBytes:(buf + *ioOff)
                                 length:slen
                               encoding:NSUTF8StringEncoding];
    if (s == nil) return NO;
  }
  *ioOff += slen;
  if (outStr != NULL) *outStr = s;
  return YES;
}

static void nb_open_options(NSOpenPanel *op, BOOL canChooseDirs, uint32_t kind) {
  op.canChooseFiles = !canChooseDirs;
  op.canChooseDirectories = canChooseDirs;
  op.allowsMultipleSelection = (kind == NB_DIALOG_KIND_OPEN_MANY);
}

uint64_t nb_host_dialog_begin(
    int64_t app_handle,
    int64_t window_handle,
    uint32_t kind,
    const uint8_t *spec_bytes,
    int32_t spec_len) {
  if (app_handle == 0 || window_handle == 0 || spec_bytes == NULL || spec_len < 16 ||
      g_nb_in_live_resize_tick) {
    return 0ULL;
  }
  if (kind != NB_DIALOG_KIND_OPEN_ONE && kind != NB_DIALOG_KIND_OPEN_MANY &&
      kind != NB_DIALOG_KIND_SAVE) {
    return 0ULL;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app != app || ctx.nsWindow == nil || ctx.isInspectorPanel) {
      return 0ULL;
    }
    // Enforce at most 1 active sheet per host window and pre-reserve an undroppable terminal slot.
    if (ctx.activeDialogReqId != 0ULL) {
      return 0ULL;
    }
    if (app.hostCommands.count + app.reservedDialogSlots >= NB_MAX_HOST_COMMANDS) {
      return 0ULL;
    }

    NSUInteger totalLen = (NSUInteger)spec_len;
    if (nb_rd_u32_le(spec_bytes + 0) != NB_DIALOG_SPEC_MAGIC ||
        nb_rd_u32_le(spec_bytes + 4) != NB_DIALOG_SPEC_VERSION) {
      return 0ULL;
    }
    uint32_t flags = nb_rd_u32_le(spec_bytes + 8);
    if ((flags & ~1U) != 0U) {
      return 0ULL;
    }
    BOOL canChooseDirs = (flags & 1U) != 0U;
    uint32_t extCount = nb_rd_u32_le(spec_bytes + 12);
    if (extCount > 128U) {
      return 0ULL;
    }
    NSUInteger off = 16U;
    NSString *title = nil;
    NSString *prompt = nil;
    NSString *defaultName = nil;
    NSString *defaultDir = nil;
    if (!nb_read_len_prefixed_utf8(spec_bytes, totalLen, &off, &title) ||
        !nb_read_len_prefixed_utf8(spec_bytes, totalLen, &off, &prompt) ||
        !nb_read_len_prefixed_utf8(spec_bytes, totalLen, &off, &defaultName) ||
        !nb_read_len_prefixed_utf8(spec_bytes, totalLen, &off, &defaultDir)) {
      return 0ULL;
    }
    NSMutableArray<NSString *> *exts = [NSMutableArray arrayWithCapacity:extCount];
    for (uint32_t i = 0U; i < extCount; i++) {
      NSString *ext = nil;
      if (!nb_read_len_prefixed_utf8(spec_bytes, totalLen, &off, &ext)) {
        return 0ULL;
      }
      if (ext.length > 0U) {
        [exts addObject:ext];
      }
    }
    if (off != totalLen) {
      return 0ULL;
    }

    if (app.dialogReqIdExhausted || app.nextDialogReqId == UINT64_MAX) {
      app.dialogReqIdExhausted = YES;
      return 0ULL;
    }
    uint64_t reqId = app.nextDialogReqId + 1ULL;
    app.nextDialogReqId = reqId;
    if (reqId == UINT64_MAX) {
      app.dialogReqIdExhausted = YES;
    }
    app.reservedDialogSlots += 1U;

    NbDialogRecord *rec = [[NbDialogRecord alloc] init];
    rec.reqId = reqId;
    rec.windowId = ctx.windowId;
    rec.kind = kind;
    rec.state = NB_DIALOG_STATE_PENDING;
    rec.status = NB_DIALOG_STATUS_CANCELLED;
    rec.completionToken = 1ULL;
    rec.paths = @[];
    app.dialogs[@(reqId)] = rec;
    ctx.activeDialogReqId = reqId;

    if (app.testSuppressSheetPresentation) {
      // Headless unit test mode: keeps full Pending record & reservation without spawning GUI sheet.
      return reqId;
    }

    NSSavePanel *panel = nil;
    if (kind == NB_DIALOG_KIND_SAVE) {
      panel = [NSSavePanel savePanel];
    } else {
      NSOpenPanel *op = [NSOpenPanel openPanel];
      nb_open_options(op, canChooseDirs, kind);
      panel = op;
    }
    if (panel == nil) {
      (void)nb_dialog_finalize_internal(app, rec, NB_DIALOG_STATUS_FAILED, @[@"panel_alloc_failed"], NO);
      return reqId;
    }
    if (title.length > 0U) panel.title = title;
    if (prompt.length > 0U) panel.prompt = prompt;
    if (defaultName.length > 0U) panel.nameFieldStringValue = defaultName;
    if (defaultDir.length > 0U) {
      panel.directoryURL = [NSURL fileURLWithPath:defaultDir isDirectory:YES];
    }
    if (exts.count > 0U) {
      NSMutableArray<UTType *> *utTypes = [NSMutableArray arrayWithCapacity:exts.count];
      for (NSString *ext in exts) {
        UTType *ut = [UTType typeWithFilenameExtension:ext];
        if (ut != nil) {
          [utTypes addObject:ut];
        }
      }
      if (utTypes.count > 0U) {
        panel.allowedContentTypes = utTypes;
      }
    }
    rec.panel = panel;

    __weak NbAppContext *weakApp = app;
    uint64_t expectedToken = rec.completionToken;
    [panel beginSheetModalForWindow:ctx.nsWindow
                  completionHandler:^(NSModalResponse resp) {
                    NbAppContext *strongApp = weakApp;
                    if (strongApp == nil) return;
                    NbDialogRecord *r = (NbDialogRecord *)strongApp.dialogs[@(reqId)];
                    if (r == nil || r.state != NB_DIALOG_STATE_PENDING ||
                        r.completionToken != expectedToken) {
                      return; // Discard stale/superseded AppKit callback
                    }
                    if (resp == NSModalResponseOK) {
                      NSMutableArray<NSString *> *selected = [NSMutableArray array];
                      if (r.kind == NB_DIALOG_KIND_SAVE) {
                        if (panel.URL != nil && panel.URL.path != nil) {
                          [selected addObject:panel.URL.path];
                        }
                      } else {
                        NSOpenPanel *op = (NSOpenPanel *)panel;
                        for (NSURL *u in op.URLs) {
                          if (u.path != nil) {
                            [selected addObject:u.path];
                          }
                        }
                      }
                      (void)nb_dialog_finalize_internal(
                          strongApp, r, NB_DIALOG_STATUS_SELECTED, selected, NO);
                    } else {
                      (void)nb_dialog_finalize_internal(
                          strongApp, r, NB_DIALOG_STATUS_CANCELLED, nil, NO);
                    }
                  }];
    return reqId;
  }
}

int32_t nb_host_dialog_cancel(int64_t app_handle, uint64_t req_id) {
  if (app_handle == 0 || req_id == 0ULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbDialogRecord *rec = (NbDialogRecord *)app.dialogs[@(req_id)];
    if (rec == nil || rec.state != NB_DIALOG_STATE_PENDING) {
      // Never overwrite an already-finalized Selected/Failed result!
      return 0;
    }
    return nb_dialog_finalize_internal(app, rec, NB_DIALOG_STATUS_CANCELLED, nil, YES) ? 1 : 0;
  }
}

int32_t nb_host_dialog_read(
    int64_t app_handle,
    uint64_t req_id,
    uint32_t *out_status,
    uint32_t *out_count,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes) {
  if (out_str_bytes != NULL) *out_str_bytes = 0;
  if (out_status != NULL) *out_status = 0U;
  if (out_count != NULL) *out_count = 0U;
  if (app_handle == 0 || req_id == 0ULL || str_cap < 0) {
    return NB_POLL_ERROR;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbDialogRecord *rec = (NbDialogRecord *)app.dialogs[@(req_id)];
    if (rec == nil || rec.state != NB_DIALOG_STATE_FINALIZED) {
      return 0;
    }
    NSMutableData *packed = [NSMutableData data];
    for (NSString *s in rec.paths) {
      NSData *u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
      uint32_t slen = (u8 != nil) ? (uint32_t)u8.length : 0U;
      nb_append_u32_le(packed, slen);
      if (slen > 0U) {
        [packed appendData:u8];
      }
    }
    if (packed.length > (NSUInteger)INT32_MAX) {
      return NB_POLL_ERROR;
    }
    if (out_str_bytes != NULL) {
      *out_str_bytes = (int32_t)packed.length;
    }
    if (out_status != NULL) {
      *out_status = rec.status;
    }
    if (out_count != NULL) {
      *out_count = (uint32_t)rec.paths.count;
    }
    if (packed.length > (NSUInteger)str_cap) {
      return NB_POLL_BUFFER_TOO_SMALL;
    }
    if (packed.length > 0U && out_str_buf != NULL) {
      memcpy(out_str_buf, packed.bytes, packed.length);
    }
    return 1;
  }
}

void nb_host_dialog_release(int64_t app_handle, uint64_t req_id) {
  if (app_handle == 0 || req_id == 0ULL) return;
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbDialogRecord *rec = (NbDialogRecord *)app.dialogs[@(req_id)];
    if (rec != nil && rec.state == NB_DIALOG_STATE_FINALIZED) {
      [app.dialogs removeObjectForKey:@(req_id)];
    }
  }
}

// A window with resting animation or blur may have no deadline to poll again.
// Both preferences share the same notification. The next query re-arms it.
static void nb_watch_accessibility(void) {
  static id observer;
  static BOOL asked;
  @autoreleasepool {
    asked = YES;
    if (observer == nil) {
      observer = [NSWorkspace.sharedWorkspace.notificationCenter
          addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification *note) {
                    (void)note;
                    if (!asked) return;
                    asked = NO;
                    for (NSWindow *window in NSApp.windows) {
                      if ([window.delegate isKindOfClass:[NbWindowDelegate class]]) {
                        NbWindowContext *win = ((NbWindowDelegate *)window.delegate).winCtx;
                        if (win.effects.count) {
                          win.lastNotifiedMetricsGen = 0;
                          [win.metalView syncDrawableMetricsAndEmit:YES];
                        }
                        [win.metalView viewDidChangeEffectiveAppearance];
                      }
                    }
                  }];
    }
  }
}

int32_t nb_host_prefers_reduced_motion(void) {
  @autoreleasepool {
    nb_watch_accessibility();
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 1 : 0;
  }
}

int32_t nb_host_prefers_reduced_transparency(void) {
  @autoreleasepool {
    nb_watch_accessibility();
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency ? 1 : 0;
  }
}

uint64_t nb_host_double_click_interval_ns(void) {
  @autoreleasepool {
    NSTimeInterval sec = [NSEvent doubleClickInterval];
    if (!isfinite(sec) || sec < 0.15) {
      sec = 0.5;
    } else if (sec > 2.0) {
      sec = 2.0;
    }
    return (uint64_t)(sec * 1000000000.0);
  }
}

// Phase 5.3 read-only soak counters: `[mono_pages, color_pages, glyph_cache, shapes, icons,
// atlas_evictions]` for a window resource domain or an app's main domain. Returns 0 when unresolved.
int32_t nb_host_bench_domain_counts(int64_t domain_or_app_handle, int32_t *out6) {
  if (out6 == NULL) return 0;
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) return 0;
    os_unfair_lock_lock(&domain->_lock);
    out6[0] = (int32_t)domain.monoPages.count;
    out6[1] = (int32_t)domain.colorPages.count;
    out6[2] = (int32_t)domain.glyphCache.count;
    out6[3] = (int32_t)domain.shapeTable.count;
    out6[4] = (int32_t)domain.iconTable.count;
    out6[5] = (int32_t)domain.atlasEvictions;
    os_unfair_lock_unlock(&domain->_lock);
    return 1;
  }
}

// `[app_windows, in_flight_cbs, live_apps, live_windows, live_domains, live_nswindows,
// live_views]`. After teardown, Metal may still retain gates without retaining their apps.
void nb_host_bench_process_counts(int64_t app_handle, int32_t *out7) {
  if (out7 == NULL) return;
  @autoreleasepool {
    out7[0] = 0;
    out7[1] = 0;
    if (app_handle != 0) {
      NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
      out7[0] = (int32_t)app.windows.count;
      out7[1] = nb_apple_app_in_flight_cb_count(app_handle);
    } else {
      for (NbGpuSubmitGate *gate in g_nb_bench_gates.allObjects) {
        out7[1] += atomic_load_explicit(&gate->_inFlight, memory_order_seq_cst);
      }
    }
    for (int i = 0; i < 5; i++) {
      out7[2 + i] = g_nb_bench_live[i] == nil ? 0 : (int32_t)g_nb_bench_live[i].allObjects.count;
    }
  }
}

// Queue one synthetic precise wheel event at the content center through the real dispatch path.
int32_t nb_host_bench_enqueue_scroll(int64_t window_handle, float dy_pt) {
  if (window_handle == 0) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.app == nil || !ctx.windowInitialized || ctx.metalView == nil) return 0;
    NSRect b = ctx.metalView.bounds;
    nb_event_append_scroll(
        ctx.app, ctx.windowId, nb_host_now_ns(), 0U, 0U, 1U, 0U,
        (float)NSMidX(b), (float)NSMidY(b), 0.0f, dy_pt);
    return 1;
  }
}

// Press the standard close button, which reaches MoonBit as a real CloseRequested signal.
int32_t nb_host_bench_request_close(int64_t window_handle) {
  if (window_handle == 0) return 0;
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx.nsWindow == nil || !ctx.windowInitialized) return 0;
    [ctx.nsWindow performClose:nil];
    return 1;
  }
}

#include "nb_ax_macos.inc.m"

// Called on the owner thread. Only complete batches are ever exposed to a shaper.
int32_t nb_mac_stage_font(int64_t handle, uint32_t slot, const uint8_t *bytes, int32_t count,
                          int32_t lo, int32_t hi, int32_t italic, const uint16_t *name, int32_t len,
                          const uint32_t *settings, int32_t words) {
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
    if (!app || !slot || slot > 255) return 0;
    @try {
      if (!app.pendingFonts) app.pendingFonts = [NSMutableDictionary dictionary];
      NSMutableArray *faces = app.pendingFonts[@(slot)] ?: [NSMutableArray array];
      NSMutableDictionary *item = [@{@"lo": @(lo), @"hi": @(hi), @"italic": @(italic)} mutableCopy];
      if (len > 0) {
        // An ordered list may resolve entirely to the UI face at shaping time.
        if (name[0] != 31) {
          CTFontRef installed = nb_named_font(name, len, 16, 400, false);
          if (!installed) return 0;
          CFRelease(installed);
        }
        item[@"name"] = [NSData dataWithBytes:name length:2 * (NSUInteger)len];
      } else {
        NSData *data = [NSData dataWithBytes:bytes length:(NSUInteger)count];
        // Collections were rejected before this call. Do not enumerate every named variable instance.
        id descriptor = CFBridgingRelease(CTFontManagerCreateFontDescriptorFromData(
            (__bridge CFDataRef)data));
        CTFontDescriptorRef desc = (__bridge CTFontDescriptorRef)descriptor;
        CTFontRef font = desc ? CTFontCreateWithFontDescriptor(desc, 16, NULL) : NULL;
        BOOL valid = font && CTFontGetGlyphCount(font) > 0;
        if (valid && lo != hi) {
          NSArray *axes = CFBridgingRelease(CTFontCopyVariationAxes(font));
          valid = NO;
          for (NSDictionary *axis in axes) {
            if ([axis[(__bridge NSString *)kCTFontVariationAxisIdentifierKey] intValue] == 0x77676874 &&
                [axis[(__bridge NSString *)kCTFontVariationAxisMinimumValueKey] doubleValue] <= lo &&
                [axis[(__bridge NSString *)kCTFontVariationAxisMaximumValueKey] doubleValue] >= hi) valid = YES;
          }
        }
        if (font) CFRelease(font);
        if (!valid) {
          [app.pendingFonts removeObjectForKey:@(slot)];
          return 0;
        }
        item[@"descriptor"] = descriptor;
      }
      if (words) {
        NSMutableArray *features = [NSMutableArray array];
        NSMutableDictionary *axes = [NSMutableDictionary dictionary];
        for (int i = 0; i + 1 < words; i += 2) {
          uint32_t tag = settings[i], bits = settings[i + 1];
          if (tag >> 31) {
            float value; memcpy(&value, &bits, sizeof(value));
            axes[@(tag & 0x7fffffff)] = @(value);
          } else {
            uint32_t be = CFSwapInt32HostToBig(tag);
            NSString *name4 = [[NSString alloc] initWithBytes:&be length:4 encoding:NSASCIIStringEncoding];
            [features addObject:@{(__bridge NSString *)kCTFontOpenTypeFeatureTag: name4,
                                  (__bridge NSString *)kCTFontOpenTypeFeatureValue: @(bits)}];
          }
        }
        item[@"features"] = features;
        item[@"axes"] = axes;
      }
      [faces addObject:item];
      app.pendingFonts[@(slot)] = faces;
      return 1;
    } @catch (NSException *error) {
      [app.pendingFonts removeObjectForKey:@(slot)];
      return 0;
    }
  }
}

void nb_default_font(int64_t handle, uint32_t slot);
int32_t nb_missing_font(int64_t handle, uint32_t window, uint32_t shape) {
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
    NbResourceDomain *d = app.windows[@(window)].domain ?: app.mainDomain;
    os_unfair_lock_lock(&d->_lock);
    NbHostShapedParagraph *p = d.shapeTable[@(shape)];
    os_unfair_lock_unlock(&d->_lock);
    for (int i = 0; i < p.lineCount; i++) {
      CTLineRef line = p.lines[i].ct_line;
      if (!line) continue;
      for (id item in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef r = (__bridge CTRunRef)item;
        NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(r);
        CTFontRef f = (__bridge CTFontRef)attrs[(__bridge NSString *)kCTFontAttributeName];
        NSString *name = f ? CFBridgingRelease(CTFontCopyPostScriptName(f)) : nil;
        if ([name hasSuffix:@"LastResort"]) return 1;
        for (CFIndex j = 0; j < CTRunGetGlyphCount(r); ++j) {
          CGGlyph glyph;
          CTRunGetGlyphs(r, CFRangeMake(j,1), &glyph);
          if (!glyph) return 1;
        }
      }
    }
    return 0;
  }
}

void nb_mac_publish_fonts(int64_t handle) {
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
    if (!app.pendingFonts.count) return;
    NSMutableDictionary *next = [app.appFonts mutableCopy] ?: [NSMutableDictionary dictionary];
    [next addEntriesFromDictionary:app.pendingFonts];
    app.appFonts = next;
    app.pendingFonts = nil;
    nb_default_font(handle, app.defaultFontSlot);
  }
}

void nb_default_font(int64_t handle, uint32_t slot) {
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
    app.defaultFontSlot = slot;
    NSMutableSet *domains = [NSMutableSet setWithObject:app.mainDomain];
    for (NbWindowContext *window in app.windows.allValues) {
      if (window.domain) [domains addObject:window.domain];
    }
    for (NbResourceDomain *domain in domains) {
      nb_host_app_bump_font_epoch((int64_t)(uintptr_t)(__bridge void *)domain);
    }
  }
}

// Desktop coordinates start at the upper left of the primary screen.
static void nb_outer(NSRect r, double top, double *v) {
  v[0] = r.origin.x; v[1] = top - NSMaxY(r);
  v[2] = r.size.width; v[3] = r.size.height;
}

static NSView *nb_material_view(int kind) {
  if (kind == 7) {
    Class glass = NSClassFromString(@"NSGlassEffectView");
    if (glass) return [[glass alloc] initWithFrame:NSZeroRect];
  }
  static const NSVisualEffectMaterial choices[] = {
      NSVisualEffectMaterialSidebar, NSVisualEffectMaterialHeaderView, NSVisualEffectMaterialMenu,
      NSVisualEffectMaterialPopover, NSVisualEffectMaterialHUDWindow, NSVisualEffectMaterialUnderWindowBackground};
  NSVisualEffectView *view = [NSVisualEffectView new];
  view.material = choices[MIN(kind, 6) - 1];
  view.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  view.state = NSVisualEffectStateActive;
  return view;
}

int32_t nb_host_window_op(int64_t handle, uint32_t id, int32_t op, double *v,
                          const uint16_t *text, int32_t len) {
  @autoreleasepool {
    if (op == 32) { v[0] = (NSEvent.modifierFlags & NSEventModifierFlagCapsLock) != 0; return 1; }
    if (op == 0) {
      NSArray<NSScreen *> *screens = NSScreen.screens;
      if (id >= screens.count) return 0;
      NSScreen *d = screens[id];
      double top = NSMaxY(screens.firstObject.frame);
      nb_outer(d.frame, top, v);
      nb_outer(d.visibleFrame, top, v + 4);
      v[8] = nb_screen_display_id(d); v[9] = d.backingScaleFactor; v[10] = id == 0;
      return 1;
    }
    NbWindowContext *ctx = ((__bridge NbAppContext *)(void *)(uintptr_t)handle).windows[@(id)];
    NSWindow *w = ctx.nsWindow;
    if (!w) return 0;
    if (op == 30) {
      NSUInteger rank = !w.visible || w.miniaturized ? NSNotFound : [NSApp.orderedWindows indexOfObjectIdenticalTo:w];
      v[0] = rank == NSNotFound ? -1 : (double)rank;
      return 1;
    }
    if (op == 31) { ctx.quietShow = YES; return 1; }
    if (op == 24 && len > 0) {
      NSPoint point = NSMakePoint(v[0], v[1]);
      if (!(v[4] >= 1 && v[4] <= len)) return 0;
      NSUInteger n = (NSUInteger)v[4];
      NSString *word = [NSString stringWithCharacters:text length:n];
      NSString *caption = [NSString stringWithCharacters:text+n length:len-n];
      NSFont *font = CFBridgingRelease(nb_create_face_font(ctx.app, (uint32_t)v[2], v[3]));
      if (!font) return 0;
      NSAttributedString *entry = [[NSAttributedString alloc] initWithString:word attributes:@{NSFontAttributeName:font}];
      NSView *view = ctx.metalView;
      BOOL vMenu = caption.length != 0;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (!view.window) return;
        if (vMenu) {
          NSMenu *menu = [NSMenu new];
          menu.autoenablesItems = NO;
          [menu addItemWithTitle:caption action:nil keyEquivalent:@""];
          if (![menu popUpMenuPositioningItem:nil atLocation:point inView:view]) return;
        }
        [view showDefinitionForAttributedString:entry atPoint:point];
      });
      return 1;
    }
    if (op == 23) return nb_lock(ctx, (uint32_t)v[0], v[1] != 0);
    BOOL on = v[0] != 0;
    switch (op) {
      case 19:
        if (ctx.isInspectorPanel || w.visible) return 0;
        if (len) w.tabbingIdentifier = [NSString stringWithCharacters:text length:len];
        w.tabbingMode = len ? NSWindowTabbingModePreferred : NSWindowTabbingModeDisallowed;
        break;
      case 20:
        if (ctx.isInspectorPanel || w.tabbingMode == NSWindowTabbingModeDisallowed) return 0;
        switch ((int)v[0]) {
          case 1: [w mergeAllWindows:nil]; break;
          case 2: [w moveTabToNewWindow:nil]; break;
          case 3: [w selectNextTab:nil]; break;
          case 4: [w selectPreviousTab:nil]; break;
          default: return 0;
        }
        break;
      case 1: {
        nb_outer(w.frame, NSMaxY(NSScreen.screens.firstObject.frame), v);
        NSSize lo = w.contentMinSize, hi = w.contentMaxSize, ratio = w.contentAspectRatio;
        v[4] = lo.width; v[5] = lo.height;
        if (hi.width <= 1000000) { v[6] = hi.width; v[7] = hi.height; }
        v[8] = ratio.height ? ratio.width / ratio.height : 0;
        v[9] = !!(w.styleMask & NSWindowStyleMaskResizable);
        v[10] = !!(w.styleMask & NSWindowStyleMaskFullScreen);
        v[11] = w.miniaturized; v[12] = w.zoomed;
        break;
      }
      case 2: w.title = [NSString stringWithCharacters:text length:len]; break;
      case 3: w.documentEdited = on; break;
      case 4: w.representedURL = len ? [NSURL fileURLWithPath:
                [NSString stringWithCharacters:text length:len]] : nil; break;
      case 5:
        if (w.styleMask & NSWindowStyleMaskFullScreen) return 0;
        [w setFrame:NSMakeRect(v[0], NSMaxY(NSScreen.screens.firstObject.frame) - v[1] - v[3],
                               v[2], v[3]) display:YES];
        break;
      case 6:
        w.contentMinSize = NSZeroSize;
        w.contentMaxSize = v[2] ? NSMakeSize(v[2], v[3]) : NSMakeSize(FLT_MAX, FLT_MAX);
        w.contentMinSize = NSMakeSize(v[0], v[1]);
        if (v[4]) w.contentAspectRatio = NSMakeSize(v[4], 1);
        else w.contentResizeIncrements = NSMakeSize(1, 1);
        break;
      case 7:
        w.styleMask = on ? w.styleMask | NSWindowStyleMaskResizable
                         : w.styleMask & ~NSWindowStyleMaskResizable;
        break;
      case 8: if (!!(w.styleMask & NSWindowStyleMaskFullScreen) != on) [w toggleFullScreen:nil]; break;
      case 9: if (w.miniaturized != on) { if (on) [w miniaturize:nil]; else [w deminiaturize:nil]; } break;
      case 10: if (w.zoomed != on) [w zoom:nil]; break;
      case 11: w.level = on ? NSFloatingWindowLevel : NSNormalWindowLevel; break;
      case 12:
        if (on && (w.collectionBehavior & NSWindowCollectionBehaviorMoveToActiveSpace)) return 0;
        w.collectionBehavior = on ? w.collectionBehavior | NSWindowCollectionBehaviorCanJoinAllSpaces
                                  : w.collectionBehavior & ~NSWindowCollectionBehaviorCanJoinAllSpaces;
        break;
      case 13:
      case 22:
      case 25: {
        if (op == 25 && v[13] == -1) return 1;
        if (ctx.plane || (op == 13 ? ctx.effects.count != 0 : ctx.passThrough)) return 0;
        if (op == 13 && ctx.passThrough == on) return 1;
        if (op != 13) {
          if (ctx.effects.count && ctx.singleMaterial != (op == 22)) return !on;
          if (op == 25 && !(v[13] >= 0 && v[13] < 8 && v[13] == floor(v[13]))) return 0;
          if (on && !(v[0] >= 1 && v[0] <= 7)) return 0;
        }
        if (on && !ctx.presentTracker.alphaPSO) {
          ctx.presentTracker.alphaPSO = nb_metal_cover_pipeline(ctx.metalView.metalLayer.device, YES);
          if (!ctx.presentTracker.alphaPSO) return 0;
        }
        if (op == 13) ctx.passThrough = on;
        else {
          int slot = op == 22 ? 0 : (int)v[13];
          NbBackdrop *b = ctx.effects[@(slot)];
          if (!on && !b) return 1;
          if (!on) {
            [b removeFromSuperview];
            [ctx.effects removeObjectForKey:@(slot)];
          } else {
            ctx.singleMaterial = op == 22;
            if (!b) {
              if (!ctx.effects) ctx.effects = [NSMutableDictionary new];
              ctx.effects[@(slot)] = b = [NbBackdrop new];
              b.wantsLayer = YES;
              b.layer.masksToBounds = YES;
              NSView *above = ctx.metalView;
              for (int j=7; j>slot; --j) if (ctx.effects[@(j)]) above = ctx.effects[@(j)];
              [ctx.metalView.superview addSubview:b positioned:NSWindowBelow relativeTo:above];
            }
            if (b.kind != (int)v[0]) {
              [b.effect removeFromSuperview];
              b.kind = (int)v[0];
              b.effect = nb_material_view(b.kind);
              b.effect.wantsLayer = YES;
              b.effect.layer.masksToBounds = YES;
              [b addSubview:b.effect];
            }
            b.effect.appearance = [NSAppearance appearanceNamed:v[2] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
            b.rect = NSMakeRect(v[4],v[5],v[6],v[7]);
            b.clip = op == 25 ? NSMakeRect(v[8],v[9],v[10],v[11]) : NSZeroRect;
            b.radius = op == 25 ? v[12] : 0;
            b.tint = v[2] ? 0.88f : 0.62f;
          }
          NbMaterial m = ctx.presentTracker.material;
          m.slots[slot].surface = (uint32_t)v[3];
          ctx.presentTracker.material = ctx.effects.count ? m : (NbMaterial){0};
          on = ctx.effects.count != 0;
        }
        if (!on) {
          ctx.presentTracker.alphaPSO = nil;
          ctx.presentTracker.alphaBacking = nil;
        }
        ctx.metalView.metalLayer.opaque = !on;
        w.opaque = !on;
        w.backgroundColor = on ? NSColor.clearColor : NSColor.windowBackgroundColor;
        // Node placements already accompany a submission. Never request another for motion.
        if (op != 25 || !v[0]) ctx.lastNotifiedMetricsGen = 0;
        [ctx.metalView syncDrawableMetricsAndEmit:op != 25 || !v[0]];
        break;
      }
      case 14: {
        SEL action = nb_standard_action((int)v[0]);
        return action && w.isKeyWindow && [NSApp sendAction:action to:nil from:w];
      }
      case 16:
        w.sharingType = on ? NSWindowSharingNone : NSWindowSharingReadOnly;
        break;
      case 17: {
        if (w.styleMask & NSWindowStyleMaskFullScreen) return 0;
        if (!(v[0] >= 1 && v[1] >= 1 && v[0] <= 1000000 && v[1] <= 1000000)) return 0;
        NSRect cur = w.frame;
        NSRect target = [w frameRectForContentRect:NSMakeRect(0, 0, v[0], v[1])];
        target.origin.x = cur.origin.x;
        target.origin.y = NSMaxY(cur) - target.size.height;
        NSScreen *scr = w.screen ?: NSScreen.screens.firstObject;
        if (scr) {
          NSRect vis = scr.visibleFrame;
          if (target.size.width > vis.size.width) target.size.width = vis.size.width;
          if (target.size.height > vis.size.height) target.size.height = vis.size.height;
          if (NSMaxX(target) > NSMaxX(vis)) target.origin.x = NSMaxX(vis) - target.size.width;
          if (target.origin.x < vis.origin.x) target.origin.x = vis.origin.x;
          if (target.origin.y < vis.origin.y) target.origin.y = vis.origin.y;
          if (NSMaxY(target) > NSMaxY(vis)) target.origin.y = NSMaxY(vis) - target.size.height;
        }
        [w setFrame:target display:YES];
        break;
      }
      case 18:
        ctx.hasTrafficLightOrigin = on;
        if (on) {
          ctx.trafficLightOrigin = NSMakePoint(v[1], v[2]);
          nb_apply_traffic_light_position(ctx);
        } else {
          nb_clear_traffic_light_observers(ctx);
          NSWindowButton btns[3] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
          for (NSUInteger i = 0; i < ctx.savedTrafficLights.count && i < 3; i++)
            [[w standardWindowButton:btns[i]] setFrameOrigin:[ctx.savedTrafficLights[i] pointValue]];
        }
        if (ctx.metalView != nil) [ctx.metalView syncDrawableMetricsAndEmit:YES];
        break;
      default: return 0;
    }
    return 1;
  }
}

int32_t nb_perform_haptic(int32_t pattern) {
  if (![NSThread isMainThread]) return 0;
  id<NSHapticFeedbackPerformer> device = NSHapticFeedbackManager.defaultPerformer;
  if (!device) return 0;
  [device performFeedbackPattern:pattern == 0 ? NSHapticFeedbackPatternAlignment :
      pattern == 1 ? NSHapticFeedbackPatternLevelChange : NSHapticFeedbackPatternGeneric
      performanceTime:NSHapticFeedbackPerformanceTimeNow];
  return 1;
}

void nb_host_display(int64_t handle, uint32_t id, int32_t mode, float *v) {
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
  NbWindowContext *ctx = app.windows[@(id)];
  NSScreen *screen = ctx.nsWindow.screen;
  CAMetalLayer *layer = ctx.metalView.metalLayer;
  if (!layer || !screen) return;
  v[1] = [screen canRepresentDisplayGamut:NSDisplayGamutP3];
  v[2] = (float)screen.maximumExtendedDynamicRangeColorComponentValue;
  v[3] = (float)screen.maximumPotentialExtendedDynamicRangeColorComponentValue;
  v[5] = v[3] > 1;
  BOOL hdr = mode == 2 && v[5];
  BOOL wide = (hdr || (mode && v[1])) && !ctx.plane && !ctx.presentTracker.alphaPSO && nb_metal_wide(app);
  v[0] = wide ? (hdr ? 2 : 1) : 0;
  ctx.presentTracker.headroom = hdr ? fminf(v[2], fmaxf(1,ctx.presentTracker.headroom) + 0.5f) : 1;
  v[6] = wide && hdr && ctx.presentTracker.headroom < v[2];
  MTLPixelFormat fmt = wide ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB;
  if (fmt == layer.pixelFormat && layer.wantsExtendedDynamicRangeContent == (wide && hdr)) return;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGColorSpaceRef space = wide ? CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB) : NULL;
  layer.pixelFormat = fmt;
  layer.colorspace = space;
  if (space) CGColorSpaceRelease(space);
  layer.wantsExtendedDynamicRangeContent = wide && hdr;
  ctx.presentTracker.damage = wide ? nil : [NbMetalDamage fromEnvironment];
  [CATransaction commit];
}
