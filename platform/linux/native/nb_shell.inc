namespace {
#pragma weak XGetWMNormalHints
#pragma weak XSetWMNormalHints
#pragma weak XTranslateCoordinates
#pragma weak XMoveResizeWindow
#pragma weak XInternAtom
#pragma weak XChangeProperty
#pragma weak XDeleteProperty
#pragma weak XSendEvent
#pragma weak XChangeWindowAttributes
#pragma weak XGetWindowProperty
#pragma weak XQueryTree
#pragma weak XFree

static GdkSurface *native(Window *w) { return gtk_native_get_surface(GTK_NATIVE(w->shell)); }

static Display *xdisplay(Window *w) {
  auto d=gtk_widget_get_display(GTK_WIDGET(w->shell));
  return GDK_IS_X11_DISPLAY(d) ? gdk_x11_display_get_xdisplay(d) : nullptr;
}

static void origin(Window *w,int &left,int &top) {
  left=top=0;
  if (auto d=xdisplay(w)) {
    XWindow child;
    XTranslateCoordinates(d,gdk_x11_surface_get_xid(native(w)),DefaultRootWindow(d),0,0,&left,&top,&child);
  }
}

static void hints(Window *w) {
  auto d=xdisplay(w);
  if (!d) return;
  auto xid=gdk_x11_surface_get_xid(native(w));
  XSizeHints h{};
  long mask;
  XGetWMNormalHints(d,xid,&h,&mask);
  h.flags&=~(PMaxSize|PAspect);
  if (w->maxW>0) {
    h.flags|=PMaxSize;
    auto scale=gdk_surface_get_scale(native(w));
    h.max_width=std::lround(w->maxW*scale);
    h.max_height=std::lround(w->maxH*scale);
  }
  if (w->aspect>0) {
    h.flags|=PAspect;
    h.max_aspect.x=h.min_aspect.x=std::max(1,int(std::lround(std::min(1.,w->aspect)*1000000)));
    h.max_aspect.y=h.min_aspect.y=std::max(1,int(std::lround(std::min(1.,1/w->aspect)*1000000)));
  }
  XSetWMNormalHints(d,xid,&h);
  XFlush(d);
}

static bool stateHint(Window *w,const char *name,bool on) {
  auto d=xdisplay(w);
  if (!d) return false;
  auto xid=gdk_x11_surface_get_xid(native(w));
  auto key=XInternAtom(d,"_NET_WM_STATE",False),value=XInternAtom(d,name,False);
  if (gtk_widget_get_mapped(GTK_WIDGET(w->shell))) {
    XEvent event{};
    auto &msg=event.xclient;
    msg.type=ClientMessage;
    msg.window=xid;
    msg.message_type=key;
    msg.format=32;
    msg.data.l[0]=on;
    msg.data.l[1]=value;
    msg.data.l[3]=1;
    XSendEvent(d,DefaultRootWindow(d),False,SubstructureNotifyMask|SubstructureRedirectMask,&event);
  } else {
    Atom kind;
    int format;
    unsigned long count=0,after;
    unsigned char *data=nullptr;
    XGetWindowProperty(d,xid,key,0,128,False,XA_ATOM,&kind,&format,&count,&after,&data);
    std::vector<Atom> states;
    if (data && format==32) for (unsigned i=0;i<count;++i) {
      auto item=reinterpret_cast<Atom *>(data)[i];
      if (item!=value) states.push_back(item);
    }
    if (data) XFree(data);
    if (on) states.push_back(value);
    XChangeProperty(d,xid,key,XA_ATOM,32,PropModeReplace,
        reinterpret_cast<const unsigned char *>(states.data()),states.size());
  }
  XFlush(d);
  return true;
}

static void transparent(Window *w) {
  auto widget=GTK_WIDGET(w->shell);
  if (w->holes || w->blur) gtk_widget_add_css_class(widget,"nativebit-clear");
  else gtk_widget_remove_css_class(widget,"nativebit-clear");
  if (w->app->device.current()) w->wait();
  w->target.reset();
  ++w->generation;
  w->app->ledger.signal(w->id,4,w->w,w->h,w->scale);
}

static void hitRegion(Window *w) {
  auto &t=w->target;
  if (!t->ready()) return;
  std::vector<uint32_t> pixels(size_t(t->w)*t->h);
  glReadPixels(0,0,t->w,t->h,GL_RGBA,GL_UNSIGNED_BYTE,pixels.data());
  if (glGetError()!=GL_NO_ERROR) return;
  auto region=cairo_region_create();
  for (int y=0;y<t->h;++y) {
    auto row=pixels.data()+size_t(y)*t->w;
    for (int start=0;start<t->w;) {
      while (start<t->w && !(row[start]>>24)) ++start;
      int end=start;
      while (end<t->w && row[end]>>24) ++end;
      if (start<end) {
        int x0=std::floor(start/w->scale),y0=std::floor(y/w->scale);
        cairo_rectangle_int_t r{x0,y0,int(std::ceil(end/w->scale))-x0,int(std::ceil((y+1)/w->scale))-y0};
        cairo_region_union_rectangle(region,&r);
      }
      start=end;
    }
  }
  gdk_surface_set_input_region(native(w),region);
  cairo_region_destroy(region);
}

static void linearColor(float *out,uint32_t color,float alpha) {
  for (int i=0;i<3;++i) {
    float c=((color>>(i*8))&255)/255.f;
    out[i]=alpha*(c<=0.04045f ? c/12.92f : std::pow((c+0.055f)/1.055f,2.4f));
  }
  out[3]=alpha;
}

static bool material(Window *w,double *v) {
  if (!v[0] && !w->blur) return true;
  if (v[0] && (w->holes || w->views)) return false;
  auto d=xdisplay(w);
  if (!d) return false;
  auto key=XInternAtom(d,"_KDE_NET_WM_BLUR_BEHIND_REGION",True);
  if (!key) return false;
  auto xid=gdk_x11_surface_get_xid(native(w));
  if (!v[0]) {
    XDeleteProperty(d,xid,key);
    std::fill_n(w->backdrop,12,0.f);
  }
  else {
    Atom kind;
    int format;
    unsigned long count=0,after;
    unsigned char *data=nullptr;
    XGetWindowProperty(d,DefaultRootWindow(d),XInternAtom(d,"_NET_SUPPORTED",False),
                       0,4096,False,XA_ATOM,&kind,&format,&count,&after,&data);
    auto a=reinterpret_cast<const Atom *>(data);
    bool ok=data && format==32 && std::find(a,a+count,key)!=a+count;
    if (data) XFree(data);
    if (!ok) return false;
    long region[4];
    for (int i=0;i<4;i++) region[i]=std::lround(v[i+4]*gdk_surface_get_scale(native(w)));
    w->backdrop[0]=region[0]; w->backdrop[1]=region[1];
    w->backdrop[2]=v[6]>0 ? region[0]+region[2] : G_MAXFLOAT;
    w->backdrop[3]=v[7]>0 ? region[1]+region[3] : G_MAXFLOAT;
    linearColor(w->backdrop+4,uint32_t(v[3]),.12f);
    XChangeProperty(d,xid,key,XA_CARDINAL,32,PropModeReplace,
        reinterpret_cast<unsigned char *>(region),v[6]>0 ? 4 : 0);
  }
  w->blur=v[0]!=0;
  transparent(w);
  return true;
}

static uint64_t quitRequest(App *app) {
  auto &l=app->ledger;
  auto token=l.next++;
  Payload p{{0,NB_DISPATCH_CHAN_HOST_CMD,0,token},{NB_HOST_CMD_APP_QUIT_REQUESTED,0,0,0}};
  p.number=token;
  l.entries.emplace(token,std::move(p));
  return token;
}

static bool roleAction(Window *w,int role) {
  if (role==1) quitRequest(w->app);
  else if (role==28) gtk_window_minimize(w->shell);
  else if (role==29) (gtk_window_is_maximized(w->shell) ? gtk_window_unmaximize : gtk_window_maximize)(w->shell);
  else if (role>=22 && role<=27) {
    unsigned key="zzxcva"[role-22];
    unsigned mods=NB_MOD_CTRL | (role==23 ? NB_MOD_SHIFT : 0);
    auto &l=w->app->ledger;
    for (unsigned phase:{0u,1u}) {
      Key k{w->id,virtualKey(key),mods,phase,key,key,{}};
      if (l.blocked || !l.barriers.empty() || !l.deferred.empty()) l.deferred.push_back(k);
      else w->process(k);
    }
  } else return false;
  return true;
}
}
