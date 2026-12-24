#include <gdk/x11/gdkx.h>
#include <X11/extensions/XTest.h>
extern "C" int nb_host_window_set_file_drop(int64_t,int);
extern "C" void nb_host_file_hover(int64_t,int (*)(int64_t,float,float,int64_t,int));

void nb_test_cancel_paste(int64_t);
bool nb_test_preview();

static void rich() {
  const uint16_t text[]={0x4e2d,0xd83d,0xde00};
  const char html[]="Version:0.9\r\n<html><!--StartFragment--><b>中</b><!--EndFragment--></html>";
  assert(nb_host_clipboard_set_rich(text,3,reinterpret_cast<const uint8_t *>(html),sizeof(html)-1));
}

static void transfers(int64_t app,int64_t win,GObject *keys) {
  auto clipboard=gdk_display_get_clipboard(gdk_display_get_default());
  uint8_t data[128]{};
  auto c=nb_clip_open(app);
  assert(c && nb_clip_watch(c,1));
  const uint8_t name[]="application/x-caret",raw[]={1,0,3,0},html[]="<b>t</b>";
  const uint16_t t[]={'t'};
  assert(nb_clip_offer(c,name,sizeof(name)-1,raw,4,t,1,html,8,0));
  int size;
  until([&]{size=nb_clip_read(c,name,sizeof(name)-1,nullptr,0);return size!=-3;});
  assert(size==4 && nb_clip_read(c,name,sizeof(name)-1,data,4)==4 && !memcmp(data,raw,4));
  assert(nb_host_clipboard_get_rich(data,128,128)>6 && !nb_clip_watch(c,2));
  assert(nb_clip_offer(c,nullptr,0,nullptr,0,t,1,nullptr,0,25));
  assert(gdk_content_formats_contain_mime_type(gdk_clipboard_get_formats(clipboard),"x-kde-passwordManagerHint"));
  until([&] {return !nb_host_clipboard_get_utf16(nullptr,0);});
  assert(nb_clip_offer(c,nullptr,0,nullptr,0,t,1,nullptr,0,25));
  rich();
  nb_clip_close(c);
  assert(nb_host_clipboard_get_utf16(nullptr,0)==3);
  uint16_t paths[]={'/','a',0,'/',0x4e2d};
  assert(nb_host_transfer(win,0,nullptr,0,paths,5,nullptr,0)==1);
  assert(nb_host_clipboard_get_data(data,128,128)==-7 && !std::memcmp(data,"/a\0/中",7));
  auto formats=gdk_clipboard_get_formats(clipboard);
  assert(gdk_content_formats_contain_mime_type(formats,"text/uri-list"));
  auto png=reinterpret_cast<const uint8_t *>("\211PNG\r\n\032\n1234");
  assert(nb_host_transfer(win,0,png,12,nullptr,0,nullptr,0)==1);
  assert(!nb_host_clipboard_get_data(data,128,11));
  assert(nb_host_clipboard_get_data(data,128,128)==12 && !std::memcmp(data,png,12));
  rich();
  GSubprocess *child=nullptr;
  if (GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    auto listener=nb_clip_open(app);
    assert(listener && nb_clip_watch(listener,1));
    child=g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_PIPE,nullptr,"/proc/self/exe","--owner",nullptr);
    char ready[6];
    assert(child && g_input_stream_read_all(g_subprocess_get_stdout_pipe(child),ready,6,nullptr,nullptr,nullptr));
    assert(!std::memcmp(ready,"ready\n",6));
    until([&] { return !gdk_clipboard_is_local(clipboard) &&
      gdk_content_formats_contain_mime_type(gdk_clipboard_get_formats(clipboard),"text/html"); });
    assert(nb_clip_watch(listener,2) && !nb_clip_watch(listener,2));
    nb_clip_close(listener);

    gboolean done=FALSE;
    g_signal_emit_by_name(keys,"key-pressed",GDK_KEY_Insert,118,GDK_SHIFT_MASK,&done);
    g_signal_emit_by_name(keys,"key-released",GDK_KEY_Insert,118,GDK_SHIFT_MASK);
    NbDispatchEntry e[2]{};
    uint32_t words[64];
    int phase=0;
    until([&] {
      int n=nb_host_peek_dispatch(app,0,e,2);
      for (int i=0;i<n;++i) {
        assert(nb_host_take_event_group(app,e[i].payload_handle,reinterpret_cast<uint8_t *>(words),sizeof(words),nullptr)>0);
        assert(words[10]=='v' && (words[5]>>16)==unsigned(phase++));
      }
      return phase==2;
    });
  }
  uint16_t s[3]{};
  assert(nb_host_clipboard_get_utf16(s,3)==3 && s[0]==0x4e2d && s[2]==0xde00);
  assert(nb_host_clipboard_get_rich(data,sizeof(data),1)==10);
  int n=nb_host_clipboard_get_rich(data,sizeof(data),128);
  assert(n>20 && !std::memcmp(data+n-10,"<b>中</b>",10));
  if (child) {
    gboolean done=FALSE;
    g_subprocess_force_exit(child);
    g_subprocess_wait(child,nullptr,nullptr);
    g_object_unref(child);
    puts("LINUX_CROSS_PROCESS_PASTE_PASS");
    auto display=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto widget=gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(keys));
    auto surface=gtk_native_get_surface(gtk_widget_get_native(widget));
    auto other=XCreateSimpleWindow(display,DefaultRootWindow(display),0,0,16,16,0,0,0);
    XMapWindow(display,other);
    XSetInputFocus(display,other,RevertToParent,CurrentTime);
    XFlush(display);
    until([&] { return !nb_host_window_is_key(win); });
    child=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,"/proc/self/exe","--image",nullptr);
    assert(child);
    until([&] { return gdk_content_formats_contain_mime_type(gdk_clipboard_get_formats(clipboard),"image/png"); });
    auto start=g_get_monotonic_time();
    XSetInputFocus(display,gdk_x11_surface_get_xid(surface),RevertToParent,CurrentTime);
    XFlush(display);
    until([&] { return nb_host_window_is_key(win) && nb_test_preview(); });

    std::fprintf(stderr,"focus with 5.7 MB PNG: %ld us, preview skipped PNG\n",long(g_get_monotonic_time()-start));
    NbDispatchEntry entries[64];
    int n=nb_host_poll_dispatch(app,0,entries,64);
    for (int i=0;i<n;++i) nb_host_ack_barrier(app,entries[i].barrier_serial);
    g_signal_emit_by_name(keys,"key-pressed",GDK_KEY_v,55,GDK_CONTROL_MASK,&done);
    nb_test_cancel_paste(win);
    assert(!nb_host_peek_dispatch(app,0,entries,64));
    g_signal_emit_by_name(keys,"key-pressed",GDK_KEY_v,55,GDK_CONTROL_MASK,&done);
    until([&] { return nb_host_clipboard_get_data(nullptr,0,1<<24)>5000000; });
    assert(nb_host_poll_dispatch(app,0,entries,64)>=1);
    g_subprocess_send_signal(child,SIGSTOP);
    auto drain=[&]() {
      int n=nb_host_poll_dispatch(app,0,entries,64);
      for (int i=0;i<n;++i) nb_host_ack_barrier(app,entries[i].barrier_serial);
    };
    for (int i=0;i<3;++i) {
      XSetInputFocus(display,other,RevertToParent,CurrentTime);
      XFlush(display);
      until([&] { return !nb_host_window_is_key(win); });
      XSetInputFocus(display,gdk_x11_surface_get_xid(surface),RevertToParent,CurrentTime);
      XFlush(display);
      until([&] { return nb_host_window_is_key(win); });
      drain();
      assert(nb_host_clipboard_get_data(nullptr,0,1<<24)>5000000);
    }
    XDestroyWindow(display,other);
    g_subprocess_force_exit(child);
    g_subprocess_wait(child,nullptr,nullptr);
    g_object_unref(child);
    until([&] { return !nb_host_clipboard_get_data(nullptr,0,1<<24); });
    child=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,"/proc/self/exe","--image",nullptr);
    until([&] { return nb_test_preview(); });
    g_subprocess_send_signal(child,SIGSTOP);
    drain();
    auto click=[&]() {
      auto before=g_get_monotonic_time();
      auto list=gtk_widget_observe_controllers(widget);
      for (unsigned i=0;i<g_list_model_get_n_items(list);++i) {
        auto c=g_list_model_get_item(list,i);
        if (GTK_IS_GESTURE_CLICK(c)) {
          g_signal_emit_by_name(c,"pressed",1,10.,10.);
          g_signal_emit_by_name(c,"released",1,10.,10.);
        }
        g_object_unref(c);
      }
      g_object_unref(list);
      until([&] { return nb_host_peek_dispatch(app,0,entries,64)>=2; });
      drain();
      return g_get_monotonic_time()-before;
    };
    assert(click()>=3900000);
    gint64 longest=0;
    for (int i=0;i<10;++i) longest=std::max(longest,click());
    std::fprintf(stderr,"ten clicks after timeout, longest %ld us\n",long(longest));
    assert(longest<50000);
    g_subprocess_force_exit(child);
    g_subprocess_wait(child,nullptr,nullptr);
    g_object_unref(child);
    puts("LINUX_ON_DEMAND_PNG_PASS");
  }
}

