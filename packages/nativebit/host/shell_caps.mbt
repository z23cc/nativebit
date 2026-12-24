///|
/// Group 2: Host shell & input capability bits (`docs/phase4-spec.md` §1.3),
/// kept strictly separate from `NBEX` render capability bits (`@engine.host_cap_*`).
pub let shell_cap_none : UInt32 = 0U

///|
pub let shell_cap_multi_window : UInt32 = 1U

///|
pub let shell_cap_native_menubar : UInt32 = 2U

///|
pub let shell_cap_aux_panel : UInt32 = 4U

///|
pub let shell_cap_system_file_dialog : UInt32 = 8U

///|
pub let shell_cap_hover_pointer : UInt32 = 16U

///|
pub let shell_cap_touch_direct : UInt32 = 32U

///|
pub let shell_cap_soft_keyboard : UInt32 = 64U

///|
pub let shell_cap_safe_area_insets : UInt32 = 128U

///|
pub let shell_cap_sf_symbols : UInt32 = 256U

///|
pub let shell_cap_sync_clipboard : UInt32 = 512U

///|
pub let shell_cap_reliable_ax_detection : UInt32 = 1024U

///|
/// Default desktop macOS shell capability mask (`0x071FU`).
pub let shell_cap_macos_default : UInt32 = shell_cap_multi_window |
  shell_cap_native_menubar |
  shell_cap_aux_panel |
  shell_cap_system_file_dialog |
  shell_cap_hover_pointer |
  shell_cap_sf_symbols |
  shell_cap_sync_clipboard |
  shell_cap_reliable_ax_detection

///|
pub let shell_cap_nbax_v7 : UInt32 = 65536U
