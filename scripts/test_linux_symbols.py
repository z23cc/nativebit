"""Force references at the host link, including FFI calls dead-stripped by MoonBit."""
import re
from pathlib import Path

WINDOWS_DIAGNOSTICS = {
    "nb_host_app_atlas_evictions", "nb_host_app_configure_atlas",
    "nb_host_app_resource_counts", "nb_host_surface_debug_state",
    "nb_host_app_create_warp", "nb_host_app_is_warp", "nb_win_translate_vk",
    "nb_host_app_simulate_device_lost", "nb_views_test_close",
    "nb_win_test_create_logical_window", "nb_win_test_enqueue_focus_barrier",
    "nb_win_test_enqueue_key", "nb_win_test_idle_pump_count", "nb_win_test_push_files_dropped",
    "nb_win_test_query_tsf_caret_screen_rect", "nb_win_test_query_uia_node_screen_rect",
    "nb_win_test_window_set_next_submit_retry", "nb_win_test_window_set_origin_px",
}

root = Path("packages/nativebit/platform")
symbols = set()
for package in ("linux", "windows/core", "internal/bindings"):
    for source in (root / package).glob("*.mbt"):
        symbols.update(re.findall(r'=\s*"(nb_\w+)"', source.read_text(encoding="utf-8")))
assert WINDOWS_DIAGNOSTICS < symbols and "nb_host_offscreen_save_png" in symbols
for name in sorted(symbols - WINDOWS_DIAGNOSTICS):
    print("-Wl,--require-defined=" + name)
