uint64_t nb_host_now_ns() { return uint64_t(g_get_monotonic_time())*1000; }
void nb_host_flush_stdout() { std::fflush(stdout); }
uint64_t nb_host_double_click_interval_ns() {
  int ms = 400;
  if (auto s = gtk_settings_get_default()) g_object_get(s,"gtk-double-click-time",&ms,nullptr);
  return uint64_t(ms)*1000000;
}
int32_t nb_host_prefers_reduced_motion() {
  gboolean enabled = TRUE;
  if (auto s = gtk_settings_get_default()) g_object_get(s,"gtk-enable-animations",&enabled,nullptr);
  return !enabled;
}
int32_t nb_host_prefers_reduced_transparency() { return 0; }

namespace {
void Window::process(const Key &key) {
  auto &l=app->ledger;
  auto token=l.next;
  ime.key(key);
  // Keep the key and all subsequent entries behind the asynchronous clipboard read.
  bool pasteKey=(key.mods & ~NB_MOD_SHIFT)==NB_MOD_CTRL && key.plain=='v';
  bool menu=key.symbol==GDK_KEY_Menu || (key.symbol==GDK_KEY_F10 && key.mods==NB_MOD_SHIFT);
  if (key.phase!=1 && (pasteKey || menu) && l.next>token) readClipboard(token);
}

void Window::key(GtkEventControllerKey *c, guint symbol, guint hardware, GdkModifierType state, bool down) {
  auto event = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(c));
  guint unmodified = gdk_keyval_to_lower(symbol);
  if (event) {
    keyboard_group(app,gdk_key_event_get_layout(event));
    guint base;
    if (gdk_display_translate_key(gdk_display_get_default(),hardware,GdkModifierType(0),
                                  gdk_key_event_get_layout(event),&base,nullptr,nullptr,nullptr))
      unmodified = gdk_keyval_to_lower(base);
  }
  unsigned phase = down ? (pressed.insert(hardware).second ? 0 : 2) : 1;
  if (!down) pressed.erase(hardware);
  Key k{id,virtualKey(unmodified),modifiers(state),phase,symbol,printable(unmodified),{}};
  if (symbol==GDK_KEY_Insert && k.mods==NB_MOD_SHIFT)
    k={id,virtualKey('v'),NB_MOD_CTRL,phase,'v','v',{}};
  else if (event) k.event.reset(gdk_event_ref(event),gdk_event_unref);
  auto &l = app->ledger;
  if (!l.blocked && l.barriers.empty() && l.deferred.empty()) process(k);
  else l.deferred.push_back(std::move(k));
}

void Window::pointer(GtkEventController *c, unsigned phase, unsigned button, float x, float y) {
  auto &l = app->ledger;
  auto &seq = active[button];
  if (!phase) {
    if (!++l.sequence) ++l.sequence;
    seq = l.sequence;
    gtk_widget_grab_focus(GTK_WIDGET(area));
  }
  if (phase>=2 && !seq) return;
  auto mods = c ? modifiers(gtk_event_controller_get_current_event_state(c)) : 0;
  mouseX=x;
  mouseY=y;
  l.emit(id,1,{seq,phase | (button<<8) | (mods<<16),bits(x),bits(y)},!phase);
  // A menu or toolbar command may read synchronously after the press.
  if (!phase && (button==1 || paste || clip.partial)) readClipboard(l.next-1);
  if (phase>=2) seq=0;
}

