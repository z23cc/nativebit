static void snapshot(GtkNative *native,const char *path) {
    auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto xid=gdk_x11_surface_get_xid(gtk_native_get_surface(native));
    auto end=g_get_monotonic_time()+200000;
    while (g_get_monotonic_time()<end) { g_main_context_iteration(nullptr,FALSE); g_usleep(1000); }
    XWindowAttributes a;
    assert(XGetWindowAttributes(d,xid,&a));
    auto image=XGetImage(d,xid,0,0,a.width,a.height,AllPlanes,ZPixmap);
    auto pix=gdk_pixbuf_new(GDK_COLORSPACE_RGB,FALSE,8,a.width,a.height);
    for (int y=0;y<a.height;++y) for (int x=0;x<a.width;++x) {
      auto rgb=XGetPixel(image,x,y);
      auto dest=gdk_pixbuf_get_pixels(pix)+gdk_pixbuf_get_rowstride(pix)*y+x*3;
      dest[0]=rgb>>16; dest[1]=rgb>>8; dest[2]=rgb;
    }
    assert(gdk_pixbuf_save(pix,path,"png",nullptr,nullptr));
    g_object_unref(pix);
    XDestroyImage(image);
}
extern "C" {
int nb_views_enable(int64_t);
int nb_views_create(int64_t,uint64_t,uint64_t,const uint8_t *,int,uint32_t);
void nb_views_disable(int64_t);
void nb_views_action(int64_t,uint64_t,int);
uint64_t nb_views_focused(int64_t);
uint64_t nb_views_failed(int64_t);
int nb_views_press(int64_t,float *);
int nb_views_reserve(int64_t,const uint8_t *,int);
void nb_views_begin(int64_t,uint32_t,uint32_t,float);
int nb_views_place(int64_t,uint64_t,uint64_t,uint32_t,int,const float *,int);
}

