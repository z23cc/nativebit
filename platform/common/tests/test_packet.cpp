#include "../nb_packet.h"
#include <cassert>

int main() {
  NbFrameHeader h{};
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.scale_factor = 1;
  h.viewport_w_px = h.viewport_h_px = nb_packet::kMaxTexture;
  h.cmd_offset = h.quad_offset = h.total_bytes = sizeof(h);
  NbSidecarHeader ext{};
  ext.magic = NB_SIDECAR_MAGIC;
  ext.version = NB_SIDECAR_VERSION;
  ext.total_bytes = sizeof(ext);
  auto result = [&] {
    nb_packet::Packet packet;
    return nb_packet::validate(reinterpret_cast<const uint8_t *>(&h), sizeof(h),
                               reinterpret_cast<const uint8_t *>(&ext), sizeof(ext), packet);
  };
  assert(result() == NB_SUBMIT_ACCEPTED);
  ++h.viewport_h_px;
  assert(result() == NB_SUBMIT_RETRY);
  --h.viewport_h_px;
  ++ext.frame_id;
  assert(result() == NB_SUBMIT_RETRY);
  --ext.frame_id;
  ext.required_caps = 1U << 7;
  assert(result() == NB_SUBMIT_UNSUPPORTED_FEATURE);
  ext.required_caps = NB_CAP_GROUP;
  assert(result() == NB_SUBMIT_RETRY);
}
