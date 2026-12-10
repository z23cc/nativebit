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
  app.eventBuffer = [NSMutableData data];
  app.imeSpills = [NSMutableDictionary dictionary];
  app.nextSpillId = 1ULL;
  return app;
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

    // 7. Real NbMetalView keyDown:/keyUp:: Cmd+Q, Repeat, Cmd+Shift+Q, nil-fallback Cmd+Q, Ctrl+Repeat, KeyUp
    {
      NbAppContext *app = make_test_app();
      NbWindowContext *ctx = make_test_window_ctx(app);
      NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      view.winCtx = ctx;

      // 7a. Trusted Command+Q non-repeat -> Signal(CloseRequested: kind=4, size=32, skind=1)
      NbFakeKeyEvent *qDown = [[NbFakeKeyEvent alloc] init];
      qDown.fakeKeyCode = 12;
      qDown.fakeModFlags = NSEventModifierFlagCommand;
      qDown.fakeRepeat = NO;
      qDown.fakeTranslated = @"q";
      qDown.fakeIgnoring = @"\u0439";
      [view keyDown:qDown];
      assert(qDown.applyCallCount == 1);
      assert(app.eventBuffer.length == 32U);
      const uint8_t *b = (const uint8_t *)app.eventBuffer.bytes;
      assert(read_u16_le(b + 0) == 4U);
      assert(read_u16_le(b + 2) == 32U);
      assert(read_u32_le(b + 16) == 1U);

      // 7b. Trusted Command+Q repeat -> consumed silently (0 bytes added)
      NbFakeKeyEvent *qRep = [[NbFakeKeyEvent alloc] init];
      qRep.fakeKeyCode = 12;
      qRep.fakeModFlags = NSEventModifierFlagCommand;
      qRep.fakeRepeat = YES;
      qRep.fakeTranslated = @"q";
      qRep.fakeIgnoring = @"\u0439";
      [view keyDown:qRep];
      assert(qRep.applyCallCount == 1);
      assert(app.eventBuffer.length == 32U);

      // 7c. Fallback nil with ignoring='q' and vk=12 -> MUST emit Key (kind=3), NOT CloseRequested!
      [app.eventBuffer setLength:0];
      NbFakeKeyEvent *qFallback = [[NbFakeKeyEvent alloc] init];
      qFallback.fakeKeyCode = 12;
      qFallback.fakeModFlags = NSEventModifierFlagCommand;
      qFallback.fakeRepeat = NO;
      qFallback.fakeTranslated = nil;
      qFallback.fakeIgnoring = @"q";
      [view keyDown:qFallback];
      assert(qFallback.applyCallCount == 1);
      assert(app.eventBuffer.length == 44U);
      b = (const uint8_t *)app.eventBuffer.bytes;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 8U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'q');

      // 7d. Cmd+Shift+Q -> Key(mods=9, unmod='Q'), NOT CloseRequested
      [app.eventBuffer setLength:0];
      NbFakeKeyEvent *qShift = [[NbFakeKeyEvent alloc] init];
      qShift.fakeKeyCode = 12;
      qShift.fakeModFlags = NSEventModifierFlagCommand | NSEventModifierFlagShift;
      qShift.fakeRepeat = NO;
      qShift.fakeTranslated = @"Q";
      qShift.fakeIgnoring = @"Q";
      [view keyDown:qShift];
      assert(qShift.applyCallCount == 1);
      assert(app.eventBuffer.length == 44U);
      b = (const uint8_t *)app.eventBuffer.bytes;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 9U);
      assert(b[22] == 0U);
      assert(read_u16_le(b + 24) == 1U);
      assert(read_u16_le(b + 40) == (uint16_t)'Q');

      // 7e. Cmd+Shift+. fallback '>' -> Key(mods=9, unmod='>')
      [app.eventBuffer setLength:0];
      NbFakeKeyEvent *cmdShiftDot = [[NbFakeKeyEvent alloc] init];
      cmdShiftDot.fakeKeyCode = 47;
      cmdShiftDot.fakeModFlags = NSEventModifierFlagCommand | NSEventModifierFlagShift;
      cmdShiftDot.fakeRepeat = NO;
      cmdShiftDot.fakeTranslated = nil;
      cmdShiftDot.fakeIgnoring = @">";
      [view keyDown:cmdShiftDot];
      assert(cmdShiftDot.applyCallCount == 1);
      assert(app.eventBuffer.length == 44U);
      b = (const uint8_t *)app.eventBuffer.bytes;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 9U);
      assert(read_u16_le(b + 40) == (uint16_t)'>');

      // 7f. Ctrl+N repeat -> Key(mods=2, phase=2 Repeat, unmod='n')
      [app.eventBuffer setLength:0];
      NbFakeKeyEvent *ctrlNRep = [[NbFakeKeyEvent alloc] init];
      ctrlNRep.fakeKeyCode = 45;
      ctrlNRep.fakeModFlags = NSEventModifierFlagControl;
      ctrlNRep.fakeRepeat = YES;
      ctrlNRep.fakeTranslated = @"n";
      ctrlNRep.fakeIgnoring = @"n";
      [view keyDown:ctrlNRep];
      assert(ctrlNRep.applyCallCount == 1);
      assert(ctrlNRep.lastApplyMask == 0);
      assert(app.eventBuffer.length == 44U);
      b = (const uint8_t *)app.eventBuffer.bytes;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 20) == 2U);
      assert(b[22] == 2U); // Repeat
      assert(read_u16_le(b + 40) == (uint16_t)'n');

      // 7g. keyUp with 1025-unit string -> Key(phase=1 Up, unmodLen=1023)
      [app.eventBuffer setLength:0];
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
      b = (const uint8_t *)app.eventBuffer.bytes;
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

      const uint8_t *b = (const uint8_t *)app.eventBuffer.bytes;
      assert(read_u16_le(b + 0) == 3U);
      assert(read_u16_le(b + 24) == 1023U); // unmodLen
      assert(read_u16_le(b + 26) == 1U);    // interpCount
      assert(read_u32_le(b + 28) == 7U);    // sessionId
      assert(read_u64_le(b + 32) == 1ULL);  // editSeq

      // Locate single SpillRef sub-record right after padded unmod_chars
      NSUInteger subOff = 40U + expectedPadded;
      assert(subOff + 12U == app.eventBuffer.length);
      assert(read_u16_le(b + subOff + 0) == 4U);  // SpillRef tag
      assert(read_u16_le(b + subOff + 2) == 12U); // sub_len
      uint64_t handle = read_u64_le(b + subOff + 4);
      assert(handle != 0ULL);
      NbImeSpillPayload *spill = app.imeSpills[@(handle)];
      assert(spill != nil);
      assert(spill.text.length == 34000U);
      assert(ctx.imeMirrorText.length == 34000U);

      // Synthetic IME-only outside keyDown keeps unmodLen == 0 and synthetic flag set
      [app.eventBuffer setLength:0];
      [view insertText:@"ok" replacementRange:NSMakeRange(NSNotFound, 0)];
      b = (const uint8_t *)app.eventBuffer.bytes;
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

    printf("F3_HOST_TEST_PASS (9/9)\n");
    return 0;
  }
}
