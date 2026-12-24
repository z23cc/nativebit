// The nested compositor supplies a real Wayland pointer without a physical seat.
static void waylandCapture(int64_t app,int64_t win,GtkWindow *top) {
  auto d=XOpenDisplay(nullptr);
  assert(d);
  Window root,parent,*children;
  unsigned count;
  assert(XQueryTree(d,DefaultRootWindow(d),&root,&parent,&children,&count));
  for (unsigned i=0;i<count;++i) {
    XWindowAttributes attr;
    if (XGetWindowAttributes(d,children[i],&attr) && attr.map_state==IsViewable && attr.width>400) {
      XSetInputFocus(d,children[i],RevertToParent,CurrentTime);
      XWarpPointer(d,None,children[i],0,0,0,0,attr.width/2,attr.height/2);
    }
  }
  XFree(children);
  XFlush(d);
  gtk_window_fullscreen(top);
  until([&]{return gtk_window_is_active(top) && gtk_window_is_fullscreen(top);});
  XTestFakeRelativeMotionEvent(d,10,5,0);
  XFlush(d);
  double args[14]={15,1};
  auto lock=[&] { return nb_host_window_op(app,nb_host_window_id(win),23,args,nullptr,0); };
  assert(lock());
  auto click=g_timeout_add(250,[](void *p)->gboolean {
    auto x=static_cast<Display *>(p);
    XTestFakeButtonEvent(x,1,True,0); XTestFakeButtonEvent(x,1,False,0); XFlush(x);
    return G_SOURCE_REMOVE;
  },d);
  bool granted=false,moved=false;
  until([&] {
    if (moved) return true;
    NbDispatchEntry entries[64];
    int n=nb_host_peek_dispatch(app,10,entries,64);
    for (int i=0;i<n;++i) {
      auto &e=entries[i];
      uint32_t words[64]{};
      int needed;
      int len=nb_host_take_event_group(app,e.payload_handle,reinterpret_cast<uint8_t *>(words),sizeof words,&needed);
      nb_host_consume_dispatch_entry(app,e.channel,e.payload_handle);
      nb_host_ack_barrier(app,e.barrier_serial);
      if (len!=32 || words[4]!=15 || (words[0]&65535)!=1) continue;
      if (words[5]==0x80000000) {
        granted=true;
        XTestFakeRelativeMotionEvent(d,12,6,0);
        XFlush(d);
      } else if (words[5]==0x80000001) moved=granted && (words[6] || words[7]);
      else assert(!"Wayland pointer refused");
    }
    return moved;
  });
  args[1]=0;
  assert(lock());
  if (g_main_context_find_source_by_id(nullptr,click)) g_source_remove(click);
  XCloseDisplay(d);
  puts("LINUX_WAYLAND_CAPTURE_PASS");
}