void Window::listen() {
  clipWatch=g_signal_connect(clipboard(),"changed",G_CALLBACK(+[](GdkClipboard *,Window *w) {
    w->cancelPaste();
    if (gtk_window_is_active(w->shell)) w->readClipboard();
  }),this);
  g_signal_connect(shell,"close-request",G_CALLBACK(+[](GtkWindow *,Window *w) {
    w->app->ledger.signal(w->id,1);
    return TRUE;
  }),this);
  g_signal_connect(shell,"notify::is-active",G_CALLBACK(+[](GtkWindow *s,GParamSpec *,Window *w) {
    bool focus = gtk_window_is_active(s);
    if (!focus) {
      copyInput=false;
      w->releasePointer();
      if (!w->planes.empty()) w->closing=1;
    }
    if (focus) w->readClipboard();
    else {
      w->cancelPaste();
      w->pressed.clear();
      for (unsigned i=0;i<5;++i) w->pointer(nullptr,3,i,w->mouseX,w->mouseY);
    }
    if (w->ime.context) w->ime.focus(w->ime.enabled && focus);
    w->app->ledger.signal(w->id,5,focus);
  }),this);
  auto widget = GTK_WIDGET(area);
  g_signal_connect(area,"map",G_CALLBACK(+[](GtkWidget *,Window *w) {
    w->app->ledger.signal(w->id,3);
  }),this);
  g_signal_connect(area,"unmap",G_CALLBACK(+[](GtkWidget *,Window *w) {
    w->app->ledger.signal(w->id,2);
  }),this);
  auto keys = keyboard = gtk_event_controller_key_new();
  gtk_event_controller_set_propagation_phase(keys,GTK_PHASE_CAPTURE);
  g_signal_connect(keys,"key-pressed",G_CALLBACK(+[](GtkEventControllerKey *c,guint sym,guint code,
                                                    GdkModifierType state,Window *w)->gboolean {
    if (gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(c))) copyInput=true;
    if (sym==GDK_KEY_Escape) for (auto &entry:w->app->windows) {
      auto src=entry.second;
      if (src->peerTracking && src->dragging) {
        src->peerTracking=false;
        src->app->ledger.frame=true;
        return TRUE;
      }
    }
    if (w->nativeKey(sym,state)) return FALSE;
    w->key(c,sym,code,state,true);
    return TRUE;
  }),this);
  g_signal_connect(keys,"key-released",G_CALLBACK(+[](GtkEventControllerKey *c,guint sym,guint code,
                                                     GdkModifierType state,Window *w) {
    if (!w->pressed.count(code) && w->nativeKey(sym,state)) return;
    w->key(c,sym,code,state,false);
  }),this);
  gtk_widget_add_controller(access ? GTK_WIDGET(shell) : widget,keys);
  listenPointer(widget);
  pinch(widget,this);
}

static void translate(GtkEventController *c,double &x,double &y) {
  auto offset=static_cast<float *>(g_object_get_data(G_OBJECT(gtk_event_controller_get_widget(c)),"nb-origin"));
  if (offset) { x+=offset[0]; y+=offset[1]; }
}

