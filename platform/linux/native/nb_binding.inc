// These names are fixed by the existing MoonBit desktop bindings. Only the Linux host is linked.
extern "C" {
uint32_t nb_host_app_device_gen(int64_t a) { return application(a)->device.generation; }
int nb_host_app_d3d11_available(int64_t a) { return a && !application(a)->device.lost; }
int nb_host_app_recover_device(int64_t a) { return a && application(a)->device.current(); }
int nb_win_stage_font(int64_t a,uint32_t slot,const uint8_t *data,int n,int lo,int hi,int italic,
                      const uint16_t *name,int len,const uint32_t *settings,int words,int last) {
  auto ok = nb_linux_stage_font(a,slot,data,n,lo,hi,italic,name,len,settings,words);
  if (ok && last) application(a)->ledger.frame=true;
  return ok;
}
int nb_win_font_state(int64_t a,uint32_t slot) {
  return bookFor(a)->pending.count("nb-app-"+std::to_string(slot)) ? 1 : -1;
}
void nb_win_publish_fonts(int64_t a) { nb_linux_publish_fonts(a); }
int nb_win_app_outline(int64_t a,const uint16_t *s,int n,const uint16_t *names,int length,
                       const double *spans,int count,int rtl,double *out,int cap) {
  return nb_linux_app_outline(a,s,n,names,length,spans,count,rtl,out,cap);
}
int nb_win_window_action(int64_t handle,int action) {
  auto shell = window(handle)->shell;
  switch (action) {
    case 0: return gtk_window_is_maximized(shell);
    case 1: gtk_window_minimize(shell); break;
    case 2: (gtk_window_is_maximized(shell) ? gtk_window_unmaximize : gtk_window_maximize)(shell); break;
    case 3: gtk_window_close(shell); break;
    default: return 0;
  }
  return 1;
}
void nb_host_window_set_unified_titlebar(int64_t handle,int enabled) {
  gtk_window_set_decorated(window(handle)->shell,!enabled);
}
int nb_host_window_get_titlebar_insets(int64_t,float *out) {
  out[0]=out[1]=0;
  return 1;
}
void nb_win_set_controls(int64_t,uint32_t,const float *,int) {}
void nb_host_window_set_drag_rects(int64_t handle,uint32_t gen,const float *rs,int n) {
  auto w=window(handle);
  w->drag.clear();
  if (w->generation==gen && rs && n>0) w->drag.assign(rs,rs+4*n);
}

int nb_host_window_ax_stage_value_chunk(int64_t handle,uint32_t rev,uint64_t id,uint32_t offset,
                                         const uint16_t *text,uint32_t n,uint32_t total) {
  try { return handle && window(handle)->ax.stage(rev,id,offset,text,n,total); }
  catch (const std::bad_alloc &) { return 0; }
}
int nb_host_window_publish_ax_snapshot(int64_t handle,const uint8_t *data,int length) {
  try { return handle && window(handle)->ax.publish(data,length); }
  catch (const std::bad_alloc &) { return 0; }
}
int nb_host_window_ax_is_active(int64_t) { return 0; }
int nb_host_window_ax_check_inactivity(int64_t,uint64_t) { return 0; }
int nb_host_window_ax_text_v1(int64_t,uint32_t,uint64_t,const uint16_t *,int,int,int,const uint8_t *,
                              const int *,int,const int *,int,int) { return 0; }
int nb_host_take_ax_action(int64_t,uint64_t,uint32_t *,uint64_t *,uint8_t *,int,int *) { return 0; }

void nb_host_window_sync_ime_model(int64_t,int,uint32_t,uint64_t,const uint16_t *,int,int,int,int,int) {}
void nb_host_window_sync_ime_geometry(int64_t,uint32_t,int,float,float,float,float,int) {}
void nb_host_window_discard_ime(int64_t,uint32_t) {}
int nb_host_ime_spill_info(int64_t,uint64_t,int *) { return 0; }
int nb_host_ime_spill_take(int64_t,uint64_t,uint16_t *,int,uint32_t *,int) { return 0; }

int nb_host_clipboard_get_data(uint8_t *,int,int) { return 0; }
int nb_host_clipboard_get_rich(uint8_t *,int,int) { return -1; }
int nb_host_clipboard_set_rich(const uint16_t *,int,const uint8_t *,int) { return 0; }
int nb_host_clipboard_get_utf16(uint16_t *,int) { return 0; }
int nb_host_clipboard_set_utf16(const uint16_t *,int) { return 0; }
int nb_host_transfer(int64_t,int,const uint8_t *,int,const uint16_t *,int,const uint16_t *,int) { return -1; }
int nb_host_window_set_file_drop(int64_t,int) { return 0; }
using Hover = int (*)(int64_t,float,float,int64_t,int);
void nb_host_file_hover(int64_t,Hover) {}
void nb_host_hover_bytes(int64_t ptr,uint8_t *out,int count) {
  if (ptr && out && count>0) std::memcpy(out,reinterpret_cast<void *>(ptr),count);
}
int nb_host_take_host_command(int64_t,uint64_t,uint32_t *,uint64_t *,float *,uint8_t *,int,int *) { return 0; }
int nb_host_dialog_read(int64_t,uint64_t,uint32_t *,uint32_t *,uint8_t *,int,int *) { return 0; }
void nb_host_dialog_release(int64_t,uint64_t) {}

#ifdef NB_LINUX_TEST
static gint64 lastTurn;
static gboolean slept;
int nb_test_turn() {
  lastTurn = g_get_monotonic_time();
  return slept;
}

static gboolean pressCounter(void *) {
  slept = g_get_monotonic_time()-lastTurn>=2000000;
  auto top = GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  auto controls = gtk_widget_observe_controllers(gtk_window_get_child(top));
  for (unsigned i=0;i<g_list_model_get_n_items(controls);++i) {
    auto c = g_list_model_get_item(controls,i);
    if (GTK_IS_GESTURE_CLICK(c)) {
      g_signal_emit_by_name(c,"pressed",1,240.,160.);
      g_signal_emit_by_name(c,"released",1,240.,160.);
    }
    g_object_unref(c);
  }
  g_object_unref(controls);
  g_object_unref(top);
  return G_SOURCE_REMOVE;
}
void nb_test_click() { g_timeout_add(3000,pressCounter,nullptr); }
#endif
}
