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
void nb_default_font(int64_t app, uint32_t slot) {
  bookFor(app)->defaultSlot = slot;
  nb_host_app_bump_font_epoch(app);
}
int nb_missing_font(int64_t app, uint32_t, uint32_t id) {
  if (auto s = shapeFor(app, id))
    for (auto &l : s->lines) if (pango_layout_get_unknown_glyphs_count(l.layout.get())) return 1;
  return 0;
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
  auto w=window(handle);
  gtk_window_set_decorated(w->shell,!enabled);
  if (enabled && !w->caption[0]) {
    auto child=gtk_window_get_child(w->shell);
    if (!GTK_IS_OVERLAY(child)) {
      g_object_ref(child);
      gtk_window_set_child(w->shell,nullptr);
      auto overlay=gtk_overlay_new();
      gtk_overlay_set_child(GTK_OVERLAY(overlay),child);
      g_object_unref(child);
      gtk_window_set_child(w->shell,overlay);
    }
    for (int i:{0,1}) {
      auto c=w->caption[i]=gtk_window_controls_new(i ? GTK_PACK_END : GTK_PACK_START);
      gtk_widget_set_halign(c,i ? GTK_ALIGN_END : GTK_ALIGN_START);
      gtk_widget_set_valign(c,GTK_ALIGN_START);
      gtk_overlay_add_overlay(GTK_OVERLAY(gtk_window_get_child(w->shell)),c);
    }
  }
  for (auto c:w->caption) if (c) gtk_widget_set_visible(c,enabled);
}
static void captionInsets(Window *w,float *out) {
  out[0]=out[1]=out[2]=0;
  for (auto c:w->caption) if (c && gtk_widget_get_visible(c) &&
      !gtk_window_controls_get_empty(GTK_WINDOW_CONTROLS(c))) {
    int width,height;
    gtk_widget_measure(c,GTK_ORIENTATION_HORIZONTAL,-1,nullptr,&width,nullptr,nullptr);
    gtk_widget_measure(c,GTK_ORIENTATION_VERTICAL,width,nullptr,&height,nullptr,nullptr);
    out[0]=std::max(out[0],float(height));
    bool left=(gtk_widget_get_halign(c)==GTK_ALIGN_START)!=(gtk_widget_get_direction(c)==GTK_TEXT_DIR_RTL);
    out[left ? 1 : 2]=width;
  }
}
void nb_linux_caption(int64_t app,uint32_t id,float *out) {
  auto &windows=application(app)->windows;
  if (windows.count(id)) captionInsets(windows.at(id),out);
}
int nb_host_window_get_titlebar_insets(int64_t handle,float *out) {
  float sizes[3];
  captionInsets(window(handle),sizes);
  out[0]=sizes[0]; out[1]=sizes[1];
  return 1;
}
void nb_win_set_controls(int64_t h,uint32_t gen,const float *rs,int n) {
  auto w=window(h);
  w->controls.clear();
  if (w->generation==gen && rs && n>0) w->controls.assign(rs,rs+5*n);
}
void nb_win_set_resize_regions(int64_t h,uint32_t gen,const float *rs,int n) {
  auto w=window(h);
  w->edges.clear();
  if (w->generation==gen && rs && n>0) w->edges.assign(rs,rs+5*n);
}
void nb_host_window_set_drag_rects(int64_t handle,uint32_t gen,const float *rs,int n) {
  auto w=window(handle);
  w->drag.clear();
  if (w->generation==gen && rs && n>0) w->drag.assign(rs,rs+4*n);
}

// There is no web page view on Linux. A page that is mounted there fails as unsupported.
int64_t nb_web_attach(int64_t,uint64_t,uint64_t,int) { return 0; }
void nb_web_close(int64_t) {}
int nb_web_next(int64_t,int *,uint8_t *) { return 0; }
int nb_web_command(int64_t,int,int,int,const uint16_t *,int) { return 0; }
int nb_host_window_ax_stage_value_chunk(int64_t handle,uint32_t rev,uint64_t id,uint32_t offset,
                                         const uint16_t *text,uint32_t n,uint32_t total) {
  try { return handle && window(handle)->ax.stage(rev,id,offset,text,n,total); }
  catch (const std::bad_alloc &) { return 0; }
}
int nb_host_window_publish_ax_snapshot(int64_t handle,const uint8_t *data,int length) {
  try {
    if (!handle || !window(handle)->ax.publish(data,length)) return 0;
    if (nb_host_window_ax_is_active(handle)) window(handle)->syncPeers();
    return 1;
  }
  catch (const std::bad_alloc &) { return 0; }
}
int nb_host_window_ax_text_v1(int64_t h,uint32_t rev,uint64_t id,const uint16_t *s,int n,int focus,
                              int,const uint8_t *marks,const int *lines,int count,const int *boxes,int words,int changed) {
  if (!h || !id || n<0 || n>8388608 || focus>n || focus < -1 || count<0 || count>n+1 ||
      words<0 || words%7 || (words && !boxes) || (focus>=0 && (!marks || (n && !s) || (count && !lines)))) return 0;
  auto &ax=window(h)->ax;
  if (!ax.newer(rev)) return 0;
  try {
    auto doc=std::make_shared<AxDocument>();
    doc->focus=focus;
    if (focus>=0) {
      doc->boxes.resize(words/7);
      if (words) memcpy(doc->boxes.data(),boxes,words*sizeof(int));
      for (auto &b:doc->boxes) {
        if (b.start<0 || b.end<b.start || b.end>n || !(b.w>=0 && b.h>=0) ||
            !std::isfinite(b.x+b.w) || !std::isfinite(b.y+b.h) || !std::isfinite(b.caret)) return 0;
      }
      doc->marks.assign(marks,marks+n+1);
      if (count) {
        if (*lines!=0 || lines[count-1]>n || !std::is_sorted(lines,lines+count)) return 0;
        doc->lines.assign(lines,lines+count);
      }
      if (changed && n && !ax.stage(rev,id,0,s,n,n)) return 0;
    }
    if (rev!=ax.docRev) { ax.docs.clear(); ax.docRev=rev; }
    ax.docs[id]=std::move(doc);
    return 1;
  } catch (const std::bad_alloc &) { return 0; }
}


#ifdef NB_LINUX_TEST
static gboolean slept;
int nb_test_turn() { return slept; }

static gboolean pressCounter(void *close) {
  slept = g_get_monotonic_time()-lastTurn>=2000000;
  auto top = GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  auto win=static_cast<Window *>(g_object_get_data(G_OBJECT(top),"nb-window"));
  auto controls = gtk_widget_observe_controllers(GTK_WIDGET(win->area));
  for (unsigned i=0;i<g_list_model_get_n_items(controls);++i) {
    auto c = g_list_model_get_item(controls,i);
    if (GTK_IS_GESTURE_CLICK(c)) {
      g_signal_emit_by_name(c,"pressed",1,240.,160.);
      g_signal_emit_by_name(c,"released",1,240.,160.);
    }
    g_object_unref(c);
  }
  g_object_unref(controls);
  if (close) g_timeout_add(100,[](void *shell) {
    gtk_window_close(GTK_WINDOW(shell));
    g_object_unref(shell);
    return G_SOURCE_REMOVE;
  },g_object_ref(top));
  g_object_unref(top);
  return G_SOURCE_REMOVE;
}
// The closing click also waits out the reply of the worker, then needs two idle seconds.
void nb_test_click(int close) { g_timeout_add(close ? 5000 : 3000,pressCounter,GINT_TO_POINTER(close)); }
#endif
}