void Window::listenPointer(GtkWidget *widget) {
  auto click = gtk_gesture_click_new();
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click),0);
  auto button = +[](GtkGestureClick *g,int presses,double x,double y,Window *w) {
    unsigned b = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(g));
    if (b>3 && b!=8 && b!=9) return;
    auto signal = g_signal_get_invocation_hint(g)->signal_id;
    bool down = signal==g_signal_lookup("pressed",GTK_TYPE_GESTURE_CLICK);
    auto event = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(g));
    auto c=GTK_EVENT_CONTROLLER(g);
    translate(c,x,y);
    if (down && event) copyInput=true;
    if (down && event && gtk_event_controller_get_widget(c)==GTK_WIDGET(w->area)) {
      for (size_t i=0;b==1 && i<w->edges.size();i+=5) {
        auto r=w->edges.data()+i;
        if (x<r[0] || y<r[1] || x>=r[0]+r[2] || y>=r[1]+r[3] || !gtk_window_get_resizable(w->shell) ||
            gtk_window_is_maximized(w->shell) || gtk_window_is_fullscreen(w->shell)) continue;
        // The codes are those of a Windows hit test, from HTLEFT on.
        static const GdkSurfaceEdge edges[]={GDK_SURFACE_EDGE_WEST,GDK_SURFACE_EDGE_EAST,GDK_SURFACE_EDGE_NORTH,
          GDK_SURFACE_EDGE_NORTH_WEST,GDK_SURFACE_EDGE_NORTH_EAST,GDK_SURFACE_EDGE_SOUTH,
          GDK_SURFACE_EDGE_SOUTH_WEST,GDK_SURFACE_EDGE_SOUTH_EAST};
        int edge=int(r[4])-10;
        if (edge<0 || edge>7) continue;
        gdk_toplevel_begin_resize(GDK_TOPLEVEL(native(w)),edges[edge],gdk_event_get_device(event),b,x,y,
                                  gdk_event_get_time(event));
        return;
      }
      for (size_t i=0;i<w->controls.size();i+=5) {
        auto r=w->controls.data()+i;
        if (x>=r[0] && y>=r[1] && x<r[0]+r[2] && y<r[1]+r[3])
          return w->pointer(c,0,b==3 ? 1 : b==2 ? 2 : 0,x,y);
      }
      for (size_t i=0;i<w->drag.size();i+=4) {
        auto r = w->drag.data()+i;
        if (x<r[0] || y<r[1] || x>=r[0]+r[2] || y>=r[1]+r[3]) continue;
        auto top = GDK_TOPLEVEL(gtk_native_get_surface(GTK_NATIVE(w->shell)));
        if (b!=1 || presses==2) {
          auto gesture=b==1 ? GDK_TITLEBAR_GESTURE_DOUBLE_CLICK : b==2 ?
            GDK_TITLEBAR_GESTURE_MIDDLE_CLICK : GDK_TITLEBAR_GESTURE_RIGHT_CLICK;
          if (gdk_toplevel_titlebar_gesture(top,gesture)) return;
          g_autofree char *action=nullptr;
          g_object_get(gtk_widget_get_settings(GTK_WIDGET(w->shell)),b==1 ? "gtk-titlebar-double-click" :
            b==2 ? "gtk-titlebar-middle-click" : "gtk-titlebar-right-click",&action,nullptr);
          if (!g_strcmp0(action,"menu")) gdk_toplevel_show_window_menu(top,event);
          else if (!g_strcmp0(action,"lower")) gdk_toplevel_lower(top);
          else if (!g_strcmp0(action,"minimize")) gtk_window_minimize(w->shell);
          else if (!g_strcmp0(action,"toggle-maximize") && gtk_window_get_resizable(w->shell))
            (gtk_window_is_maximized(w->shell) ? gtk_window_unmaximize : gtk_window_maximize)(w->shell);
          return;
        }
        gdk_toplevel_begin_move(top,gdk_event_get_device(event),b,x,y,gdk_event_get_time(event));
        return;
      }
    }
    w->pointer(GTK_EVENT_CONTROLLER(g),down ? 0 : 2,b>=8 ? b-5 : b==3 ? 1 : b==2 ? 2 : 0,x,y);
  };
  g_signal_connect(click,"pressed",G_CALLBACK(button),this);
  g_signal_connect(click,"released",G_CALLBACK(button),this);
  g_signal_connect(click,"cancel",G_CALLBACK(+[](GtkGesture *,GdkEventSequence *,Window *w) {
    for (unsigned i=0;i<5;++i) w->pointer(nullptr,3,i,w->mouseX,w->mouseY);
  }),this);
  gtk_widget_add_controller(widget,GTK_EVENT_CONTROLLER(click));
  auto motion = gtk_event_controller_motion_new();
  g_signal_connect(motion,"motion",G_CALLBACK(+[](GtkEventController *c,double x,double y,Window *w) {
    if (capture.granted && capture.area==GTK_WIDGET(w->area)) return capture.motion(x,y);
    translate(c,x,y);
    // GTK also sends motion where only what is under the pointer has changed.
    if (float(x)!=w->mouseX || float(y)!=w->mouseY) w->hidePointer(false);
    w->pointer(c,1,w->active[0] ? 0 : w->active[1] ? 1 : w->active[2] ? 2 : w->active[3] ? 3 : w->active[4] ? 4 : 0,x,y);
  }),this);
  g_signal_connect(motion,"leave",G_CALLBACK(+[](GtkEventController *c,Window *w) {
    if (!w->active[0] && !w->active[1] && !w->active[2] && !w->active[3] && !w->active[4]) w->pointer(c,1,0,-1,-1);
  }),this);
  gtk_widget_add_controller(widget,motion);
  auto wheel = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
  g_signal_connect(wheel,"scroll",G_CALLBACK(+[](GtkEventControllerScroll *c,double dx,double dy,Window *w) {
    bool precise = gtk_event_controller_scroll_get_unit(c)==GDK_SCROLL_UNIT_SURFACE;
    auto mods = modifiers(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(c)));
    float factor = precise ? 1 : 48;
    w->app->ledger.emit(w->id,2,{unsigned(precise)<<16,mods,bits(w->mouseX),bits(w->mouseY),
                                bits(dx*factor),bits(dy*factor)});
    return TRUE;
  }),this);
  gtk_widget_add_controller(widget,wheel);
}

