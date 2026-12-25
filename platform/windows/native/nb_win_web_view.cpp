#include "nb_win_web.h"
#include <windowsx.h>

void NbWeb::start(int switches) {
  options=switches;
  const bool ephemeral=(options&2)!=0;
  auto self=shared_from_this();
  status=nb_web_open(ephemeral,[self,ephemeral](NbWebStatus s,NbEnvironment* environment) {
    if (self->closing) return false;
    self->env=environment;
    ComPtr<ICoreWebView2ControllerOptions> opt;
    auto made=nb_handler<ICoreWebView2CreateCoreWebView2CompositionControllerCompletedHandler>(
      [self](HRESULT,ICoreWebView2CompositionController* v) {
        ComPtr<ICoreWebView2Controller> controller;
        if (v) v->QueryInterface(IID_PPV_ARGS(&controller));
        if (self->closing) { if (controller) controller->Close(); return S_OK; }
        self->ctl=controller;
        self->status=ApiUnavailable;
        ComPtr<ICoreWebView2> browser;
        if (controller && SUCCEEDED(v->QueryInterface(IID_PPV_ARGS(&self->visual))) &&
            SUCCEEDED(controller->get_CoreWebView2(&browser)) && SUCCEEDED(browser.As(&self->web)) &&
            SUCCEEDED(self->install())) {
          self->status=Available;
          self->blocked=false;
          self->update();
        }
        self->wake();
        return S_OK;
      });
    if (!environment || FAILED(environment->CreateCoreWebView2ControllerOptions(&opt)) ||
        FAILED(opt->put_IsInPrivateModeEnabled(ephemeral)) ||
        FAILED(environment->CreateCoreWebView2CompositionControllerWithOptions(self->win->hwnd,opt.Get(),made.Get()))) {
      self->status=environment ? ApiUnavailable : s;
      self->wake();
      return false;
    }
    return true;
  });
  if (status!=Starting) wake();
}

HRESULT NbWeb::install() {
  WV_TRY(ctl->put_IsVisible(FALSE));
  WV_TRY(web->put_IsMuted(TRUE));
  EventRegistrationToken t{};
  auto weak=weak_from_this();
  WV_TRY(ctl->add_GotFocus(nb_handler<ICoreWebView2FocusChangedEventHandler>([weak](auto*,auto*) {
    if (auto p=weak.lock()) { p->focused=true; p->wake(); } return S_OK;
  }).Get(),&t));
  WV_TRY(ctl->add_LostFocus(nb_handler<ICoreWebView2FocusChangedEventHandler>([weak](auto*,auto*) {
    if (auto p=weak.lock()) p->focused=false;
    return S_OK;
  }).Get(),&t));
  WV_TRY(ctl->add_MoveFocusRequested(nb_handler<ICoreWebView2MoveFocusRequestedEventHandler>(
    [weak](auto*,auto* a) {
      COREWEBVIEW2_MOVE_FOCUS_REASON r{};
      if (auto p=weak.lock(); p && SUCCEEDED(a->get_Reason(&r))) {
        a->put_Handled(TRUE);
        p->tab=r==COREWEBVIEW2_MOVE_FOCUS_REASON_PREVIOUS ? -1 : 1;
        p->wake();
      }
      return S_OK;
    }).Get(),&t));
  WV_TRY(ctl->add_AcceleratorKeyPressed(nb_handler<ICoreWebView2AcceleratorKeyPressedEventHandler>(
    [weak](auto*,auto* a) {
      UINT key=0; INT lp=0;
      COREWEBVIEW2_KEY_EVENT_KIND k{};
      if (auto p=weak.lock(); p && !p->closing && SUCCEEDED(a->get_VirtualKey(&key)) &&
          nb_views_shortcut(p->win,key) && SUCCEEDED(a->get_KeyEventKind(&k)) && SUCCEEDED(a->get_KeyEventLParam(&lp))) {
        a->put_Handled(TRUE);
        PostMessageW(p->win->hwnd,WM_KEYDOWN+UINT(k),key,lp);
      }
      return S_OK;
    }).Get(),&t));
  WV_TRY(visual->add_CursorChanged(nb_handler<ICoreWebView2CursorChangedEventHandler>([weak](auto*,auto*) {
    if (auto p=weak.lock(); p && !p->closing) PostMessageW(p->win->hwnd, WM_SETCURSOR,
      reinterpret_cast<WPARAM>(p->win->hwnd), MAKELPARAM(HTCLIENT,WM_MOUSEMOVE));
    return S_OK;
  }).Get(),&t));
  return policy();
}