static bool hovering;
static void dragFiles(int64_t app,int64_t win,GtkWindow *top) {
  auto widget=gtk_window_get_child(top);
  assert(nb_host_window_set_file_drop(win,1));
  nb_host_file_hover(win,[](int64_t,float x,float y,int64_t p,int n) {
    if (n) {
      assert(x>0 && y>0 && std::string(reinterpret_cast<char *>(p),n)==std::string("中.txt\0text/plain",18));
      hovering=true;
    }
    return 1;
  });
  const char path[]="/tmp/中.txt";
  if (GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
    auto x=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto surface=gtk_native_get_surface(GTK_NATIVE(top));
    Window child;
    int left,above;
    XTranslateCoordinates(x,gdk_x11_surface_get_xid(surface),DefaultRootWindow(x),0,0,&left,&above,&child);
    auto move=[&](int dx) { XTestFakeMotionEvent(x,-1,left+dx,above+160,0); XFlush(x); };
    move(150);
    XTestFakeButtonEvent(x,1,True,0);
    XFlush(x);
    NbDispatchEntry e[64]{};
    uint64_t serial=0;
    until([&] {
      int n=nb_host_peek_dispatch(app,0,e,64);
      for (int i=0;i<n;++i) if (e[i].barrier_serial) serial=e[i].barrier_serial;
      return serial!=0;
    });
    nb_host_ack_barrier(app,serial);
    auto units=g_utf8_to_utf16(path,-1,nullptr,nullptr,nullptr);
    assert(nb_host_transfer(win,1,nullptr,0,units,10,nullptr,0)==1);
    g_free(units);
    int i=0;
    until([&] { if (!(i++%20)) move(240+(i/20)%100); return hovering; });
    XTestFakeButtonEvent(x,1,False,0);
    XFlush(x);
    until([&] { return nb_host_transfer(win,-1,nullptr,0,nullptr,0,nullptr,0)==1; });
  } else {
    auto controllers=gtk_widget_observe_controllers(widget);
    auto file=g_file_new_for_path(path);
    GValue value=G_VALUE_INIT;
    g_value_init(&value,GDK_TYPE_FILE_LIST);
    g_value_take_boxed(&value,gdk_file_list_new_from_array(&file,1));
    gboolean handled=FALSE;
    for (unsigned i=0;i<g_list_model_get_n_items(controllers);++i) {
      auto c=g_list_model_get_item(controllers,i);
      if (GTK_IS_DROP_TARGET(c)) g_signal_emit_by_name(c,"drop",&value,60.,70.,&handled);
      g_object_unref(c);
    }
    assert(handled && hovering);
    g_value_unset(&value);
    g_object_unref(file);
    nb_host_file_hover(win,[](int64_t,float,float,int64_t p,int n) {
      return int(n && std::string(reinterpret_cast<char *>(p),n)=="text/plain");
    });
    g_value_init(&value,G_TYPE_STRING);
    g_value_set_string(&value,"hello");
    handled=FALSE;
    for (unsigned i=0;i<g_list_model_get_n_items(controllers);++i) {
      auto c=g_list_model_get_item(controllers,i);
      if (GTK_IS_DROP_TARGET(c)) g_signal_emit_by_name(c,"drop",&value,60.,70.,&handled);
      g_object_unref(c);
    }
    assert(handled);
    g_value_unset(&value);
    g_object_unref(controllers);
  }
  NbDispatchEntry e[128]{};
  int n=nb_host_peek_dispatch(app,0,e,128);
  bool fileSeen=false;
  for (int i=0;i<n;++i) if (e[i].channel==NB_DISPATCH_CHAN_HOST_CMD) {
    uint64_t token=e[i].payload_handle,num;
    uint32_t meta[4];
    float xy[2];
    uint8_t bytes[64];
    int size;
    assert(nb_host_take_host_command(app,token,meta,&num,xy,bytes,1,&size)==NB_POLL_BUFFER_TOO_SMALL);
    assert(nb_host_take_host_command(app,token,meta,&num,xy,bytes,sizeof(bytes),&size)==1);
    assert(meta[0]==NB_HOST_CMD_FILES_DROPPED && meta[3]==1 && xy[0]>0 && xy[1]>0);
    if (!fileSeen) {
      assert(!meta[2] && size==16 && bytes[0]==12 && !std::memcmp(bytes+4,path,12));
      fileSeen=true;
      if (!GDK_IS_X11_DISPLAY(gdk_display_get_default())) continue;
    } else {
      assert(meta[2]==1 && size==9 && bytes[0]==5 && !std::memcmp(bytes+4,"hello",5));
    }
    assert(nb_host_window_set_file_drop(win,0));
    puts("LINUX_FILE_DROP_PASS");
    return;
  }
  assert(false);
}
