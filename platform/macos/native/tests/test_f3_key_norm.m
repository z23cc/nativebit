// Standalone macOS host F3 regression suite (`docs/phase2-batch2-spec.md` §2.1 & §5).
// Compiled and executed in `macos-host` CI with `-fobjc-arc -Wall -Wextra -Werror -O2`.
// Includes `nb_window_macos.m` directly so static `nb_key_base_chars` / `nb_truncate_unmod_u16`
// AND real `NbMetalView` `keyDown:` / `keyUp:` / `interpretKeyEvents:` paths are all verified
// without polluting production FFI exports or `platform/macos/moon.pkg`.

#import <Cocoa/Cocoa.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "platform/macos/native/nb_host.h"
#include "platform/macos/native/nb_window_macos.m"

@interface NbFakeKeyEvent : NSEvent
@property(nonatomic, assign) NSEventType fakeType;
@property(nonatomic, assign) unsigned short fakeKeyCode;
@property(nonatomic, assign) NSEventModifierFlags fakeModFlags;
@property(nonatomic, assign) BOOL fakeRepeat;
@property(nonatomic, copy) NSString *fakeTranslated;
@property(nonatomic, copy) NSString *fakeIgnoring;
@property(nonatomic, assign) int applyCallCount;
@property(nonatomic, assign) NSEventModifierFlags lastApplyMask;
@end

@implementation NbFakeKeyEvent
- (NSEventType)type {
  return self.fakeType ? self.fakeType : NSEventTypeKeyDown;
}
- (unsigned short)keyCode {
  return self.fakeKeyCode;
}
- (NSEventModifierFlags)modifierFlags {
  return self.fakeModFlags;
}
- (BOOL)isARepeat {
  return self.fakeRepeat;
}
- (NSTimeInterval)timestamp {
  return 1.0;
}
- (NSString *)charactersIgnoringModifiers {
  return self.fakeIgnoring;
}
- (NSString *)charactersByApplyingModifiers:(NSEventModifierFlags)modifiers {
  self.applyCallCount += 1;
  self.lastApplyMask = modifiers;
  return self.fakeTranslated;
}
@end

@interface NbTestImeMetalView : NbMetalView
@property(nonatomic, weak) NSEvent *expectedOrigEvent;
@property(nonatomic, copy) NSString *injectInsertText;
@property(nonatomic, assign) NSUInteger observedBudgetAtInterpret;
@property(nonatomic, assign) int interpretCalls;
@end

@implementation NbTestImeMetalView
- (void)interpretKeyEvents:(NSArray<NSEvent *> *)eventArray {
  self.interpretCalls += 1;
  assert(eventArray.count == 1U);
  assert(eventArray[0] == self.expectedOrigEvent);
  self.observedBudgetAtInterpret = self.winCtx.imeCapturedBudgetRemaining;
  if (self.injectInsertText != nil) {
    [self insertText:self.injectInsertText replacementRange:NSMakeRange(NSNotFound, 0)];
  }
}
@end

static uint16_t read_u16_le(const uint8_t *p) {
  uint16_t v = 0;
  memcpy(&v, p, 2);
  return v;
}

static uint32_t read_u32_le(const uint8_t *p) {
  uint32_t v = 0;
  memcpy(&v, p, 4);
  return v;
}

static uint64_t read_u64_le(const uint8_t *p) {
  uint64_t v = 0;
  memcpy(&v, p, 8);
  return v;
}

static NbAppContext *make_test_app(void) {
  NbAppContext *app = [[NbAppContext alloc] init];
  app.dispatchLedger = [NSMutableData data];
  app.eventGroups = [NSMutableDictionary dictionary];
  app.hostCommands = [NSMutableDictionary dictionary];
  app.outstandingBarriers = [NSMutableDictionary dictionary];
  app.imeSpills = [NSMutableDictionary dictionary];
  app.windows = [NSMutableDictionary dictionary];
  app.displayLinks = [NSMutableDictionary dictionary];
  app.nextGroupHandle = 1ULL;
  app.nextHostCmdHandle = 1ULL;
  app.nextSpillId = 1ULL;
  app.nextWindowId = 1U;
  return app;
}

static void clear_test_app_queue(NbAppContext *app) {
  [app.dispatchLedger setLength:0];
  [app.eventGroups removeAllObjects];
  [app.hostCommands removeAllObjects];
  [app.outstandingBarriers removeAllObjects];
  app.barrierPendingSerial = 0ULL;
  app.barrierWindowId = 0U;
  app.pendingDeferredEvent = nil;
}

static int32_t drain_test_events(NbAppContext *app, uint8_t *buf, int32_t cap) {
  int64_t h = (int64_t)(uintptr_t)(__bridge void *)app;
  return nb_host_poll_events(h, 0, buf, cap);
}

static NbWindowContext *make_test_window_ctx(NbAppContext *app) {
  NbWindowContext *ctx = [[NbWindowContext alloc] init];
  ctx.app = app;
  ctx.windowId = 1U;
  ctx.imeMirrorText = [NSMutableString string];
  ctx.imeSelectedRange = NSMakeRange(0, 0);
  ctx.imeMarkedRange = NSMakeRange(NSNotFound, 0);
  ctx.imeCapturedInterps = [NSMutableArray array];
  ctx.pendingEditSeqs = [NSMutableArray array];
  return ctx;
}