void NbWeb::focus(int action) {
  if (!blocked && !asleep && !closing)
    ctl->MoveFocus(action==4 ? COREWEBVIEW2_MOVE_FOCUS_REASON_NEXT :
      action==5 ? COREWEBVIEW2_MOVE_FOCUS_REASON_PREVIOUS : COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
}
void NbWeb::mouse(UINT msg, WPARAM wp, POINT at, float zoom) {
  if (blocked || asleep || closing) return;
  if (msg==WM_MOVE) { ctl->NotifyParentWindowPositionChanged(); return; }
  if (msg==WM_SETCURSOR) {
    HCURSOR cursor=nullptr;
    if (SUCCEEDED(visual->get_Cursor(&cursor))) SetCursor(cursor);
    return;
  }
  if (msg>=WM_POINTERUPDATE && msg<=WM_POINTERLEAVE) {
    POINTER_INFO i{};
    ComPtr<ICoreWebView2PointerInfo> info;
    if (!GetPointerInfo(GET_POINTERID_WPARAM(wp),&i) || FAILED(env->CreateCoreWebView2PointerInfo(&info))) return;
    info->put_PointerKind(i.pointerType);
    info->put_PointerId(i.pointerId);
    info->put_FrameId(i.frameId);
    info->put_PointerFlags(i.pointerFlags);
    info->put_PixelLocation(at);
    info->put_PixelLocationRaw(at);
    info->put_Time(i.dwTime);
    POINTER_PEN_INFO pen{};
    if (GetPointerPenInfo(i.pointerId,&pen)) {
      info->put_PenFlags(pen.penFlags); info->put_PenMask(pen.penMask);
      info->put_PenPressure(pen.pressure); info->put_PenRotation(pen.rotation);
      info->put_PenTiltX(pen.tiltX); info->put_PenTiltY(pen.tiltY);
    }
    POINTER_TOUCH_INFO touch{};
    if (GetPointerTouchInfo(i.pointerId,&touch)) {
      LONG dx=LONG(float(touch.rcContact.right-touch.rcContact.left)/zoom/2);
      LONG dy=LONG(float(touch.rcContact.bottom-touch.rcContact.top)/zoom/2);
      info->put_TouchContact({at.x-dx,at.y-dy,at.x+dx,at.y+dy});
      info->put_TouchMask(touch.touchMask); info->put_TouchPressure(touch.pressure);
    }
    visual->SendPointerInput(COREWEBVIEW2_POINTER_EVENT_KIND(msg),info.Get());
    return;
  }
  visual->SendMouseInput(COREWEBVIEW2_MOUSE_EVENT_KIND(msg),COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS(LOWORD(wp)),
    UINT(INT(short(HIWORD(wp)))),at);
}
// WebView2 keeps one child window of ours for UIA. It lives as long as the controller.
// Find it on this thread, since the UIA snapshot carries only window handles.
HWND NbWeb::ax_window(bool find) {
  if (blocked || closing || !visual) return nullptr;
  if (ax && IsWindow(ax)) return ax;
  ax=nullptr;
  ComPtr<IUnknown> provider;
  struct Search { NbWeb* page; ComPtr<IUnknown> own; } search{this,{}};
  if (!find || FAILED(visual->get_AutomationProvider(&provider)) || !provider ||
      FAILED(provider.As(&search.own))) return nullptr;
  EnumChildWindows(win->hwnd,[](HWND child,LPARAM data)->BOOL {
    auto& s=*reinterpret_cast<Search*>(data);
    ComPtr<IUnknown> found,identity;
    if (FAILED(s.page->env->GetAutomationProviderForWindow(child,&found)) || !found ||
        FAILED(found.As(&identity)) || identity.Get()!=s.own.Get()) return TRUE;
    s.page->ax=child;
    return FALSE;
  },reinterpret_cast<LPARAM>(&search));
  return ax;
}
void NbWeb::sleep(bool value) {
  if (asleep==value) return;
  asleep=value;
  update();
}
void NbWeb::update() {
  if (status!=Available || closing) return;
  bool hide=blocked || asleep;
  web->put_IsMuted(hide);
  ctl->put_IsVisible(!hide);
  // A page that is suspended runs no script, so it stays awake while a question has time.
  if (hide && !pending.id && !flying() && !blocked && clocks.empty())
    web->TrySuspend(nb_handler<ICoreWebView2TrySuspendCompletedHandler>([](HRESULT,BOOL){return S_OK;}).Get());
  if (!hide) {
    web->Resume();
    if (owed() || !fragment.empty()) wake();
  }
}

extern "C" int64_t nb_web_attach(int64_t h,uint64_t id,uint64_t packed,int options) {
  auto p=std::make_shared<NbWeb>(reinterpret_cast<NbWinWindowContext*>(h));
  nb_views_insert(h,id,packed,p);
  p->start(options);
  return reinterpret_cast<int64_t>(new std::shared_ptr<NbWeb>(p));
}
extern "C" void nb_web_close(int64_t h) {
  auto ptr=reinterpret_cast<std::shared_ptr<NbWeb>*>(h);
  (*ptr)->close();
  delete ptr;
}
