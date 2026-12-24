#pragma once
#include "nb_services.h"
// Borrowed for the call only. Copy q and ticket before a reply can escape.
typedef struct { int64_t queue, ticket, app, window, length; } NbPanel;
#ifdef _WIN32
#include "../windows/native/nb_win_internal.h"
static HWND panelWindow(int64_t app, uint32_t id) {
  auto *ctx = reinterpret_cast<NbWinAppContext *>(app);
  NbWinSrwReadGuard guard(&ctx->windows_lock);
  auto win = ctx->windows.find(id);
  return win == ctx->windows.end() ? nullptr : win->second->hwnd;
}
#elif defined(__APPLE__)
#import "../macos/native/nb_internal.h"
#import <AppKit/AppKit.h>
static inline NSWindow *panelWindow(int64_t app, uint32_t wid) {
  NbAppContext *ctx = (__bridge NbAppContext *)(void *)app;
  return nb_window_metal_view((int64_t)(__bridge void *)ctx.windows[@(wid)]).window;
}
static inline NSArray<NSString *> *fields(const unichar *s, int n) {
  return [[[NSString alloc] initWithCharacters:s length:n] componentsSeparatedByString:@"\0"];
}
#endif
