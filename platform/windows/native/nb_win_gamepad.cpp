#include "nb_win_internal.h"
#include <xinput.h>
#pragma comment(lib, "xinput.lib")

static NbWinAppContext *owner;
static HWND listener;
static bool dirty;
static ULONGLONG until[4], probeAfter[4];
static LRESULT CALLBACK device(HWND h, UINT msg, WPARAM w, LPARAM l) {
  if (msg == WM_DEVICECHANGE && owner) {
    dirty = true;
    owner->service_ready.store(true);
    nb_win_ledger_wake_ui(owner);
  }
  return DefWindowProcW(h,msg,w,l);
}

extern "C" int nb_pad_ready() { return dirty; }

extern "C" int nb_pad_motors(int s, float low, float high) {
  if (!owner) return 0;
  XINPUT_VIBRATION v{static_cast<WORD>(low*65535),static_cast<WORD>(high*65535)};
  if (XInputSetState(s,&v) != ERROR_SUCCESS) return 0;
  until[s] = low || high ? GetTickCount64()+200 : 0;
  return 1;
}

extern "C" void nb_pad_active(int64_t app, int on) {
  auto *ctx = reinterpret_cast<NbWinAppContext *>(app);
  if (!on && owner != ctx) return;
  for (int s=0; s<4; ++s) if (until[s]) nb_pad_motors(s,0,0);
  if (listener) DestroyWindow(listener);
  listener = nullptr;
  owner = on ? ctx : nullptr;
  dirty = on != 0;
  if (!on) return;
  WNDCLASSW wc{};
  wc.lpfnWndProc = device;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"NativeBitGamepadListener";
  RegisterClassW(&wc);
  listener = CreateWindowExW(0,wc.lpszClassName,L"",WS_POPUP,0,0,0,0,nullptr,nullptr,wc.hInstance,nullptr);
  XINPUT_KEYSTROKE key{};
  while (XInputGetKeystroke(XUSER_INDEX_ANY,0,&key)==ERROR_SUCCESS) {}
}

extern "C" int nb_pad_read(int s, float *out, wchar_t *name) {
  if (dirty) {
    for (auto &deadline : probeAfter) deadline = 0;
    dirty = false;
  }
  const auto now = GetTickCount64();
  if (!owner || now < probeAfter[s]) return 0;
  XINPUT_STATE state{};
  if (XInputGetState(s,&state)!=ERROR_SUCCESS) {
    probeAfter[s] = now + 2000;
    return 0;
  }
  probeAfter[s] = 0;
  if (until[s] && GetTickCount64()>=until[s]) nb_pad_motors(s,0,0);
  const auto &g = state.Gamepad;
  static constexpr WORD masks[]={0x1000,0x2000,0x4000,0x8000,256,512,0,0,32,16,64,128,1,2,4,8,0};
  static constexpr WORD keys[]={VK_PAD_A,VK_PAD_B,VK_PAD_X,VK_PAD_Y,VK_PAD_LSHOULDER,
    VK_PAD_RSHOULDER,VK_PAD_LTRIGGER,VK_PAD_RTRIGGER,VK_PAD_BACK,VK_PAD_START,
    VK_PAD_LTHUMB_PRESS,VK_PAD_RTHUMB_PRESS,VK_PAD_DPAD_UP,VK_PAD_DPAD_DOWN,VK_PAD_DPAD_LEFT,VK_PAD_DPAD_RIGHT};
  int n=0;
  XINPUT_KEYSTROKE key{};
  while (n<64 && XInputGetKeystroke(s,0,&key)==ERROR_SUCCESS) {
    if (key.Flags & XINPUT_KEYSTROKE_REPEAT) continue;
    for (int i=0;i<16;++i) if (key.VirtualKey==keys[i])
      out[21+n++] = static_cast<float>((key.Flags & XINPUT_KEYSTROKE_KEYDOWN) ? i+1 : -i-1);
  }
  for (int i=0;i<17;++i) out[i]=(g.wButtons & masks[i]) ? 1.f : 0.f;
  out[6]=g.bLeftTrigger/255.f; out[7]=g.bRightTrigger/255.f;
  unsigned mask = 0;
  for (int i=0;i<16;++i) if (out[i] > 0) mask |= 1u<<i;
  if (g.bLeftTrigger <= XINPUT_GAMEPAD_TRIGGER_THRESHOLD) mask &= ~(1u<<6);
  if (g.bRightTrigger <= XINPUT_GAMEPAD_TRIGGER_THRESHOLD) mask &= ~(1u<<7);
  out[85]=static_cast<float>(mask);
  out[17]=g.sThumbLX/32767.f; out[18]=g.sThumbLY/-32767.f;
  out[19]=g.sThumbRX/32767.f; out[20]=g.sThumbRY/-32767.f;
  int size = swprintf(name,256,L"XInput %d",s+1);
  return size | (n<<8);
}