static App *application(int64_t a) { return reinterpret_cast<App *>(a); }

static void flushKeys(App *app) {
  auto &l = app->ledger;
  while (!l.blocked && l.barriers.empty() && !l.deferred.empty()) {
    auto k = std::move(l.deferred.front());
    l.deferred.pop_front();
    auto it = app->windows.find(k.window);
    if (it!=app->windows.end()) it->second->process(k);
  }
}
} // namespace

void nb_host_window_set_frame_demand(int64_t handle,int active) {
  auto w = window(handle);
  if (active && !w->tick) {
    w->tick = gtk_widget_add_tick_callback(GTK_WIDGET(w->area),[](GtkWidget *,GdkFrameClock *,void *data) {
      auto win = static_cast<Window *>(data);
      win->tick = 0;
      win->app->ledger.frame = true;
      return G_SOURCE_REMOVE;
    },w,nullptr);
  } else if (!active && w->tick) {
    gtk_widget_remove_tick_callback(GTK_WIDGET(w->area),w->tick);
    w->tick=0;
  }
}

#ifdef NB_LINUX_TEST
static gint64 lastTurn;
#endif

int32_t nb_host_peek_dispatch(int64_t handle,int ms,NbDispatchEntry *out,int cap) {
  if (!handle || !out || cap<=0) return NB_POLL_ERROR;
  auto app = application(handle);
  flushKeys(app);
  auto &l = app->ledger;
  l.pump(ms);
#ifdef NB_LINUX_TEST
  lastTurn = g_get_monotonic_time();
#endif
  int n=0;
  for (auto &[token,p] : l.entries) {
    if (l.blocked && token>=l.blocked) break;
    if (!p.consumed) out[n++]=p.item;
    if (n==cap) break;
  }
  return n;
}

void nb_host_consume_dispatch_entry(int64_t handle,uint32_t channel,uint64_t token) {
  auto &entries = application(handle)->ledger.entries;
  auto it = entries.find(token);
  if (it!=entries.end() && it->second.item.channel==channel) it->second.consumed=true;
}

int32_t nb_host_poll_dispatch(int64_t handle,int ms,NbDispatchEntry *out,int cap) {
  int n = nb_host_peek_dispatch(handle,ms,out,cap);
  for (int i=0; i<n; ++i) nb_host_consume_dispatch_entry(handle,out[i].channel,out[i].payload_handle);
  return n;
}

int32_t nb_host_take_event_group(int64_t handle,uint64_t token,uint8_t *out,int cap,int *required) {
  if (required) *required=0;
  if (!handle || !out || cap<0) return NB_POLL_ERROR;
  auto &entries = application(handle)->ledger.entries;
  auto it = entries.find(token);
  if (it==entries.end() || it->second.item.channel!=NB_DISPATCH_CHAN_EVENT_RING) return 0;
  int n = it->second.words.size()*4;
  if (required) *required=n;
  if (cap<n) return NB_POLL_BUFFER_TOO_SMALL;
  std::memcpy(out,it->second.words.data(),n);
  entries.erase(it);
  return n;
}

void nb_host_ack_barrier(int64_t handle,uint64_t serial) {
  auto &barriers = application(handle)->ledger.barriers;
  barriers.erase(barriers.begin(),barriers.upper_bound(serial));
}

void nb_host_retire_barrier(int64_t handle,uint64_t serial) {
  application(handle)->ledger.barriers.erase(serial);
}

int32_t nb_host_poll_events(int64_t handle,int ms,uint8_t *out,int cap) {
  if (!out || cap<0) return NB_POLL_ERROR;
  NbDispatchEntry batch[64];
  int n = nb_host_peek_dispatch(handle,ms,batch,64);
  if (n<0) return n;
  int used=0;
  for (int i=0; i<n; ++i) {
    auto &e = batch[i];
    if (e.channel!=NB_DISPATCH_CHAN_EVENT_RING) return used ? used : NB_POLL_COMMAND_PENDING;
    int len = nb_host_take_event_group(handle,e.payload_handle,out+used,cap-used,nullptr);
    if (len<=0) return used ? used : len;
    used+=len;
    if (e.barrier_serial) nb_host_retire_barrier(handle,e.barrier_serial);
  }
  return used;
}
