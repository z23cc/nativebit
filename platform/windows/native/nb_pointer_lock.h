// Included in the STA window host. Raw mouse registration is per process.
static NbWinWindowContext *nb_locked;
static uint32_t nb_generation;
static POINT nb_saved;
static RECT nb_clip;
static HCURSOR nb_cursor;

static void nb_unlock(NbWinWindowContext *win, bool lost) {
  if (!win || nb_locked != win) return;
  nb_locked = nullptr;
  RAWINPUTDEVICE remove{1, 2, RIDEV_REMOVE, nullptr};
  RegisterRawInputDevices(&remove, 1, sizeof(remove));
  ClipCursor(&nb_clip);
  SetCursorPos(nb_saved.x, nb_saved.y);
  SetCursor(nb_cursor);
  if (lost) nb_win_ledger_push_pointer(win->app, win->window_id, nb_generation, 3, 0, 0x8000, 0, 0);
}

static bool nb_lock(NbWinWindowContext *win, uint32_t gen, bool take) {
  if (!take) {
    if (nb_generation == gen) nb_unlock(win, false);
    return true;
  }
  if (!gen || nb_locked || !win->visible_planes.empty() || !win->staged_planes.empty() ||
      GetFocus() != win->hwnd || !GetCursorPos(&nb_saved) ||
      !GetClipCursor(&nb_clip)) return false;
  RAWINPUTDEVICE mouse{1, 2, 0, win->hwnd};
  if (!RegisterRawInputDevices(&mouse, 1, sizeof(mouse))) return false;
  RECT pixel{nb_saved.x, nb_saved.y, nb_saved.x + 1, nb_saved.y + 1};
  if (!ClipCursor(&pixel)) {
    RAWINPUTDEVICE remove{1, 2, RIDEV_REMOVE, nullptr};
    RegisterRawInputDevices(&remove, 1, sizeof(remove));
    return false;
  }
  nb_locked = win;
  nb_generation = gen;
  nb_cursor = SetCursor(nullptr);
  nb_win_ledger_push_pointer(win->app, win->window_id, gen, 0, 0, 0x8000, 0, 0);
  return true;
}

static void nb_motion(NbWinWindowContext *win, LPARAM lp) {
  RAWINPUT raw{};
  UINT size = sizeof(raw);
  if (GetRawInputData(reinterpret_cast<HRAWINPUT>(lp), RID_INPUT, &raw, &size,
                      sizeof(RAWINPUTHEADER)) == UINT(-1) || raw.header.dwType != RIM_TYPEMOUSE) return;
  const RAWMOUSE &m = raw.data.mouse;
  if (!(m.usFlags & MOUSE_MOVE_ABSOLUTE) && (m.lLastX || m.lLastY))
    nb_win_ledger_push_pointer(win->app, win->window_id, nb_generation, 1, 0, 0x8000,
                               static_cast<float>(m.lLastX), static_cast<float>(m.lLastY));
}
