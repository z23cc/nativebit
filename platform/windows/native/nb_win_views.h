#ifndef NATIVEBIT_WIN_VIEWS_H
#define NATIVEBIT_WIN_VIEWS_H
#include "nb_win_render_internal.h"
constexpr UINT NB_AX_HIT = WM_APP + 314;
constexpr UINT NB_AX_REFRESH = WM_APP + 315;
void nb_win_uia_refresh_views(NbWinWindowContext*);
#include <memory>

// Built on the UI thread. UIA workers never walk the live window hierarchy.
struct NbWinAxChild {
  uint64_t packed, instance;
  HWND hwnd, parent;
  RECT rect;
  bool focused;
};

struct NbWinHole {
  uint32_t command, alpha;
};

// The implementation and its DComp import live in a separate archive member.
// The renderer can use these hooks without linking the optional host.
struct NbWinViews {
  HRESULT(WINAPI* flush)() = nullptr;
  virtual HRESULT pace() = 0;
  bool fail_before_commit = false;  // Deterministic retry in the WARP suite.
  std::vector<NbWinHole> holes;
  Microsoft::WRL::ComPtr<ID3D11BlendState> erase;
  virtual HRESULT prepare(ID3D11Device*, const NbFrameHeader&, const uint8_t*, const uint8_t*) = 0;
  virtual HRESULT present(ID3D11Texture2D*) = 0;
  virtual std::vector<NbWinAxChild> ax_children() = 0;
  virtual bool translate(MSG&) = 0;
  virtual bool pointer(UINT, WPARAM, LPARAM, LRESULT&) = 0;
  virtual ~NbWinViews() = default;
};

extern "C" {
int32_t nb_views_enable(int64_t);
int32_t nb_views_create(int64_t, uint64_t, uint64_t, const uint8_t*, int32_t, uint32_t);
void nb_views_disable(int64_t);
uint64_t nb_views_failed(int64_t);
void nb_views_action(int64_t, uint64_t, int32_t);
uint64_t nb_views_focused(int64_t);
int32_t nb_views_press(int64_t, float*);
int32_t nb_views_reserve(int64_t, const uint8_t*, int32_t);
void nb_views_begin(int64_t, uint32_t, uint32_t, float);
int32_t nb_views_place(int64_t, uint64_t, uint64_t, uint32_t, int32_t, const float*, int32_t);
}
#endif
