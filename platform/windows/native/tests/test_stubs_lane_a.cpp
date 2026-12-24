#include "../nb_win_internal.h"

#include <atomic>

int32_t nb_win_test_tsf_accepts = 0;
int32_t nb_win_test_uia_accepts = 0;
// Image decodes count into it from pool threads.
std::atomic<int32_t> nb_win_test_surface_changes{0};

void nb_win_ledger_wake_ui(NbWinAppContext *) {}
void nb_win_ledger_init(NbWinAppContext *) {}
void nb_win_ledger_shutdown(NbWinAppContext *) {}
void nb_win_window_cleanup_all_on_app_destroy(NbWinAppContext *) {}

void nb_win_window_notify_surface_changed(NbWinAppContext *) { ++nb_win_test_surface_changes; }

void nb_win_tsf_on_frame_accepted(NbWinWindowContext *) { ++nb_win_test_tsf_accepts; }

void nb_win_uia_on_frame_accepted(NbWinWindowContext *) { ++nb_win_test_uia_accepts; }
