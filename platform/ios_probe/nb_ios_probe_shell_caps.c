// iOS Group 2 shell capabilities and primary modifier (`docs/phase4-spec.md` §1.3 iOS column).
// SYSTEM_FILE_DIALOG stays 0 until the async document picker is wired (P4.4).

#include "platform/common/nb_host_core.h"

uint32_t nb_host_shell_caps(int64_t app_handle) {
  (void)app_handle;
  return NB_SHELLCAP_TOUCH_DIRECT |
         NB_SHELLCAP_SOFT_KEYBOARD |
         NB_SHELLCAP_SAFE_AREA_INSETS |
         NB_SHELLCAP_SF_SYMBOLS |
         NB_SHELLCAP_SYNC_CLIPBOARD |
         NB_SHELLCAP_RELIABLE_AX_DETECTION;
}

uint32_t nb_host_primary_mod(int64_t app_handle) {
  (void)app_handle;
  return NB_MOD_META;
}