int64_t nb_test_window_target(int64_t);
static void views(int64_t app) {
  auto w=nb_host_window_create(app,nullptr,0,320,120);
  assert(w && nb_views_enable(w) && !nb_views_enable(w));
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  nb_views_disable(w);
  assert(nb_views_enable(w));
  auto make=[](uint32_t,uint64_t,uint64_t,uint32_t) {
    auto entry=gtk_entry_new();
    gtk_editable_set_text(GTK_EDITABLE(entry),"NativeBit on Linux");
    return entry;
  };
  const auto name=reinterpret_cast<const uint8_t *>("Entry");
  assert(nb_views_create(w,1,7,name,5,0)<0);
  assert(nb_linux_register_view(app,nb_host_window_id(w),"Entry",make));
  assert(nb_views_create(w,1,7,name,5,0)==1);
  assert(nb_views_reserve(w,reinterpret_cast<const uint8_t *>("p"),1));
  nb_host_window_show(w);
  float scale;
  int px[2];
  until([&] { return gtk_widget_get_width(GTK_WIDGET(top))>0 && nb_host_window_get_metrics(w,px,&scale); });
  struct { NbFrameHeader h; NbCmdWire c[3]; NbQuad q[3]; } frame{};
  auto &h=frame.h;
  h.magic=NB_FRAME_MAGIC; h.version=NB_FRAME_VERSION; h.flags=1;
  h.frame_id=17; h.cmd_count=h.quad_count=3;
  h.scale_factor=scale; h.viewport_w_px=px[0]; h.viewport_h_px=px[1];
  h.clear_rgba=0xff43200e;
  h.cmd_offset=sizeof h; h.quad_offset=sizeof h+sizeof frame.c; h.total_bytes=sizeof frame;
  auto &q=frame.q[0];
  q.x=32*scale; q.y=40*scale; q.w=256*scale; q.h=40*scale;
  q.r_tl=q.r_tr=q.r_bl=q.r_br=6*scale;
  q.fill_rgba=0xffff00ff;
  auto &over=frame.q[1];
  over.x=218*scale; over.y=28*scale; over.w=76*scale; over.h=64*scale;
  over.fill_rgba=0xffe7c143;
  over.r_tl=over.r_tr=over.r_bl=over.r_br=8*scale;
  auto &shade=frame.q[2];
  shade.x=184*scale; shade.y=48*scale; shade.w=shade.h=24*scale;
  shade.fill_rgba=0x80000000;
  for (int i=0;i<3;++i) {
    frame.c[i].tag=NB_CMD_DRAW_QUAD_RANGE;
    frame.c[i].w1=i;
    frame.c[i].w2=1;
  }
  auto submit=[&](unsigned frameID,int inert=0) {
    nb_views_begin(w,frameID,nb_host_window_metrics_gen(w),scale);
    float values[]={q.x,q.y,q.w,q.h,q.x,q.y,q.w,q.h,1,1,q.x,q.y,q.w,q.h,1,
       q.x,q.y,q.w,q.h,q.r_tl,q.r_tr,q.r_br,q.r_bl,over.x,over.y,over.w,over.h,0};
    assert(nb_views_place(w,1,7,0,inert,values,std::size(values))==2);
    return nb_host_window_submit(w,reinterpret_cast<uint8_t *>(&frame),sizeof frame);
  };
  auto overlay=GTK_OVERLAY(gtk_window_get_child(top));
  auto entry=gtk_widget_get_first_child(gtk_overlay_get_child(overlay));
  assert(!gtk_widget_get_visible(entry));
  assert(submit(17)==NB_SUBMIT_ACCEPTED);
  until([&]{return gtk_widget_get_mapped(entry) && gtk_widget_get_width(entry)>0 && nb_test_presented(w,0);});
  auto pick=[&](int x,int y) { return gtk_widget_pick(GTK_WIDGET(overlay),x,y,GTK_PICK_DEFAULT); };
  assert(gtk_widget_is_ancestor(pick(50,60),entry) || pick(50,60)==entry);
  assert(GTK_IS_GL_AREA(pick(230,60)) && GTK_IS_GL_AREA(pick(32,40)));
  nb_views_action(w,1,4);
  assert(nb_views_focused(w)==1);
  gtk_editable_select_region(GTK_EDITABLE(entry),0,9);
  assert(submit(16)==NB_SUBMIT_NEED_FULL);
  int first,last;
  assert(gtk_editable_get_selection_bounds(GTK_EDITABLE(entry),&first,&last) && first==0 && last==9);
  if (GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    if (auto path=g_getenv("NB_VIEWS_PNG")) snapshot(GTK_NATIVE(top),path);
    auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto xid=gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top)));
    auto pixel=[&](int x,int y) {
      auto image=XGetImage(d,xid,x*scale,y*scale,1,1,AllPlanes,ZPixmap);
      auto rgb=XGetPixel(image,0,0)&0xffffff;
      XDestroyImage(image);
      return rgb;
    };
    until([&]{return pixel(252,60)==0x43c1e7;});
    unsigned gray=pixel(196,60)&255;
    fprintf(stderr,"50%% black over entry %u\n",gray);
    assert(gray>=184 && gray<=190);
    XSetInputFocus(d,xid,RevertToParent,CurrentTime);
    XWarpPointer(d,None,xid,0,0,0,0,100*scale,60*scale);
    XTestFakeButtonEvent(d,1,True,CurrentTime);
    XTestFakeButtonEvent(d,1,False,CurrentTime);
    XFlush(d);
    float pos[2]{};
    bool pressed=false;
    until([&]{return pressed || (pressed=nb_views_press(w,pos));});
    assert(pos[0]==100 && pos[1]==60);
    auto key=[&](int symbol,bool down) {
      XTestFakeKeyEvent(d,XKeysymToKeycode(d,symbol),down,CurrentTime);
      XFlush(d);
    };
    key(XK_h,true); key(XK_h,false);
    until([&]{return strchr(gtk_editable_get_text(GTK_EDITABLE(entry)),'h')!=nullptr;});
    key(XK_Control_L,true); key(XK_p,true); key(XK_p,false); key(XK_Control_L,false);
    bool reserved=false;
    until([&]{
      if (reserved) return true;
      NbDispatchEntry entries[64];
      int count=nb_host_poll_dispatch(app,0,entries,64);
      for (int i=0;i<count;++i) {
        uint32_t words[64]{};
        int size=nb_host_take_event_group(app,entries[i].payload_handle,reinterpret_cast<uint8_t *>(words),sizeof words,nullptr);
        if (size>=44 && (words[0]&65535)==3 && words[5]==NB_MOD_CTRL && words[10]=='p') reserved=true;
        nb_host_ack_barrier(app,entries[i].barrier_serial);
      }
      return reserved;
    });
  }
  assert(submit(17,1)==NB_SUBMIT_ACCEPTED && GTK_IS_GL_AREA(pick(50,60)));
  nb_views_action(w,1,2);
  assert(!gtk_widget_get_visible(entry));
  auto redraw=[&] {
    nb_views_begin(w,17,nb_host_window_metrics_gen(w),scale);
    assert(nb_host_window_submit(w,reinterpret_cast<uint8_t *>(&frame),sizeof frame)==NB_SUBMIT_ACCEPTED);
    return nb_test_damage(nb_test_window_target(w));
  };
  auto full=redraw();
  assert(full==uint64_t(px[0]*px[1]) && !gtk_widget_get_visible(entry));
  shade.fill_rgba=0xff00ff00;
  auto area=redraw();
  assert(area && area<full/10 && !redraw());
  auto reference=nb_host_offscreen_create(app,px[0],px[1]);
  assert(reference && nb_host_offscreen_submit(reference,reinterpret_cast<uint8_t *>(&frame),sizeof frame)==NB_SUBMIT_ACCEPTED);
  std::vector<uint8_t> actual(full*4),expected(full*4);
  assert(nb_host_offscreen_read_rgba(reference,expected.data(),expected.size()));
  assert(nb_host_offscreen_read_rgba(nb_test_window_target(w),actual.data(),actual.size()));
  assert(actual==expected);
  nb_host_offscreen_destroy(reference);
  puts("LINUX_VIEW_DAMAGE_PASS");
  g_object_ref(entry);
  gtk_widget_unparent(entry);
  assert(nb_views_failed(w)==1 && !nb_views_failed(w));
  g_object_unref(entry);
  const auto type=reinterpret_cast<const uint8_t *>("GtkTextView");
  assert(nb_views_create(w,2,8,type,11,0)==1);
  nb_views_action(w,2,0);
  nb_host_window_destroy(w);
  g_object_unref(top);
  puts("LINUX_HOST_VIEWS_PASS");
}
