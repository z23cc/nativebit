namespace {
struct Plane : Presenter {
  GtkPopover *popover;
  GtkGLArea *area;
  std::unique_ptr<Target> pending;
  float offset[2]{},x=0,y=0;
  GdkRectangle anchor{};
  bool passive=false;

  Plane(Window *owner):Presenter(owner->app,0,0) {
    popover=GTK_POPOVER(gtk_popover_new());
    gtk_popover_set_autohide(popover,false);
    gtk_popover_set_has_arrow(popover,false);
    gtk_popover_set_position(popover,GTK_POS_BOTTOM);
    gtk_widget_set_can_focus(GTK_WIDGET(popover),false);
    gtk_widget_add_css_class(GTK_WIDGET(popover),"nb-plane");
    gtk_widget_set_parent(GTK_WIDGET(popover),GTK_WIDGET(owner->area));
    area=GTK_GL_AREA(gtk_gl_area_new());
    gtk_gl_area_set_allowed_apis(area,GDK_GL_API_GLES);
    gtk_gl_area_set_required_version(area,3,0);
    gtk_gl_area_set_auto_render(area,false);
    gtk_popover_set_child(popover,GTK_WIDGET(area));
    g_object_set_data(G_OBJECT(area),"nb-origin",offset);
    owner->listenPointer(GTK_WIDGET(area));
    g_signal_connect(area,"render",G_CALLBACK(render),static_cast<Presenter *>(this));
  }

  ~Plane() {
    gtk_popover_popdown(popover);
    gtk_widget_unparent(GTK_WIDGET(popover));
  }

  bool show() {
    if (!app->device.current()) return false;
    wait();
    target=std::move(pending);
    signal();
    w=target->w;
    h=target->h;
    offset[0]=x; offset[1]=y;
    gtk_widget_set_size_request(GTK_WIDGET(area),anchor.width,anchor.height);
    GdkRectangle rect{anchor.x+anchor.width/2,anchor.y-1,1,1};
    gtk_popover_set_pointing_to(popover,&rect);
    gtk_popover_popup(popover);
    gtk_popover_present(popover);
    auto surface=gtk_native_get_surface(GTK_NATIVE(popover));
    if (!surface || gtk_gl_area_get_error(area)) return false;
    auto region=passive ? cairo_region_create() : nullptr;
    gdk_surface_set_input_region(surface,region);
    if (region) cairo_region_destroy(region);
    gtk_gl_area_queue_render(area);
    return true;
  }
};
}

static void contentOrigin(Window *w,int &left,int &top) {
  origin(w,left,top);
  graphene_point_t start{},offset{};
  if (gtk_widget_compute_point(GTK_WIDGET(w->area),GTK_WIDGET(w->shell),&start,&offset)) {
    double dx,dy;
    gtk_native_get_surface_transform(GTK_NATIVE(w->shell),&dx,&dy);
    left+=std::lround((offset.x-dx)*w->scale);
    top+=std::lround((offset.y-dy)*w->scale);
  }
}

extern "C" void nb_popup_screen(int64_t handle,float x,float y,float *out) {
  auto w=window(handle);
  int left,top;
  contentOrigin(w,left,top);
  out[5]=left; out[6]=top; out[7]=w->scale;
  out[0]=out[1]=0; out[2]=w->w; out[3]=w->h; out[4]=w->scale;
  auto list=gdk_display_get_monitors(gtk_widget_get_display(GTK_WIDGET(w->area)));
  double best=G_MAXDOUBLE;
  for (unsigned i=0;i<g_list_model_get_n_items(list);++i) {
    auto m=GDK_MONITOR(g_list_model_get_item(list,i));
    GdkRectangle r;
    double scale=gdk_monitor_get_scale_factor(m);
    if (GDK_IS_X11_MONITOR(m)) gdk_x11_monitor_get_workarea(m,&r);
    else {
      // Wayland keeps desktop coordinates private. GTK slides or flips the popup.
      if (m!=gdk_display_get_monitor_at_surface(gdk_monitor_get_display(m),native(w))) {
        g_object_unref(m);
        continue;
      }
      gdk_monitor_get_geometry(m,&r);
      r.x=r.y=0;
    }
    auto dx=std::clamp(x/scale,double(r.x),double(r.x+r.width))-x/scale;
    auto dy=std::clamp(y/scale,double(r.y),double(r.y+r.height))-y/scale;
    if (dx*dx+dy*dy<best) {
      best=dx*dx+dy*dy;
      out[0]=r.x*scale; out[1]=r.y*scale;
      out[2]=r.width*scale; out[3]=r.height*scale; out[4]=scale;
    }
    g_object_unref(m);
  }
}

extern "C" int nb_popup_stage_plane(int64_t handle,int i,float x,float y,float ox,float oy,
    int passive,const uint8_t *bytes,int n,const uint8_t *extra,int len) {
  auto w=window(handle);
  if (!i) w->staged=0;
  if (i!=w->staged || w->closing || capture.generation || !w->app->device.current()) return 0;
  Packet packet;
  if (validate(bytes,n,extra,len,packet)!=NB_SUBMIT_ACCEPTED ||
      (packet.sidecar.required_caps&NB_CAP_BACKDROP_BLUR)) return 0;
  auto &h=packet.header;
  if (!(h.scale_factor>0) || !good_dimensions(h.viewport_w_px,h.viewport_h_px)) return 0;
  try {
    if (size_t(i)==w->planes.size()) w->planes.emplace_back(std::make_shared<Plane>(w));
    auto &p=*w->planes[i];
    auto &t=p.pending;
    t.reset(new Target{w->app->device,w->app->book,int(h.viewport_w_px),int(h.viewport_h_px)});
    if (t->submit(packet)!=NB_SUBMIT_ACCEPTED) return 0;
    int left,top;
    contentOrigin(w,left,top);
    p.x=x; p.y=y;
    p.passive=passive;
    p.anchor={int(std::lround((ox+x*h.scale_factor-left)/w->scale)),
              int(std::lround((oy+y*h.scale_factor-top)/w->scale)),
              int(std::ceil(t->w/h.scale_factor)),int(std::ceil(t->h/h.scale_factor))};
    ++w->staged;
    return 1;
  } catch (const std::bad_alloc &) { return 0; }
}

extern "C" void nb_popup_finish(int64_t handle,int count) {
  auto w=window(handle);
  if (!count || count!=w->staged) w->planes.clear();
  else {
    w->planes.resize(count);
    for (auto &plane:w->planes) if (!plane->show()) {
      w->closing=2;
      w->planes.clear();
      w->app->ledger.frame=true;
      break;
    }
  }
  w->staged=0;
}

extern "C" int nb_popup_take_close(int64_t handle) {
  auto w=window(handle);
  auto code=w->closing;
  if (code) nb_popup_finish(handle,0);
  w->closing=0;
  return code;
}
#ifdef NB_LINUX_TEST
uint32_t nb_test_plane(int64_t handle) {
  auto w=window(handle);
  return w->planes.empty() ? 0 : w->planes[0]->samples[0];
}
bool nb_test_position(int64_t handle,float x,float y) {
  return window(handle)->mouseX==x && window(handle)->mouseY==y;
}
#endif
