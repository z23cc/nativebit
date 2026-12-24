#ifndef NATIVEBIT_WIN_RENDER_INTERNAL_H
#define NATIVEBIT_WIN_RENDER_INTERNAL_H

#include "nb_win_internal.h"

#include <d3d11.h>
#include <dwrite_3.h>
#include <wrl/client.h>
#include <vector>
#include <memory>
#include "../../common/nb_visual.h"

bool nb_win_picture_draw(NbWinAppContext *, ID3D11DeviceContext *,const NbPicturePass &,
                         ID3D11ShaderResourceView *const *);
struct NbWinPick {
  const wchar_t *name = nullptr;
  IDWriteFontCollection *collection = nullptr;
  int axis = 0;
  IDWriteTypography *features = nullptr;
  const std::vector<DWRITE_FONT_AXIS_VALUE> *axes = nullptr;
};

bool nb_win_pick_font(int64_t, uint32_t, int, bool, NbWinPick &);
bool nb_win_apply_font(IDWriteTextLayout *, DWRITE_TEXT_RANGE, const NbWinPick &);
extern "C" int32_t nb_win_stage_font(int64_t, uint32_t, const uint8_t *, int32_t, int32_t,
                                     int32_t, int32_t, const uint16_t *, int32_t, const uint32_t *, int32_t, int32_t);
extern "C" int32_t nb_win_app_outline(int64_t, const uint16_t *, int32_t, const uint16_t *, int32_t,
                                       const double *, int32_t, int32_t, double *, int32_t);
extern "C" int32_t nb_win_font_state(int64_t, uint32_t);
extern "C" void nb_win_publish_fonts(int64_t);

struct NbWinInk {
  Microsoft::WRL::ComPtr<ID3D11Texture2D> tex;
  Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> view;
  int w = 0, h = 0;
};
struct NbWinAtlasQuad {
  Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> view;
  float rect[4]{};
  float uv[4]{};
  float texel = 0.0f; // the size of one in `uv`; around the quad they are clear
  bool color = false;
  uint32_t tint = 0;
  std::shared_ptr<std::vector<uint8_t>> coverage;
  bool shadow = false;
  bool own_tint = false; // from a range with a color of its own, not from the command
};

// The caller holds render_lock throughout preflight and atlas resolution.
void nb_win_dwrite_epochs_locked(const NbWinAppContext *app, uint32_t &font, uint32_t &icon, uint32_t &atlas);
int32_t nb_win_dwrite_check_shape(const NbWinAppContext *app, const NbCmdWire &cmd);
int32_t nb_win_dwrite_check_icon(const NbWinAppContext *app, uint32_t id, uint32_t epoch);
bool nb_win_dwrite_shape_quads(NbWinAppContext *app, ID3D11Device *device,
                               ID3D11DeviceContext *context, const NbCmdWire &cmd, float scale,
                               std::vector<NbWinAtlasQuad> &out, NbEffects effects, uint32_t &room,
                               std::vector<NbWinInk> &tiles, size_t &used);
bool nb_win_dwrite_icon_quad(NbWinAppContext *app, ID3D11Device *device,
                             ID3D11DeviceContext *context, uint32_t id, NbWinAtlasQuad &out);

Microsoft::WRL::ComPtr<ID3D11Device> nb_win_surface_device(int64_t app_handle);
// `write` runs under render_lock.
int32_t nb_win_write_gpu(int64_t app_handle, uint32_t id, uint32_t gen, uint32_t storage, void *owner,
                         bool (*write)(void *, ID3D11Texture2D *, ID3D11RenderTargetView *));

#endif
