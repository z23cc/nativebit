namespace {
// The compositor owns the grant. Keep a request pending until its locked
// event, and retire the two protocol objects together on any exit.
struct PointerCapture {
  GtkWidget *area=nullptr;
  GdkSurface *surface=nullptr;
  GdkCursor *cursor=nullptr;
  Ledger *ledger=nullptr;
  unsigned window=0,generation=0,timeout=0;
  bool granted=false,warping=false;
  Display *x=nullptr;
  int savedX=0,savedY=0;
  float centerX=0,centerY=0;
  wl_proxy *relative=nullptr,*constraint=nullptr,*constraints=nullptr,*manager=nullptr;
  wl_registry *registry=nullptr;
  wl_callback *sync=nullptr;

  void send(unsigned phase,float dx=0,float dy=0) {
    ledger->emit(window,1,{generation,0x80000000u|phase,bits(dx),bits(dy)});
  }
  void grant() {
    if (timeout) { g_source_remove(timeout); timeout=0; }
    granted=true;
    cursor=gtk_widget_get_cursor(area);
    if (cursor) g_object_ref(cursor);
    gtk_widget_set_cursor_from_name(area,"none");
    send(0);
  }
  void release(bool lost=false) {
    if (!generation) return;
    if (timeout) g_source_remove(timeout);
    if (x) {
      XUngrabPointer(x,CurrentTime);
      XWarpPointer(x,None,DefaultRootWindow(x),0,0,0,0,savedX,savedY);
      XFlush(x);
    }
    if (sync) wl_callback_destroy(sync);
    if (registry) wl_registry_destroy(registry);
    for (auto proxy:{relative,constraint,manager,constraints})
      if (proxy) wl_proxy_marshal_flags(proxy,0,nullptr,1,WL_MARSHAL_FLAG_DESTROY);
    if (granted) {
      gtk_widget_set_cursor(area,cursor);
      g_clear_object(&cursor);
    }
    if (lost) send(granted ? 3 : 2);
    *this={};
  }
  void warp() {
    int scale=gdk_surface_get_scale_factor(surface);
    graphene_point_t zero{},origin{};
    if (!gtk_widget_compute_point(area,GTK_WIDGET(gtk_widget_get_native(area)),&zero,&origin)) return;
    centerX=gtk_widget_get_width(area)/2;
    centerY=gtk_widget_get_height(area)/2;
    warping=true;
    XWarpPointer(x,None,gdk_x11_surface_get_xid(surface),0,0,0,0,
                 (origin.x+centerX)*scale,(origin.y+centerY)*scale);
    XFlush(x);
  }
  void motion(float px,float py) {
    if (!x) return;
    if (px==centerX && py==centerY) { warping=false; return; }
    if (warping) return;
    send(1,px-centerX,py-centerY);
    warp();
  }
  bool grabX(GdkDisplay *display) {
    if (!XGrabPointer || !XWarpPointer || !XQueryPointer || !XFlush || !XUngrabPointer) return false;
    auto d=gdk_x11_display_get_xdisplay(display);
    auto xid=gdk_x11_surface_get_xid(surface);
    XWindow root,child;
    int a,b;
    unsigned mask;
    if (!XQueryPointer(d,xid,&root,&child,&savedX,&savedY,&a,&b,&mask) ||
        XGrabPointer(d,xid,True,PointerMotionMask|ButtonReleaseMask|ButtonPressMask,GrabModeAsync,
                     GrabModeAsync,xid,None,CurrentTime)!=GrabSuccess) return false;
    x=d;
    warp();
    grant();
    return true;
  }
  void bind(wl_registry *r,unsigned id,const char *name) {
    static const wl_message drop={"destroy","",nullptr};
    static const wl_message states[]={{"locked","",nullptr},{"unlocked","",nullptr}};
    static const wl_message delta={"relative_motion","uuffff",nullptr};
    static const wl_interface lock={"zwp_locked_pointer_v1",1,1,&drop,2,states};
    static const wl_interface motion={"zwp_relative_pointer_v1",1,1,&drop,1,&delta};
    static const wl_interface *args[]={&lock,&wl_surface_interface,&wl_pointer_interface,&wl_region_interface,nullptr};
    static const wl_interface *pair[]={&motion,&wl_pointer_interface};
    static const wl_message commands[]={drop,{"lock_pointer","noo?ou",args}};
    static const wl_message methods[]={drop,{"get_relative_pointer","no",pair}};
    static const wl_interface locks={"zwp_pointer_constraints_v1",1,2,commands,0,nullptr};
    static const wl_interface deltas={"zwp_relative_pointer_manager_v1",1,2,methods,0,nullptr};
    lockType=&lock;
    motionType=&motion;
    if (!constraints && !strcmp(name,locks.name)) constraints=static_cast<wl_proxy *>(wl_registry_bind(r,id,&locks,1));
    if (!manager && !strcmp(name,deltas.name)) manager=static_cast<wl_proxy *>(wl_registry_bind(r,id,&deltas,1));
  }
  void startWayland() {
    auto device=gdk_seat_get_pointer(gdk_display_get_default_seat(gdk_surface_get_display(surface)));
    auto pointer=device ? gdk_wayland_device_get_wl_pointer(device) : nullptr;
    if (!pointer || !manager || !constraints) return release(true);
    auto wl=gdk_wayland_surface_get_wl_surface(surface);
    static void (*events[])(void)={
      reinterpret_cast<void (*)()>(+[](PointerCapture *self,wl_proxy *) { self->grant(); }),
      reinterpret_cast<void (*)()>(+[](PointerCapture *self,wl_proxy *) { self->release(true); })};
    static void (*moves[])(void)={reinterpret_cast<void (*)()>(
      +[](PointerCapture *self,wl_proxy *,unsigned,unsigned,int,int,int dx,int dy) {
        if (self->granted && (dx || dy)) self->send(1,dx/256.f,dy/256.f);
      })};
    relative=wl_proxy_marshal_flags(manager,1,motionType,1,0,nullptr,pointer);
    constraint=wl_proxy_marshal_flags(constraints,1,lockType,1,0,nullptr,wl,pointer,nullptr,1u);
    if (!relative || !constraint || wl_proxy_add_listener(relative,moves,this) ||
        wl_proxy_add_listener(constraint,events,this)) release(true);
  }
  const wl_interface *lockType=nullptr,*motionType=nullptr;
  bool requestWayland(GdkDisplay *display) {
    if (!wl_proxy_marshal_flags || !wl_proxy_get_version || !wl_proxy_add_listener || !wl_proxy_destroy) return false;
    auto d=gdk_wayland_display_get_wl_display(display);
    registry=wl_display_get_registry(d);
    static const wl_registry_listener names={
      [](void *p,wl_registry *r,unsigned id,const char *name,unsigned) {
        static_cast<PointerCapture *>(p)->bind(r,id,name);
      },[](void *,wl_registry *,unsigned) {}};
    static const wl_callback_listener done={[](void *p,wl_callback *,unsigned) {
      auto self=static_cast<PointerCapture *>(p);
      wl_callback_destroy(self->sync);
      self->sync=nullptr;
      wl_registry_destroy(self->registry);
      self->registry=nullptr;
      self->startWayland();
    }};
    if (!registry || wl_registry_add_listener(registry,&names,this)) return false;
    sync=wl_display_sync(d);
    if (!sync || wl_callback_add_listener(sync,&done,this)) return false;
    timeout=g_timeout_add(1500,[](void *p)->gboolean {
      auto self=static_cast<PointerCapture *>(p);
      self->timeout=0;
      self->release(true);
      return G_SOURCE_REMOVE;
    },this);
    return true;
  }
  bool change(Window *w,unsigned gen,bool take) {
    if (!take) {
      if (gen==generation && window==w->id) release();
      return true;
    }
    if (!gen || generation || !gtk_window_is_active(w->shell) || w->dragging || !w->planes.empty()) return false;
    generation=gen;
    window=w->id;
    area=GTK_WIDGET(w->area);
    ledger=&w->app->ledger;
    surface=gtk_native_get_surface(GTK_NATIVE(w->shell));
    auto d=gdk_surface_get_display(surface);
    if ((GDK_IS_X11_DISPLAY(d) && grabX(d)) || (GDK_IS_WAYLAND_DISPLAY(d) && requestWayland(d))) return true;
    release();
    return false;
  }
};
static PointerCapture capture;

static void pinch(GtkWidget *widget,Window *w) {
  auto gesture=gtk_gesture_zoom_new();
  auto finish=+[](GtkGesture *g,GdkEventSequence *,Window *w) {
    auto signal=g_signal_get_invocation_hint(g)->signal_id;
    unsigned phase=signal==g_signal_lookup("begin",GTK_TYPE_GESTURE) ? 1 :
                   signal==g_signal_lookup("end",GTK_TYPE_GESTURE) ? 3 : 4;
    w->zoom=1;
    double x=w->mouseX,y=w->mouseY;
    if (gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(g))) gtk_gesture_get_bounding_box_center(g,&x,&y);
    w->app->ledger.emit(w->id,2,{phase|65536,0x8000,bits(x),bits(y),0,bits(1)});
  };
  for (auto name:{"begin","end","cancel"}) g_signal_connect(gesture,name,G_CALLBACK(finish),w);
  g_signal_connect(gesture,"scale-changed",G_CALLBACK(+[](GtkGestureZoom *g,double zoom,Window *w) {
    if (!(zoom>0) || !std::isfinite(zoom)) return;
    double x=w->mouseX;
    double y=w->mouseY;
    if (gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(g))) gtk_gesture_get_bounding_box_center(GTK_GESTURE(g),&x,&y);
    w->app->ledger.emit(w->id,2,{65538,0x8000,bits(x),bits(y),0,bits(zoom/w->zoom)});
    w->zoom=zoom;
  }),w);
  gtk_widget_add_controller(widget,GTK_EVENT_CONTROLLER(gesture));
}
}