int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];

    // 1. Command+q translated (Russian ignoring='й') -> 1 call, Command mask, translatedCommandQ=YES
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 12;
      ev.fakeTranslated = @"q";
      ev.fakeIgnoring = @"\u0439";
      BOOL isCmdQ = NO;
      NSString *w = nb_key_base_chars(ev, 8U, &isCmdQ);
      assert(ev.applyCallCount == 1);
      assert(ev.lastApplyMask == NSEventModifierFlagCommand);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == YES);
    }

    // 2. Non-command (mods=0) -> mask 0, translatedCommandQ=NO even when char is 'q'
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 12;
      ev.fakeTranslated = @"q";
      ev.fakeIgnoring = @"q";
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 0U, &isCmdQ);
      assert(ev.applyCallCount == 1);
      assert(ev.lastApplyMask == 0);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == NO);
    }

    // 3. nil / empty translation -> fallback to charactersIgnoringModifiers, NEVER authorizes Cmd+Q
    {
      NbFakeKeyEvent *evNil = [[NbFakeKeyEvent alloc] init];
      evNil.fakeKeyCode = 12;
      evNil.fakeTranslated = nil;
      evNil.fakeIgnoring = @"q";
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(evNil, 8U, &isCmdQ);
      assert(evNil.applyCallCount == 1);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == NO);

      NbFakeKeyEvent *evEmpty = [[NbFakeKeyEvent alloc] init];
      evEmpty.fakeKeyCode = 12;
      evEmpty.fakeTranslated = @"";
      evEmpty.fakeIgnoring = @"q";
      isCmdQ = YES;
      w = nb_key_base_chars(evEmpty, 8U, &isCmdQ);
      assert(evEmpty.applyCallCount == 1);
      assert([w isEqualToString:@"q"]);
      assert(isCmdQ == NO);
    }

    // 4. Multi-char translated starting with 'q' -> NEVER authorizes Cmd+Q
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 12;
      ev.fakeTranslated = @"qx";
      ev.fakeIgnoring = @"q";
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 8U, &isCmdQ);
      assert(ev.applyCallCount == 1);
      assert([w isEqualToString:@"qx"]);
      assert(isCmdQ == NO);
    }

    // 5. Both nil -> empty string @""
    {
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 47;
      ev.fakeTranslated = nil;
      ev.fakeIgnoring = nil;
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 8U, &isCmdQ);
      assert([w isEqualToString:@""]);
      assert(isCmdQ == NO);
    }

    // 6. Surrogate-pair-safe 1024 UTF-16 truncation (1023 'a' + U+1F600 -> 1023 units)
    {
      NSMutableString *big = [NSMutableString stringWithCapacity:1026];
      for (int i = 0; i < 1023; i++) [big appendString:@"a"];
      [big appendString:@"\U0001F600"];
      assert(big.length == 1025U);
      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 0;
      ev.fakeTranslated = big;
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(ev, 0U, &isCmdQ);
      assert(w.length == 1023U);
      assert(isCmdQ == NO);
    }

    // 7. Real NbMetalView keyDown:/keyUp:: P3.1 Cmd+Q no longer emits window-local CloseRequested
    //    (routed exclusively via mainMenu -> terminate: -> AppQuitRequested), plus Cmd+Shift+Q,
    //    fallback, Ctrl+Repeat, KeyUp.
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      uint8_t evBuf[8192];

      // 7a. P3.1: Direct view keyDown Cmd+Q MUST emit Key (kind=3), NOT CloseRequested (kind=4)!
      NbFakeKeyEvent *qDown = [[NbFakeKeyEvent alloc] init];
      qDown.fakeKeyCode = 12;
      qDown.fakeModFlags = NSEventModifierFlagCommand;
      qDown.fakeRepeat = NO;
      qDown.fakeTranslated = @"q";
      qDown.fakeIgnoring = @"\u0439";
      [view keyDown:qDown];
      assert(qDown.applyCallCount == 1);
      int32_t n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      const uint8_t *b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 8U);
      assert(b[22] == 0U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'q');

      // 7b. P3.1: applicationShouldTerminate: returns NSTerminateCancel + queues AppQuitRequested(token)
      //     (non-modal one-shot quit-token handshake, zero NSTerminateLater modal deadlock).
      {
        NbAppDelegate *del = [[NbAppDelegate alloc] init];
        del.app = app;
        app.testSuppressTerminateCall = YES;
        NSApplicationTerminateReply r1 = [del applicationShouldTerminate:NSApp];
        assert(r1 == NSTerminateCancel);
        assert(app.pendingQuitToken != 0ULL);
        uint64_t tok1 = app.pendingQuitToken;
        // Repeated request while pending does NOT allocate a duplicate token
        NSApplicationTerminateReply r1dup = [del applicationShouldTerminate:NSApp];
        assert(r1dup == NSTerminateCancel);
        assert(app.pendingQuitToken == tok1);

        NbDispatchEntry entries[4];
        int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
        int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
        assert(dn == 1);
        assert(entries[0].channel == NB_DISPATCH_CHAN_HOST_CMD);
        assert(entries[0].barrier_serial != 0ULL);
        uint32_t meta4[4] = {0};
        uint64_t u64v = 0ULL;
        float xy2[2] = {0};
        uint8_t sbuf[64];
        int32_t strBytes = 0;
        int32_t ok = nb_host_take_host_command(
            appH, entries[0].payload_handle, meta4, &u64v, xy2, sbuf,
            (int32_t)sizeof(sbuf), &strBytes);
        assert(ok == 1 && strBytes == 0);
        assert(meta4[0] == NB_HOST_CMD_APP_QUIT_REQUESTED);
        assert(u64v == tok1);
        nb_host_ack_barrier(appH, entries[0].barrier_serial);
        assert(app.barrierPendingSerial == 0ULL);

        // Cancel quit clears pending token; stale confirm is rejected.
        assert(nb_host_app_cancel_quit(appH, tok1 + 1ULL) == 0);
        assert(nb_host_app_cancel_quit(appH, tok1) == 1);
        assert(nb_host_app_confirm_quit(appH, tok1) == 0);

        // Re-request quit, then confirm -> authorized second applicationShouldTerminate: returns NSTerminateNow.
        assert([del applicationShouldTerminate:NSApp] == NSTerminateCancel);
        uint64_t tok2 = app.pendingQuitToken;
        assert(tok2 != 0ULL && tok2 != tok1);
        assert(nb_host_app_confirm_quit(appH, tok2) == 1);
        NSApplicationTerminateReply r2 = [del applicationShouldTerminate:NSApp];
        assert(r2 == NSTerminateNow);
        assert(app.pendingQuitToken == 0ULL && app.authorizedQuitToken == 0ULL);
        clear_test_app_queue(app);
      }

      // 7c. Fallback nil with ignoring='q' and vk=12 -> MUST emit Key (kind=3), NOT CloseRequested!
      clear_test_app_queue(app);
      NbFakeKeyEvent *qFallback = [[NbFakeKeyEvent alloc] init];
      qFallback.fakeKeyCode = 12;
      qFallback.fakeModFlags = NSEventModifierFlagCommand;
      qFallback.fakeRepeat = NO;
      qFallback.fakeTranslated = nil;
      qFallback.fakeIgnoring = @"q";
      [view keyDown:qFallback];
      assert(qFallback.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 8U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'q');

      // 7d. Cmd+Shift+Q -> Key(mods=9, unmod='Q'), NOT CloseRequested
      clear_test_app_queue(app);
      NbFakeKeyEvent *qShift = [[NbFakeKeyEvent alloc] init];
      qShift.fakeKeyCode = 12;
      qShift.fakeModFlags = NSEventModifierFlagCommand | NSEventModifierFlagShift;
      qShift.fakeRepeat = NO;
      qShift.fakeTranslated = @"Q";
      qShift.fakeIgnoring = @"Q";
      [view keyDown:qShift];
      assert(qShift.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 9U);
      assert(b[22] == 0U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'Q');

      // 7e. Cmd+Shift+. fallback '>' -> Key(mods=9, unmod='>')
      clear_test_app_queue(app);
      NbFakeKeyEvent *cmdShiftDot = [[NbFakeKeyEvent alloc] init];
      cmdShiftDot.fakeKeyCode = 47;
      cmdShiftDot.fakeModFlags = NSEventModifierFlagCommand | NSEventModifierFlagShift;
      cmdShiftDot.fakeRepeat = NO;
      cmdShiftDot.fakeTranslated = nil;
      cmdShiftDot.fakeIgnoring = @">";
      [view keyDown:cmdShiftDot];
      assert(cmdShiftDot.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 9U);
      assert(read_u16_le(b + 40) == (uint16_t)'>');

      // 7f. Ctrl+N repeat -> Key(mods=2, phase=2 Repeat, unmod='n')
      clear_test_app_queue(app);
      NbFakeKeyEvent *ctrlNRep = [[NbFakeKeyEvent alloc] init];
      ctrlNRep.fakeKeyCode = 45;
      ctrlNRep.fakeModFlags = NSEventModifierFlagControl;
      ctrlNRep.fakeRepeat = YES;
      ctrlNRep.fakeTranslated = @"n";
      ctrlNRep.fakeIgnoring = @"n";
      [view keyDown:ctrlNRep];
      assert(ctrlNRep.applyCallCount == 1);
      assert(ctrlNRep.lastApplyMask == 0);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n == 44);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 2U);
      assert(b[22] == 2U); // Repeat
      assert(read_u16_le(b + 40) == (uint16_t)'n');

      // 7g. keyUp with 1025-unit string -> Key(phase=1 Up, unmodLen=1023)
      clear_test_app_queue(app);
      NSMutableString *big = [NSMutableString stringWithCapacity:1026];
      for (int i = 0; i < 1023; i++) [big appendString:@"b"];
      [big appendString:@"\U0001F600"];
      NbFakeKeyEvent *kUp = [[NbFakeKeyEvent alloc] init];
      kUp.fakeType = NSEventTypeKeyUp;
      kUp.fakeKeyCode = 11;
      kUp.fakeModFlags = 0;
      kUp.fakeTranslated = big;
      [view keyUp:kUp];
      assert(kUp.applyCallCount == 1);
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n > 40);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(b[22] == 1U); // Up
      assert(read_u16_le(b + 24) == 1023U);
    }

    // 8. Active IME keyDown: passes original NSEvent to interpretKeyEvents:, computes exact
    //    truncated unmod budget, and emits single Key with SpillRef for 34k insertText.
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      ctx.imeActive = YES;
      ctx.imeSessionId = 7U;
      NbTestImeMetalView *view =
          [[NbTestImeMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      uint8_t evBuf[8192];

      NSMutableString *wireBig = [NSMutableString stringWithCapacity:1026];
      for (int i = 0; i < 1023; i++) [wireBig appendString:@"a"];
      [wireBig appendString:@"\U0001F600"];

      NSMutableString *insert34k = [NSMutableString stringWithCapacity:34000];
      for (int i = 0; i < 34000; i++) [insert34k appendString:@"z"];

      NbFakeKeyEvent *ev = [[NbFakeKeyEvent alloc] init];
      ev.fakeKeyCode = 6;
      ev.fakeModFlags = 0;
      ev.fakeTranslated = wireBig;
      ev.fakeIgnoring = @"z";
      view.expectedOrigEvent = ev;
      view.injectInsertText = insert34k;

      [view keyDown:ev];
      assert(ev.applyCallCount == 1);
      assert(view.interpretCalls == 1);
      NSUInteger expectedPadded = ((1023U * 2U) + 3U) & ~(NSUInteger)3;
      NSUInteger expectedBudget = NB_MAX_EVENT_RECORD_BYTES - (16U + 24U + expectedPadded);
      assert(view.observedBudgetAtInterpret == expectedBudget);

      int32_t n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      const uint8_t *b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 24) == 1023U); // unmodLen
      assert(read_u16_le(b + 26) == 1U);    // interpCount
      assert(read_u32_le(b + 28) == 7U);    // sessionId
      assert(read_u64_le(b + 32) == 1ULL);  // editSeq

      // Locate single SpillRef sub-record right after padded unmod_chars
      NSUInteger subOff = 40U + expectedPadded;
      assert(subOff + 12U == (NSUInteger)n);
      assert(read_u16_le(b + subOff + 0) == 4U);  // SpillRef tag
      assert(read_u16_le(b + subOff + 2) == 12U); // sub_len
      uint64_t handle = read_u64_le(b + subOff + 4);
      assert(handle != 0ULL);
      NbImeSpillPayload *spill = app.imeSpills[@(handle)];
      assert(spill != nil);
      assert(spill.text.length == 34000U);
      assert(ctx.imeMirrorText.length == 34000U);

      // Synthetic IME-only outside keyDown keeps unmodLen == 0 and synthetic flag set
      clear_test_app_queue(app);
      [view insertText:@"ok" replacementRange:NSMakeRange(NSNotFound, 0)];
      n = drain_test_events(app, evBuf, (int32_t)sizeof(evBuf));
      assert(n >= 40);
      b = evBuf;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u32_le(b + 16) == NB_KEY_CODE_SYNTHETIC_IME);
      assert((b[23] & NB_KEY_FLAG_SYNTHETIC_IME_ONLY) != 0U);
      assert(read_u16_le(b + 24) == 0U);
    }

    // 9. Smoke real NSEvent constructed via AppKit keyEventWithType: (zero crash on headless runner)
    {
      NSEvent *realEv = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                         location:NSZeroPoint
                                    modifierFlags:NSEventModifierFlagCommand
                                        timestamp:1.0
                                     windowNumber:0
                                          context:nil
                                       characters:@"k"
                      charactersIgnoringModifiers:@"k"
                                        isARepeat:NO
                                          keyCode:40];
      assert(realEv != nil);
      BOOL isCmdQ = YES;
      NSString *w = nb_key_base_chars(realEv, 8U, &isCmdQ);
      assert(w != nil);
      assert(isCmdQ == NO);
    }

    // 10. P3.1: 64-bit dispatchSerial crossing 2^32 (no 32-bit truncation / rollover)
    {
      NbAppContext *app = make_test_app();
      app.dispatchSerial = 0xFFFFFFFFULL;
      nb_event_append_pointer(app, 1U, 100ULL, 1U, 0U, 0U, 0U, 10.0f, 20.0f); // barrier!
      assert(app.dispatchSerial == 0x100000000ULL);
      assert(app.barrierPendingSerial == 0x100000000ULL);
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[2];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 2);
      assert(dn == 1);
      assert(entries[0].barrier_serial == 0x100000000ULL);
      // A truncated 32-bit ack (0 or low word) MUST NOT clear the 64-bit barrier!
      nb_host_ack_barrier(appH, 0xFFFFFFFFULL);
      assert(app.barrierPendingSerial == 0x100000000ULL);
      nb_host_ack_barrier(appH, 0x100000000ULL);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 11. P3.1: Stale IME group A purged with pending key B intact (zero positional handle shift)
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      app.windows[@(ctx.windowId)] = ctx;
      ctx.imeActive = YES;
      ctx.imeSessionId = 3U;

      // Group A: stale session 3 IME key with interp
      NSData *subA = nb_encode_interp_insert_text(-1, 0, @"A");
      uint64_t ghA = nb_event_append_key_with_interps(
          app, ctx.windowId, 10ULL, 0U, 0U, 0U, 0U, 3U, 1ULL, @"a", @[subA]);
      assert(ghA != 0ULL);
      // Group B: non-IME plain key 'b' immediately following A
      nb_event_append_key(app, ctx.windowId, 20ULL, 11U, 0U, 0U, 0U, @"b");

      // Advance session 3 -> 4 -> purges A, leaves B's handle & payload intact!
      int64_t winH = (int64_t)(uintptr_t)(__bridge void *)ctx;
      nb_host_window_sync_ime_model(winH, 1, 4U, 1ULL, NULL, 0, 0, 0, -1, 0);

      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[4];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 1);
      assert(entries[0].channel == NB_DISPATCH_CHAN_EVENT_RING);
      assert(entries[0].payload_handle != ghA);
      uint8_t buf[256];
      int32_t req = 0;
      int32_t n = nb_host_take_event_group(
          appH, entries[0].payload_handle, buf, (int32_t)sizeof(buf), &req);
      assert(n == 44 && req == 44);
      assert(read_u16_le(buf + 0) == 3U);
      assert(read_u32_le(buf + 16) == 11U);
      assert(read_u16_le(buf + 40) == (uint16_t)'b');
    }

    // 12. P3.1: Deferred NSEvent replay after barrier ack (no lost keystroke!)
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      app.windows[@(ctx.windowId)] = ctx;
      NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
      win.releasedWhenClosed = NO;
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;
      ctx.nsWindow = win;
      ctx.metalView = view;
      [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
      win.contentView = view;
      [win makeFirstResponder:view];
      [win makeKeyAndOrderFront:nil];
      [NSApp activateIgnoringOtherApps:YES];
      for (int k = 0; k < 3; k++) {
        NSEvent *pe = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
        if (pe) [NSApp sendEvent:pe];
      }
      clear_test_app_queue(app);
      app.appBootstrapped = YES;

      NSEvent *keyB = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                       location:NSMakePoint(10, 10)
                                  modifierFlags:0
                                      timestamp:2.0
                                   windowNumber:win.windowNumber
                                        context:nil
                                     characters:@"b"
                    charactersIgnoringModifiers:@"b"
                                      isARepeat:NO
                                        keyCode:11];
      // Simulate post-wait barrier arming while keyB was already dequeued:
      app.outstandingBarriers[@(77ULL)] = @(ctx.windowId);
      nb_recompute_barrier_from_outstanding(app);
      app.pendingDeferredEvent = keyB;

      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[4];
      // While barrier is unacknowledged, keyB MUST NOT be dispatched!
      assert(nb_host_poll_dispatch(appH, 0, entries, 4) == 0);
      assert(app.pendingDeferredEvent == keyB);

      // Acknowledge barrier -> next poll replays keyB verbatim!
      nb_host_ack_barrier(appH, 77ULL);
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn >= 1);
      assert(app.pendingDeferredEvent == nil);
      BOOL sawKeyB = NO;
      uint8_t buf[256];
      for (int32_t i = 0; i < dn; i++) {
        if (entries[i].channel == NB_DISPATCH_CHAN_EVENT_RING) {
          int32_t req = 0;
          int32_t bn = nb_host_take_event_group(
              appH, entries[i].payload_handle, buf, (int32_t)sizeof(buf), &req);
          if (bn == 44 && read_u16_le(buf + 0) == 3U && read_u32_le(buf + 16) == 11U) {
            sawKeyB = YES;
          }
        }
      }
      assert(sawKeyB);
      [win close];
    }

    // 13. P3.1: Lock-unified display wake (zero missed-wake race) + multi-window liveResize disable
    {
      NbAppContext *app = make_test_app();
      app.appBootstrapped = YES;
      // DisplayLink firing while pumpBlocking == YES must clear pumpBlocking & advance serial
      NbDisplayLinkEntry *dl = [[NbDisplayLinkEntry alloc] init];
      dl.app = app;
      dl.displayId = 99U;
      dl.generation = 1ULL;
      app.displayLinks[@(99U)] = dl;
      app.pumpBlocking = YES;
      [dl onDisplayLink:nil];
      assert(app.pendingDisplaySerial == 1ULL);
      assert(app.pumpBlocking == NO);
      // Stale generation displayLink tick MUST be ignored!
      NbDisplayLinkEntry *staleDl = [[NbDisplayLinkEntry alloc] init];
      staleDl.app = app;
      staleDl.displayId = 99U;
      staleDl.generation = 0ULL;
      [staleDl onDisplayLink:nil];
      assert(app.pendingDisplaySerial == 1ULL);

      // Multi-window liveResize trampoline governance: >= 2 windows disables trampoline
      NbWindowContext *w1 = make_test_window_ctx(app);
      w1.windowId = 1U;
      NbWindowContext *w2 = make_test_window_ctx(app);
      w2.windowId = 2U;
      app.windows[@(1U)] = w1;
      app.windows[@(2U)] = w2;
      nb_live_resize_begin(w1);
      assert(w1.inLiveResize == YES);
      assert(w1.liveResizeTrampolineActive == NO);
      assert(app.liveResizeObserver == NULL);
      nb_live_resize_end(w1);
      assert(w1.inLiveResize == NO);
    }

    // 14. P3.1: Monotonic non-wrapping window_id exhaustion & single foreground coordinator guard
    {
      NbAppContext *app1 = make_test_app();
      app1.nextWindowId = UINT32_MAX;
      app1.windowIdExhausted = YES;
      int64_t h1 = (int64_t)(uintptr_t)(__bridge void *)app1;
      assert(nb_host_window_create_ex(
                 h1, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0U,
                 (const uint8_t *)"X", 1, 200, 100) == 0);
      // Single foreground coordinator guard: once app1 claims foreground pump, app2 is rejected
      NbAppContext *app2 = make_test_app();
      g_nb_foreground_app = app1;
      app1.ownsForegroundPump = YES;
      assert(nb_bootstrap_nsapp_if_needed(app2) == NO);
      nb_window_cleanup_app_on_destroy(app1);
      assert(g_nb_foreground_app == nil);
    }

    // 15. P3.1 review fixes: dispatched barriers & payloads survive ledger pop through destroy/purge
    {
      // 15a: A resigns key (serial 1), B becomes key (serial 2), both drained, B destroyed before ack
      //      -> A's unacknowledged serial 1 MUST remain pending until ack(1)!
      NbAppContext *app = make_test_app();
      NbWindowContext *winA = make_test_window_ctx(app);
      winA.windowId = 1U;
      NbWindowContext *winB = make_test_window_ctx(app);
      winB.windowId = 2U;
      app.windows[@(1U)] = winA;
      app.windows[@(2U)] = winB;

      nb_event_append_signal_ex(app, 1U, 100ULL, 5U, 0U, 0.0f, 0.0f, YES); // serial 1 (A)
      nb_event_append_signal_ex(app, 2U, 110ULL, 5U, 1U, 0.0f, 0.0f, YES); // serial 2 (B)
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbDispatchEntry entries[4];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 2);
      assert(entries[0].barrier_serial == 1ULL && entries[1].barrier_serial == 2ULL);
      assert(app.barrierPendingSerial == 2ULL);

      // Destroy B before ack: B's serial 2 is cancelled, A's serial 1 MUST stay armed!
      int64_t winBH = (int64_t)(uintptr_t)CFBridgingRetain(winB);
      nb_host_window_destroy(winBH);
      assert(app.barrierPendingSerial == 1ULL);
      assert(app.barrierWindowId == 1U);
      nb_host_ack_barrier(appH, 1ULL);
      assert(app.barrierPendingSerial == 0ULL);

      // 15b: Poll an IME group (with a SpillRef), then advance session BEFORE take_event_group
      //      -> take_event_group MUST return 0 (no dangling SpillRef bytes!).
      winA.imeActive = YES;
      winA.imeSessionId = 3U;
      uint64_t sid = nb_store_ime_spill(app, 0, 1U, 3U, -1, 0, 0, 0, @"big", nil);
      NSData *subSpill = nb_encode_interp_spill_ref(sid);
      uint64_t gh = nb_event_append_key_with_interps(
          app, 1U, 200ULL, 0U, 0U, 0U, 0U, 3U, 1ULL, @"a", @[subSpill]);
      assert(gh != 0ULL);
      dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 1 && entries[0].payload_handle == gh);
      // Advance session 3 -> 4 BEFORE caller calls nb_host_take_event_group!
      int64_t winAH = (int64_t)(uintptr_t)(__bridge void *)winA;
      nb_host_window_sync_ime_model(winAH, 1, 4U, 1ULL, NULL, 0, 0, 0, -1, 0);
      assert(app.imeSpills[@(sid)] == nil);
      uint8_t buf[256];
      int32_t req = 0;
      assert(nb_host_take_event_group(appH, gh, buf, (int32_t)sizeof(buf), &req) == 0);
    }

    // 16. P3.1: Legacy nb_host_poll_events returns NB_POLL_COMMAND_PENDING (-3) on Quit (no wedge),
    //     and nb_host_poll_dispatch recovers both Quit and the following key in exact arrival order.
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NbAppDelegate *del = [[NbAppDelegate alloc] init];
      del.app = app;
      assert([del applicationShouldTerminate:NSApp] == NSTerminateCancel);
      nb_event_append_key(app, 1U, 300ULL, 0U, 0U, 0U, 0U, @"a");

      uint8_t evBuf[256];
      assert(nb_host_poll_events(appH, 0, evBuf, (int32_t)sizeof(evBuf)) ==
             NB_POLL_COMMAND_PENDING);

      NbDispatchEntry entries[4];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 4);
      assert(dn == 2);
      assert(entries[0].channel == NB_DISPATCH_CHAN_HOST_CMD);
      assert(entries[1].channel == NB_DISPATCH_CHAN_EVENT_RING);
      uint32_t meta4[4] = {0};
      uint64_t u64v = 0ULL;
      float xy2[2] = {0};
      uint8_t sbuf[32];
      int32_t sbytes = 0;
      assert(nb_host_take_host_command(
                 appH, entries[0].payload_handle, meta4, &u64v, xy2, sbuf, 32, &sbytes) == 1);
      assert(meta4[0] == NB_HOST_CMD_APP_QUIT_REQUESTED);
      int32_t req = 0;
      assert(nb_host_take_event_group(appH, entries[1].payload_handle, evBuf, 256, &req) == 44);
      nb_host_ack_barrier(appH, entries[0].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 17. P3.1: End-to-end NbMainMenu -> Cmd+Q -> terminate: -> applicationShouldTerminate:
    {
      NbAppContext *app = make_test_app();
      NbAppDelegate *del = [[NbAppDelegate alloc] init];
      del.app = app;
      id<NSApplicationDelegate> prevDel = NSApp.delegate;
      NSMenu *prevMenu = NSApp.mainMenu;
      NSApp.delegate = del;

      NbMainMenu *menu = [[NbMainMenu alloc] initWithTitle:@"MainMenu"];
      NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"NativeBit" action:nil keyEquivalent:@""];
      NSMenu *appSub = [[NSMenu alloc] initWithTitle:@"NativeBit"];
      NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit"
                                                        action:@selector(terminate:)
                                                 keyEquivalent:@"q"];
      quitItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
      [appSub addItem:quitItem];
      appItem.submenu = appSub;
      [menu addItem:appItem];
      NSApp.mainMenu = menu;

      NSEvent *cmdQ = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                       location:NSMakePoint(10, 10)
                                  modifierFlags:NSEventModifierFlagCommand
                                      timestamp:3.0
                                   windowNumber:0
                                        context:nil
                                     characters:@"q"
                    charactersIgnoringModifiers:@"q"
                                      isARepeat:NO
                                        keyCode:12];
      BOOL handled = [menu performKeyEquivalent:cmdQ];
      assert(handled == YES);
      assert(app.pendingQuitToken != 0ULL);
      NSApp.mainMenu = prevMenu;
      NSApp.delegate = prevDel;
    }

    // 18. P3.1: Per-screen displayTickSerial isolation + menu tracking & liveResize create guard
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      assert(nb_host_app_active_display_links(appH) == 0);
      NbDisplayLinkEntry *dlA = [[NbDisplayLinkEntry alloc] init];
      dlA.app = app;
      dlA.displayId = 101U;
      dlA.generation = 1ULL;
      NbDisplayLinkEntry *dlB = [[NbDisplayLinkEntry alloc] init];
      dlB.app = app;
      dlB.displayId = 202U;
      dlB.generation = 2ULL;
      app.displayLinks[@(101U)] = dlA;
      app.displayLinks[@(202U)] = dlB;
      assert(nb_host_app_active_display_links(appH) == 2);
      [dlA onDisplayLink:nil];
      assert(dlA.displayTickSerial == 1ULL && dlB.displayTickSerial == 0ULL);

      // Menu tracking disables even 1-window liveResize trampoline
      NbWindowContext *w1 = make_test_window_ctx(app);
      app.windows[@(1U)] = w1;
      app.inMenuTracking = YES;
      nb_live_resize_begin(w1);
      assert(w1.inLiveResize == YES && w1.liveResizeTrampolineActive == NO);
      nb_live_resize_end(w1);
      app.inMenuTracking = NO;

      // Window creation forbidden while g_nb_in_live_resize_tick == YES
      g_nb_in_live_resize_tick = YES;
      assert(nb_host_window_create_ex(
                 appH, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0U,
                 (const uint8_t *)"No", 2, 200, 100) == 0);
      g_nb_in_live_resize_tick = NO;
    }

    // 19. P3.1: Legacy nb_host_poll_events retires ONLY the barriers it consumed (never an earlier
    //     unacknowledged barrier owned by a separate poll_dispatch consumer).
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      nb_event_append_pointer(app, 1U, 100ULL, 1U, 0U, 0U, 0U, 5.0f, 5.0f); // barrier 1 (A)
      NbDispatchEntry entries[2];
      int32_t dn = nb_host_poll_dispatch(appH, 0, entries, 2);
      assert(dn == 1 && entries[0].barrier_serial == 1ULL);
      assert(app.barrierPendingSerial == 1ULL);

      // Enqueue B (barrier 2) and drain B via legacy poll_events: MUST keep A's barrier 1 armed!
      nb_event_append_pointer(app, 2U, 110ULL, 2U, 0U, 0U, 0U, 6.0f, 6.0f); // barrier 2 (B)
      uint8_t evBuf[256];
      assert(nb_host_poll_events(appH, 0, evBuf, (int32_t)sizeof(evBuf)) == 32);
      assert(app.barrierPendingSerial == 1ULL);
      assert(app.outstandingBarriers[@(1ULL)] != nil);
      assert(app.outstandingBarriers[@(2ULL)] == nil);
      nb_host_ack_barrier(appH, 1ULL);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 20. P3.1: Oversized HostCommand (4,096 file paths > 128 KiB) + Quit via peek/consume
    //     reports exact out_str_bytes on -2, retries losslessly, and never drops trailing Quit.
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:4096];
      for (int i = 0; i < 4096; i++) {
        [paths addObject:[NSString stringWithFormat:@"/tmp/nativebit/long_directory_name/file_%04d.txt", i]];
      }
      uint64_t hDrop = nb_ledger_push_host_command(
          app, NB_HOST_CMD_FILES_DROPPED, 1U, 0ULL, 0U, 10.0f, 20.0f, 4096U, paths, YES);
      assert(hDrop != 0ULL);
      NbAppDelegate *del = [[NbAppDelegate alloc] init];
      del.app = app;
      assert([del applicationShouldTerminate:NSApp] == NSTerminateCancel);
      uint64_t qTok = app.pendingQuitToken;
      assert(qTok != 0ULL);

      NbDispatchEntry peeked[4];
      int32_t pn = nb_host_peek_dispatch(appH, 0, peeked, 4);
      assert(pn == 2);
      // Probe with small 64B buffer -> returns -2 AND exact required byte count > 128 KiB, keeping entry intact!
      uint32_t meta4[4] = {0};
      uint64_t u64v = 0ULL;
      float xy2[2] = {0};
      uint8_t tiny[64];
      int32_t needed = 0;
      assert(nb_host_take_host_command(
                 appH, peeked[0].payload_handle, meta4, &u64v, xy2, tiny, 64, &needed) ==
             NB_POLL_BUFFER_TOO_SMALL);
      assert(needed > 131072);
      // Ledger still holds both entries until explicitly consumed!
      assert(nb_host_peek_dispatch(appH, 0, peeked, 4) == 2);

      // Exact-size retry succeeds and advances past FilesDropped, leaving Quit intact!
      uint8_t *exact = (uint8_t *)malloc((size_t)needed);
      assert(exact != NULL);
      int32_t gotBytes = 0;
      assert(nb_host_take_host_command(
                 appH, peeked[0].payload_handle, meta4, &u64v, xy2, exact, needed, &gotBytes) == 1);
      assert(gotBytes == needed && meta4[0] == NB_HOST_CMD_FILES_DROPPED && meta4[3] == 4096U);
      free(exact);
      nb_host_consume_dispatch_entry(appH, peeked[0].channel, peeked[0].payload_handle);

      // Next peek returns the trailing Quit intact with its exact token!
      assert(nb_host_peek_dispatch(appH, 0, peeked, 4) == 1);
      assert(nb_host_take_host_command(
                 appH, peeked[0].payload_handle, meta4, &u64v, xy2, tiny, 64, &gotBytes) == 1);
      assert(meta4[0] == NB_HOST_CMD_APP_QUIT_REQUESTED && u64v == qTok);
      nb_host_consume_dispatch_entry(appH, peeked[0].channel, peeked[0].payload_handle);
      nb_host_ack_barrier(appH, peeked[0].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 21. P3.1: Consume by immutable (channel, payload_handle) after stale-session purge NEVER
    //     consumes a live following entry B or drops B's focus barrier!
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *winA = make_test_window_ctx(app);
      winA.windowId = 1U;
      winA.imeActive = YES;
      winA.imeSessionId = 3U;
      NbWindowContext *winB = make_test_window_ctx(app);
      winB.windowId = 2U;
      app.windows[@(1U)] = winA;
      app.windows[@(2U)] = winB;
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;

      // Enqueue stale-purgeable IME group A (win 1), followed by win B focus barrier!
      NSData *subA = nb_encode_interp_insert_text(-1, 0, @"A");
      uint64_t ghA = nb_event_append_key_with_interps(
          app, 1U, 100ULL, 0U, 0U, 0U, 0U, 3U, 1ULL, @"a", @[subA]);
      assert(ghA != 0ULL);
      nb_event_append_signal_ex(app, 2U, 110ULL, 5U, 1U, 0.0f, 0.0f, YES); // win B barrier 1

      // Peek ONLY entry 0 (A) while B sits behind it in dispatchLedger.
      NbDispatchEntry peek1[1];
      assert(nb_host_peek_dispatch(appH, 0, peek1, 1) == 1);
      assert(peek1[0].payload_handle == ghA);

      // Advance win A session 3 -> 4 (tombstones A in dispatchLedger), then take A (returns 0),
      // then consume A by immutable (channel, ghA): MUST NOT consume B!
      int64_t winAH = (int64_t)(uintptr_t)(__bridge void *)winA;
      nb_host_window_sync_ime_model(winAH, 1, 4U, 1ULL, NULL, 0, 0, 0, -1, 0);
      uint8_t buf[256];
      int32_t req = 0;
      assert(nb_host_take_event_group(appH, ghA, buf, 256, &req) == 0);
      nb_host_consume_dispatch_entry(appH, peek1[0].channel, peek1[0].payload_handle);

      // Next peek MUST still return win B's focus event and its barrier!
      NbDispatchEntry peekB[2];
      assert(nb_host_peek_dispatch(appH, 0, peekB, 2) == 1);
      assert(peekB[0].window_id == 2U && peekB[0].barrier_serial != 0ULL);
      assert(nb_host_take_event_group(appH, peekB[0].payload_handle, buf, 256, &req) == 32);
      nb_host_consume_dispatch_entry(appH, peekB[0].channel, peekB[0].payload_handle);
      nb_host_ack_barrier(appH, peekB[0].barrier_serial);
      assert(app.barrierPendingSerial == 0ULL);
    }

    // 22. P3.1: nb_host_retire_barrier retires ONLY the exact irrecoverable barrier without
    //     affecting an earlier unacknowledged barrier (nor stranding the pump).
    {
      NbAppContext *app = make_test_app();
      int64_t appH = (int64_t)(uintptr_t)(__bridge void *)app;
      nb_event_append_pointer(app, 1U, 100ULL, 1U, 0U, 0U, 0U, 1.0f, 1.0f); // barrier 1
      nb_event_append_key(app, 1U, 110ULL, 48U, 0U, 0U, 0U, @"\t");         // barrier 2
      assert(app.barrierPendingSerial == 2ULL);
      // Retiring exact barrier 2 MUST leave barrier 1 armed!
      nb_host_retire_barrier(appH, 2ULL);
      assert(app.barrierPendingSerial == 1ULL);
      assert(app.outstandingBarriers[@(1ULL)] != nil);
      assert(app.outstandingBarriers[@(2ULL)] == nil);
      // Retiring exact barrier 1 clears pump cleanly!
      nb_host_retire_barrier(appH, 1ULL);
      assert(app.barrierPendingSerial == 0ULL);
    }

    printf("F3_AND_P31_HOST_TEST_PASS (22/22)\n");
    return 0;
  }
}
