#include "../nb_linux.h"
#include "../../../common/nb_ax_test_packet.h"
#include <gtk/gtk.h>
#include <cassert>
#include <cstring>
#include <vector>
#include <string>
#include <cstdio>

extern "C" int64_t nb_machine_start(int64_t);
extern "C" void nb_machine_stop(int64_t);
extern "C" int nb_machine_bind(int64_t,int,uint32_t);
extern "C" void nb_host_window_set_unified_titlebar(int64_t,int);
extern "C" void nb_linux_caption(int64_t,uint32_t,float *);
extern "C" void nb_popup_screen(int64_t,float,float,float *);
extern "C" int nb_popup_stage_plane(int64_t,int,float,float,float,float,int,const uint8_t *,int,const uint8_t *,int);
extern "C" void nb_popup_finish(int64_t,int);
bool nb_test_position(int64_t,float,float);
uint32_t nb_test_plane(int64_t);
uint32_t nb_test_presented(int64_t,int);

template<class F> void until(F condition) {
  auto deadline = g_get_monotonic_time()+10000000;
  while (!condition() && g_get_monotonic_time()<deadline) {
    g_main_context_iteration(nullptr,FALSE);
    g_usleep(1000);
  }
  assert(condition());
}

unsigned nb_test_mismatches(int64_t);
unsigned nb_test_iterations(int64_t);

GtkIMContext *nb_test_ime(int64_t);
void nb_test_mark(int64_t,const char *,int);

static void ime(int64_t app,int64_t handle,GObject *keys) {
  auto context=nb_test_ime(handle);
  uint32_t data[64]{};
  auto take=[&]() {
    NbDispatchEntry e{};
    assert(nb_host_peek_dispatch(app,0,&e,1)==1);
    int n=nb_host_take_event_group(app,e.payload_handle,reinterpret_cast<uint8_t *>(data),sizeof(data),nullptr);
    assert(n>=40 && (data[0]&65535)==3 && data[7]==12);
  };
  uint16_t base[]={'a',0xd83d,0xde00};
  nb_host_window_sync_ime_model(handle,1,12,0,base,3,3,0,-1,0);
  nb_host_window_sync_ime_geometry(handle,12,3,15,20,1,18,1);
  for (auto key : {GDK_KEY_Left,GDK_KEY_Right}) {
    gboolean handled=FALSE;
    g_signal_emit_by_name(keys,"key-pressed",key,key,GDK_CONTROL_MASK|GDK_SHIFT_MASK,&handled);
    take();
    assert(data[5]==(NB_MOD_CTRL|NB_MOD_SHIFT) && data[11]==(key==GDK_KEY_Left ? 20u : 21u));
  }
  for (auto text : {"你好","かな","한글"}) {
    nb_test_mark(handle,text,1);
    take();
    assert((data[10]&65535)==2 && data[13]==1 && data[15]==0x10002);
    g_signal_emit_by_name(context,"commit",text);
    take();
    assert((data[10]&65535)==0 && data[13]==2 && (data[5]>>24)==3);
  }
  assert(nb_host_window_ime_edit_seq(handle)==6);
  nb_host_window_sync_ime_model(handle,1,12,0,base,3,3,0,-1,0);
  char *surrounding=nullptr;
  int cursor=0,anchor=0;
  assert(gtk_im_context_get_surrounding_with_selection(context,&surrounding,&cursor,&anchor));
  assert(std::strcmp(surrounding,"a😀你好かな한글")==0 && cursor==23 && cursor==anchor);
  g_free(surrounding);
  assert(gtk_im_context_delete_surrounding(context,-7,1));
  take();
  assert(data[11]==1 && data[12]==2);
  nb_test_mark(handle,"😀x",1);
  take();
  assert(data[13]==2);
  nb_test_mark(handle,"",0);
  take();
  assert((data[10]&65535)==0 && data[13]==0);
  std::string large(30001,'x');
  g_signal_emit_by_name(context,"commit",large.c_str());
  take();
  assert((data[10]&65535)==4);
  uint64_t token=uint64_t(data[12])<<32 | data[11];
  int meta[7];
  assert(nb_host_ime_spill_info(app,token,meta) && meta[5]==30001);
  std::vector<uint16_t> copy(30001);
  assert(!nb_host_ime_spill_take(app,token,copy.data(),30000,nullptr,0));
  assert(nb_host_ime_spill_take(app,token,copy.data(),30001,nullptr,0) && copy.back()=='x');
  assert(!nb_host_ime_spill_info(app,token,meta));
  nb_test_mark(handle,"新",1);
  nb_host_window_sync_ime_model(handle,0,13,0,nullptr,0,0,0,-1,0);
  nb_host_window_sync_ime_model(handle,1,12,99,base,3,3,0,-1,0);
  g_signal_emit_by_name(context,"commit","旧");
  NbDispatchEntry e{};
  assert(!nb_host_peek_dispatch(app,0,&e,1) && !nb_host_window_ime_edit_seq(handle));
}

#include "transfer.h"
#include <X11/Xatom.h>
#include "capture.h"
#include "views.h"
static void input(int64_t app, int64_t win, GtkWindow *top) {
  NbDispatchEntry events[64]{};
  uint32_t words[64];
  int required;
  auto peek = [&](int ms=0) { return nb_host_peek_dispatch(app,ms,events,64); };
  auto take = [&](int i) {
    int len = nb_host_take_event_group(app,events[i].payload_handle,reinterpret_cast<uint8_t *>(words),sizeof(words),&required);
    assert(len>0 && len==required && unsigned(len)==words[0]>>16);
    nb_host_consume_dispatch_entry(app,events[i].channel,events[i].payload_handle);
  };
  auto drain = [&] {
    for (int n=peek(); n; n=peek())
      for (int i=0;i<n;++i) {
        take(i);
        nb_host_ack_barrier(app,events[i].barrier_serial);
      }
  };
  drain();
  nb_host_window_set_frame_demand(win,1);
  auto start = nb_host_now_ns();
  assert(peek(3000)==0 && nb_host_now_ns()-start<2000000000);
  peek(600);
  drain();
  auto count = nb_test_iterations(app);
  start = nb_host_now_ns();
  int got = peek(2000);
  auto elapsed = nb_host_now_ns()-start;
  unsigned iterations = nb_test_iterations(app)-count;
  std::fprintf(stderr,"idle %.2f s, %u GLib iteration(s) including deadline, %d events\n",elapsed/1e9,iterations,got);
  assert(!got && elapsed>=1990000000 && iterations==1);
  assert(nb_test_mismatches(win)==0);
  auto area = gtk_window_get_child(top);
  auto controllers = gtk_widget_observe_controllers(area);
  GObject *zoom=nullptr,*click=nullptr,*motion=nullptr,*keys=nullptr,*wheel=nullptr;
  for (unsigned i=0; i<g_list_model_get_n_items(controllers); ++i) {
    auto c = G_OBJECT(g_list_model_get_item(controllers,i));
    if (GTK_IS_GESTURE_ZOOM(c)) zoom=c;
    if (GTK_IS_GESTURE_CLICK(c)) click=c;
    if (GTK_IS_EVENT_CONTROLLER_MOTION(c)) motion=c;
    if (GTK_IS_EVENT_CONTROLLER_KEY(c)) keys=c;
    if (GTK_IS_EVENT_CONTROLLER_SCROLL(c)) wheel=c;
    g_object_unref(c);
  }
  assert(click && motion && keys && wheel && zoom);
  g_signal_emit_by_name(zoom,"begin",nullptr);
  g_signal_emit_by_name(zoom,"scale-changed",1.5);
  g_signal_emit_by_name(zoom,"scale-changed",3.);
  g_signal_emit_by_name(zoom,"end",nullptr);
  assert(peek()==4);
  for (int i=0;i<4;++i) {
    take(i);
    assert((words[0]&65535)==2 && words[5]==0x8000 && words[4]==(65536u|(i==0?1u:i==3?3u:2u)));
    float factor;
    memcpy(&factor,&words[9],4);
    assert(factor==(i==1 ? 1.5f : i==2 ? 2.f : 1.f));
  }
  puts("LINUX_PINCH_PASS");
  gboolean handled = FALSE;
  g_signal_emit_by_name(click,"pressed",1,12.,13.);
  g_signal_emit_by_name(motion,"motion",15.,17.);
  g_signal_emit_by_name(click,"released",1,16.,18.);
  g_signal_emit_by_name(wheel,"scroll",0.,1.,&handled);
  assert(handled);
  g_signal_emit_by_name(keys,"key-pressed",GDK_KEY_Tab,23,0,&handled);
  g_signal_emit_by_name(keys,"key-pressed",GDK_KEY_A,38,GDK_CONTROL_MASK,&handled);
  g_signal_emit_by_name(keys,"key-released",GDK_KEY_A,38,GDK_CONTROL_MASK);
  assert(peek()==4 && events[0].barrier_serial);
  auto token = events[0].payload_handle;
  assert(nb_host_take_event_group(app,token,reinterpret_cast<uint8_t *>(words),4,&required)==NB_POLL_BUFFER_TOO_SMALL);
  assert(required==32 && peek()==4 && events[0].payload_handle==token);
  uint32_t seq=0;
  for (int i=0;i<3;++i) {
    take(i);
    if (!i) seq=words[4];
    assert((words[0]&65535)==1 && seq && words[4]==seq && words[5]==unsigned(i));
  }
  take(3);
  assert((words[0]&65535)==2 && words[9]!=0);
  auto barrier=events[0].barrier_serial;
  nb_host_ack_barrier(app,barrier-1);
  assert(!peek());
  nb_host_ack_barrier(app,barrier);
  assert(peek()==1 && events[0].barrier_serial>barrier);
  take(0);
  assert(words[4]==NB_VK_TAB);
  nb_host_retire_barrier(app,events[0].barrier_serial);
  assert(peek()==2);
  take(0);
  assert(words[4]==0 && words[5]==NB_MOD_CTRL && words[10]=='a');
  take(1);
  assert(words[5]==(NB_MOD_CTRL | (1u<<16)));
  g_signal_emit_by_name(keys,"key-pressed",GDK_KEY_F13,191,0,&handled);
  g_signal_emit_by_name(keys,"key-released",GDK_KEY_F13,191,0);
  assert(handled && peek()==2);
  for (unsigned i=0;i<2;i++) {
    take(i);
    assert((words[0]&65535)==3 && words[4]==105 && words[5]==i<<16 && words[7]==0);
  }
  g_object_unref(controllers);
  auto cursor=[&] {
    auto c=gtk_widget_get_cursor(area);
    return std::string(c ? gdk_cursor_get_name(c) : "");
  };
  assert(cursor()!="none");
  ime(app,win,keys);
  nb_host_window_set_cursor(win,1);
  g_signal_emit_by_name(motion,"motion",16.,18.);
  assert(cursor()=="none");
  g_signal_emit_by_name(motion,"motion",17.,18.);
  assert(cursor()=="text");
  drain();
  transfers(app,win,keys);
  auto display=gdk_display_get_default();
  if (GDK_IS_X11_DISPLAY(display)) {
    auto x=gdk_x11_display_get_xdisplay(display);
    auto xid=gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top)));
    XSetInputFocus(x,xid,RevertToParent,CurrentTime);
    XFlush(x);
    until([&] { return gtk_window_is_active(top); });
    drain();
    double args[14]={13,1};
    auto lock=[&] { return nb_host_window_op(app,nb_host_window_id(win),23,args,nullptr,0); };
    assert(lock() && !lock());
    assert(peek()>=1);
    take(0);
    assert(words[4]==13 && words[5]==0x80000000);
    drain();
    args[0]=14;
    args[1]=0;
    assert(lock());
    XTestFakeRelativeMotionEvent(x,16,8,0);
    XFlush(x);
    bool moved=false;
    until([&] {
      if (moved) return true;
      for (int n=peek(),i=0;i<n;i++) {
        take(i);
        if (words[4]==13 && words[5]==0x80000001 && words[6]) { moved=true; return true; }
      }
      return false;
    });
    args[0]=13;
    assert(lock());
    args[1]=1;
    assert(lock());
    XSetInputFocus(x,PointerRoot,RevertToParent,CurrentTime);
    XFlush(x);
    until([&]{return !gtk_window_is_active(top);});
    assert(!lock());
    XSetInputFocus(x,xid,RevertToParent,CurrentTime);
    XFlush(x);
    until([&]{return gtk_window_is_active(top);});
    assert(lock());
    args[1]=0;
    assert(lock());
    drain();
    puts("LINUX_X11_CAPTURE_PASS");
    // The lock test above owns relative motion until it has restored the pointer.
    XWarpPointer(x,None,xid,0,0,0,0,30,30);
    for (unsigned b : {8,9}) {
      XTestFakeButtonEvent(x,b,True,0);
      XTestFakeButtonEvent(x,b,False,0);
      XFlush(x);
      unsigned received=0;
      until([&] {
        for (int n=peek(),i=0;i<n;i++) {
          take(i);
          if ((words[0]&65535)==1 && (words[5]&255)!=1) {
            assert(((words[5]>>8)&255)==b-5 && (words[5]&255)==received*2);
            ++received;
          }
          nb_host_ack_barrier(app,events[i].barrier_serial);
        }
        return received==2;
      });
    }
    drain();
    puts("LINUX_X11_NAVIGATION_PASS");
  }
  auto other=nb_host_window_create_ex(app,0,0,nb_host_window_id(win),nullptr,0,320,200);
  assert(other && nb_host_window_id(other)>nb_host_window_id(win));
  gtk_window_close(top);
  assert(peek()>=1 && events[0].window_id==nb_host_window_id(win));
  take(0);
  assert((words[0]&65535)==4 && words[4]==1 && gtk_widget_get_visible(GTK_WIDGET(top)));
  nb_host_window_destroy(other);
}

extern "C" void nb_host_window_set_drag_rects(int64_t,uint32_t,const float *,int);
extern "C" void nb_win_set_controls(int64_t,uint32_t,const float *,int);
extern "C" void nb_win_set_resize_regions(int64_t,uint32_t,const float *,int);

static void captionClicks() {
  auto app=nb_host_app_create();
  auto window=nb_host_window_create(app,nullptr,0,400,250);
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
  nb_host_window_set_unified_titlebar(window,1);
  double fit[14]={420,260};
  assert(nb_host_window_op(app,nb_host_window_id(window),17,fit,nullptr,0));
  nb_host_window_show(window);
  until([&]{ return gtk_window_is_active(top) && gtk_widget_get_width(GTK_WIDGET(top))>0; });
  int px[2];
  float scale;
  until([&]{ return nb_host_window_get_metrics(window,px,&scale) && px[0]==840 && px[1]==520; });
  auto wait=[] {
    auto end=g_get_monotonic_time()+400000;
    until([&]{return g_get_monotonic_time()>end;});
  };
  auto drag=[&](bool resizable) {
    int x,y;
    Window other;
    XTranslateCoordinates(d,gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top))),
                          DefaultRootWindow(d),0,0,&x,&y,&other);
    nb_host_window_get_metrics(window,px,&scale);
    float side[]={px[0]/scale-6,0,6,px[1]/scale,11};
    gtk_window_set_resizable(top,resizable);
    nb_win_set_resize_regions(window,nb_host_window_metrics_gen(window),side,1);
    int right=x+px[0]-4;
    XTestFakeMotionEvent(d,-1,right,y+200,0);
    XTestFakeButtonEvent(d,1,True,25);
    XFlush(d);
    wait();
    for (int i=1;i<=5;++i) XTestFakeMotionEvent(d,-1,right+12*i,y+200,20);
    XTestFakeButtonEvent(d,1,False,25);
    XFlush(d);
    wait();
    nb_host_window_get_metrics(window,px,&scale);
    fprintf(stderr,"edge resizable %d width %d height %d\n",resizable,px[0],px[1]);
  };
  drag(true);
  assert(px[0]>=880 && px[0]<=920 && px[1]==520);
  int was=px[0];
  drag(false);
  assert(px[0]==was && px[1]==520);
  gtk_window_set_resizable(top,TRUE);
  nb_win_set_resize_regions(window,nb_host_window_metrics_gen(window),nullptr,0);
  auto settings=gtk_settings_get_default();
  g_object_set(settings,"gtk-titlebar-double-click","toggle-maximize",
    "gtk-titlebar-middle-click","toggle-maximize","gtk-titlebar-right-click","toggle-maximize",nullptr);
  auto click=[&](int button,bool control,bool maximize) {
    int x,y;
    Window other;
    XTranslateCoordinates(d,gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top))),
                           DefaultRootWindow(d),0,0,&x,&y,&other);
    float bar[]={120,0,110,40,1};
    auto gen=nb_host_window_metrics_gen(window);
    nb_host_window_set_drag_rects(window,gen,bar,1);
    nb_win_set_controls(window,gen,bar,control);
    XTestFakeMotionEvent(d,-1,x+320,y+36,0);
    for (int i=0;i<(button==1 ? 2 : 1);++i) {
      XTestFakeButtonEvent(d,button,True,25);
      XTestFakeButtonEvent(d,button,False,25);
    }
    XFlush(d);
    wait();
    fprintf(stderr,"click %d control %d maximized %d\n",button,control,gtk_window_is_maximized(top));
    assert(gtk_window_is_maximized(top)==maximize);
  };
  click(2,true,false);
  click(1,false,true);
  click(2,false,false);
  click(3,false,true);
  nb_host_window_destroy(window);
  g_object_unref(top);
  nb_host_app_destroy(app);
  puts("LINUX_TITLEBAR_GESTURES_PASS");
}

// Run under a nested compositor with two tiled windows and a seat.
static void peerDrag(int64_t app) {
  setbuf(stdout,nullptr);
  auto a=nb_host_window_create(app,reinterpret_cast<const uint8_t *>("first"),5,640,400);
  nb_host_window_show(a);
  int px[2];
  float scale;
  until([&]{return nb_host_window_get_metrics(a,px,&scale) && px[0]>400;});
  auto b=nb_host_window_create(app,reinterpret_cast<const uint8_t *>("second"),6,640,400);
  nb_host_window_show(b);
  until([&]{return nb_host_window_get_metrics(b,px,&scale) && px[0]>400;});
  puts("READY");
  bool pressed=false, outside=false;
  until([&]{
    NbDispatchEntry events[32];
    int n=nb_host_peek_dispatch(app,0,events,32);
    for(int i=0;i<n;++i) {
      uint32_t words[64]{};
      auto e=events[i];
      int len=nb_host_take_event_group(app,e.payload_handle,reinterpret_cast<uint8_t *>(words),sizeof words,nullptr);
      nb_host_consume_dispatch_entry(app,e.channel,e.payload_handle);
      nb_host_ack_barrier(app,e.barrier_serial);
      if (len>0 && (words[0]&65535)==1 && !words[5]) {
        if (e.window_id==nb_host_window_id(b)) std::swap(a,b);
        pressed=true;
      }
      if (pressed && len>0 && (words[0]&65535)==1 && words[5]==1 && e.window_id==nb_host_window_id(a)) {
        float x;
        std::memcpy(&x,&words[6],sizeof x);
        if (x>=640) outside=true;
      }
    }
    return outside;
  });
  uint32_t target=0;
  float point[2]{};
  assert(nb_host_peer_point(a,1,0,0,&target,point)==2);
  puts("DRAG");
  int status=0;
  bool over=false;
  until([&]{
    if (status) return true;
    status=nb_host_peer_point(a,2,0,0,&target,point);
    if (!status && target==nb_host_window_id(b)) over=true;
    return status!=0;
  });
  printf("peer %u, status %d, hover %d, point %.0f %.0f\n",target,status,over,point[0],point[1]);
  assert(over);
  if (g_getenv("NB_PEER_CANCEL")) assert(status==-1);
  else assert(status==1 && target==nb_host_window_id(b) && point[0]>0 && point[1]>0);
  nb_host_window_destroy(b);
  nb_host_window_destroy(a);
  puts("PEER_DROP_OK");
}

int main(int argc,char **argv) {
  if (argc==2 && !strcmp(argv[1],"--caption")) { captionClicks(); return 0; }
  if (argc==2 && !strcmp(argv[1],"--views")) {
    auto app=nb_host_app_create();
    views(app);
    nb_host_app_destroy(app);
    return 0;
  }
  if (argc>=2) {
    gtk_init();
    if (argc==3) gdk_clipboard_set_text(gdk_display_get_clipboard(gdk_display_get_default()),argv[2]);
    else if (!std::strcmp(argv[1],"--image")) {
      auto pixels=gdk_pixbuf_new(GDK_COLORSPACE_RGB,TRUE,8,1200,1200);
      auto bytes=gdk_pixbuf_get_pixels(pixels);
      auto random=g_rand_new_with_seed(42);
      for (int i=0;i<1200*1200*4;++i) bytes[i]=g_rand_int(random);
      g_rand_free(random);
      char *png=nullptr;
      size_t size=0;
      assert(gdk_pixbuf_save_to_buffer(pixels,&png,&size,"png",nullptr,"compression","0",nullptr));
      assert(size>5000000);
      assert(nb_host_transfer(0,0,reinterpret_cast<uint8_t *>(png),size,nullptr,0,nullptr,0)==1);
      g_object_unref(pixels);
      g_free(png);
    } else rich();
    gdk_display_sync(gdk_display_get_default());
    puts("ready");
    std::fflush(stdout);
    while (true) g_main_context_iteration(nullptr,TRUE);
  }
  auto app = nb_host_app_create();
  if (g_getenv("NB_DRAG_PEERS")) {
    peerDrag(app);
    nb_host_app_destroy(app);
    return 0;
  }
  uint32_t iconEpoch=0;
  auto themed=nb_linux_icon(app,"xmark",24,&iconEpoch);
  assert(themed && nb_host_app_icon_count(app)==1);
  nb_host_release_icon(app,themed,iconEpoch);
  assert(!nb_host_app_icon_count(app) && !nb_linux_icon(app,"nb-missing-symbolic",24,&iconEpoch));
  puts("LINUX_ICON_PASS");
  assert(app);
  assert(!nb_host_window_create_ex(app,NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING,0,0,nullptr,0,320,200));
  auto window = nb_host_window_create(app,nullptr,0,320,200);
  assert(window && nb_host_window_resource_domain(window)==app);
  assert(nb_host_shell_caps(app)&NB_SHELLCAP_NBAX_V7);
  assert(!nb_host_window_ax_is_active(window));
  uint8_t packet[NB_TEST_AX_SIZE];
  nb_test_ax_packet(packet,1,0);
  assert(nb_host_window_publish_ax_snapshot(window,packet,sizeof(packet)));
  for (int fault=1;fault<=NB_TEST_AX_BAD;++fault) {
    nb_test_ax_packet(packet,2,fault);
    assert(!nb_host_window_publish_ax_snapshot(window,packet,sizeof(packet)));
  }
  nb_test_ax_packet(packet,2,0);
  assert(nb_host_window_publish_ax_snapshot(window,packet,sizeof(packet)));
  assert(!nb_host_window_publish_ax_snapshot(window,packet,sizeof(packet)));
  auto id = nb_host_window_id(window);
  double v[14]{};
  assert(id && nb_host_window_op(app,0,0,v,nullptr,0) && v[2]>0 && v[9]>=1);
  assert(bool(nb_host_window_op(app,id,11,v,nullptr,0))==GDK_IS_X11_DISPLAY(gdk_display_get_default()));
  uint16_t name[] = {'T','e','s','t'};
  assert(nb_host_window_op(app,id,2,v,name,4));
  v[0] = 1;
  assert(nb_host_window_op(app,id,3,v,nullptr,0));
  auto top = GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  assert(top && !std::strcmp(gtk_window_get_title(top),"Test *"));
  bool x11=GDK_IS_X11_DISPLAY(gdk_display_get_default());
  assert(bool(nb_host_window_op(app,id,31,v,nullptr,0))==x11);
  nb_host_window_show(window);
  int px[2];
  float scale;
  until([&] {
    return gtk_widget_get_mapped(GTK_WIDGET(top)) && gtk_widget_get_width(GTK_WIDGET(top))>0 &&
           nb_host_window_get_metrics(window,px,&scale) && scale>=1;
  });
  std::printf("%s scale=%g width=%d height=%d\n",g_getenv("GDK_BACKEND"),scale,px[0],px[1]);
  assert(bool(nb_host_window_op(app,id,30,v,nullptr,0))==x11);
  if (x11) assert(v[0]>=0);
  auto seat=gdk_display_get_default_seat(gdk_display_get_default());
  auto keyboard=seat ? gdk_seat_get_keyboard(seat) : nullptr;
  assert(bool(nb_host_window_op(app,0,32,v,nullptr,0))==bool(keyboard));
  if (keyboard) assert(v[0]==gdk_device_get_caps_lock_state(keyboard));
  assert(px[0] == 320*scale && px[1] == 200*scale);
  if (g_getenv("GDK_SCALE")) assert(scale == std::atoi(g_getenv("GDK_SCALE")));
  struct { NbFrameHeader h; NbCmdWire c; NbQuad q; } frame{};
  auto &h = frame.h;
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = h.cmd_count = h.quad_count = 1;
  h.scale_factor = scale;
  h.viewport_w_px = px[0];
  h.viewport_h_px = px[1];
  h.clear_rgba = 0xffff0000;
  h.cmd_offset = sizeof(h);
  h.quad_offset = sizeof(h)+sizeof(frame.c);
  h.total_bytes = sizeof(frame);
  frame.c.tag = NB_CMD_DRAW_QUAD_RANGE;
  frame.c.w2 = 1;
  frame.q.w = px[0];
  frame.q.h = px[1]/2;
  frame.q.fill_rgba = 0xff0080ff;
  auto submit = [&] { return nb_host_window_submit(window,reinterpret_cast<uint8_t *>(&frame),sizeof(frame)); };
  assert(submit()==NB_SUBMIT_ACCEPTED);
  until([&]{ return nb_test_presented(window,0)!=0; });
  std::printf("top %08x bottom %08x\n",nb_test_presented(window,0),nb_test_presented(window,1));
  assert(nb_test_presented(window,0)==frame.q.fill_rgba && nb_test_presented(window,1)==h.clear_rgba);
  const char code[]="float4 shade(SHADE_INPUTS float x,float y) { return float4(x,y,0.,1.); }";
  auto fx=nb_host_effect_open(app,reinterpret_cast<const uint8_t *>(code),sizeof(code)-1);
  assert(fx);
  until([&] { return nb_host_effect_state(app,fx,nullptr,0)!=0; });
  assert(nb_host_effect_state(app,fx,nullptr,0)==1);
  nb_host_effect_close(app,fx);
  auto gen = nb_host_window_metrics_gen(window);
  double fit[14]={0,280};
  assert(!nb_host_window_op(app,id,17,fit,nullptr,0));
  fit[0]=419.5;
  assert(nb_host_window_op(app,id,17,fit,nullptr,0));
  until([&]{ return nb_host_window_metrics_gen(window)>gen; });
  assert(submit()==NB_SUBMIT_NEED_FULL);
  assert(nb_host_window_get_metrics(window,px,&scale) && px[0]==420*scale && px[1]==280*scale);
  h.viewport_w_px=px[0];
  h.viewport_h_px=px[1];
  frame.q.fill_rgba=0xff00ff00;
  assert(submit()==NB_SUBMIT_ACCEPTED);
  until([&]{ return nb_test_presented(window,0)==frame.q.fill_rgba; });
  if (g_getenv("NB_WAYLAND_CAPTURE")) {
    waylandCapture(app,window,top);
    nb_host_app_destroy(app);
    g_object_unref(top);
    return 0;
  }
  if (!x11) {
    auto m=nb_machine_start(app);
    assert(m && nb_machine_bind(m,1,(NB_VK_F8<<8)|32)==-ENOTSUP);
    nb_machine_stop(m);
  }
  auto focus=gtk_window_get_focus(top);
  double options[14]={100,80,800,600,1.5};
  auto op=[&](int k){ return nb_host_window_op(app,id,k,options,nullptr,0); };
  assert(bool(op(6))==x11);
  if (x11) {
    XSizeHints hints;
    long mask;
    assert(XGetWMNormalHints(gdk_x11_display_get_xdisplay(gdk_display_get_default()),
           gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top))),&hints,&mask));
    assert((hints.flags&PAspect) && (hints.flags&PMaxSize) && hints.max_width==800*scale);
    assert(op(1) && options[6]==800 && options[8]==1.5);
    std::fill(options,options+14,0.);
    assert(op(6));
  }
  options[0]=1;
  assert(!op(22));
  if (x11) {
    auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto key=XInternAtom(d,"_KDE_NET_WM_BLUR_BEHIND_REGION",False);
    XChangeProperty(d,DefaultRootWindow(d),XInternAtom(d,"_NET_SUPPORTED",False),XA_ATOM,32,
                    PropModeReplace,reinterpret_cast<unsigned char *>(&key),1);
    options[3]=0xffffffff;
    assert(op(22) && submit()==NB_SUBMIT_ACCEPTED);
    until([&]{return (nb_test_presented(window,1)>>24)==31;});
    options[0]=0;
    assert(op(22) && submit()==NB_SUBMIT_ACCEPTED);
    until([&]{return nb_test_presented(window,1)==h.clear_rgba;});
  }
  float screen[8]{};
  nb_popup_screen(window,0,0,screen);
  assert(screen[2]>0 && screen[3]>0 && screen[7]==scale);
  if (x11) {
    auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto surface=gtk_native_get_surface(GTK_NATIVE(top));
    int x,y;
    Window other;
    XTranslateCoordinates(d,gdk_x11_surface_get_xid(surface),DefaultRootWindow(d),0,0,&x,&y,&other);
    graphene_rect_t rect;
    double dx,dy;
    gtk_native_get_surface_transform(GTK_NATIVE(top),&dx,&dy);
    assert(gtk_widget_compute_bounds(gtk_window_get_child(top),GTK_WIDGET(top),&rect));
    assert(screen[5]==x+lround((rect.origin.x-dx)*scale) && screen[6]==y+lround((rect.origin.y-dy)*scale));
  }
  auto panel=frame;
  panel.h.viewport_w_px=120*scale;
  panel.h.viewport_h_px=60*scale;
  panel.h.clear_rgba=0xff6f3720;
  panel.q.w=panel.h.viewport_w_px;
  panel.q.h=panel.h.viewport_h_px/2;
  panel.q.fill_rgba=0xffe7c143;
  auto stage=[&](int i,int passive=0) {
    return nb_popup_stage_plane(window,i,32,48,screen[5],screen[6],passive,
        reinterpret_cast<uint8_t *>(&panel),sizeof(panel),nullptr,0);
  };
  assert(!stage(1) && stage(0));
  auto pop=gtk_widget_get_first_child(gtk_window_get_child(top));
  assert(GTK_IS_POPOVER(pop) && !gtk_widget_get_mapped(pop));
  nb_popup_finish(window,1);
  until([&]{ return nb_test_plane(window)==panel.q.fill_rgba; });
  assert(gtk_widget_get_mapped(pop) && gtk_window_get_focus(top)==focus);
  auto child=gtk_popover_get_child(GTK_POPOVER(pop));
  assert(gtk_widget_get_width(child)==120);
  auto controllers=gtk_widget_observe_controllers(child);
  for (unsigned i=0;i<g_list_model_get_n_items(controllers);++i) {
    auto c=g_list_model_get_item(controllers,i);
    if (GTK_IS_EVENT_CONTROLLER_MOTION(c)) g_signal_emit_by_name(c,"motion",7.,9.);
    g_object_unref(c);
  }
  g_object_unref(controllers);
  assert(nb_test_position(window,39,57));
  if (x11 && g_getenv("NB_POPUP_PNG")) {
    snapshot(GTK_NATIVE(pop),g_getenv("NB_POPUP_PNG"));
  }
  assert(stage(0,1));
  nb_popup_finish(window,1);
  panel.h.magic=0;
  assert(!stage(0));
  nb_popup_finish(window,0);
  assert(!gtk_widget_get_first_child(gtk_window_get_child(top)));
  options[0]=1;
  assert(op(13) && submit()==NB_SUBMIT_ACCEPTED);
  until([&]{ return nb_test_presented(window,1)==0; });
  options[0]=0;
  assert(op(13) && submit()==NB_SUBMIT_ACCEPTED);
  until([&]{ return nb_test_presented(window,1)==h.clear_rgba; });
  options[0]=27;
  assert(op(14));
  puts("LINUX_PLANES_PASS");
  input(app,window,top);
  dragFiles(app,window,top);
  auto settings=gtk_settings_get_default();
  g_object_set(settings,"gtk-decoration-layout","close:",nullptr);
  nb_host_window_set_unified_titlebar(window,1);
  float insets[3]{};
  until([&] { nb_linux_caption(app,id,insets); return insets[0]>0 && insets[1]>0 && !insets[2]; });
  float button=insets[1];
  g_object_set(settings,"gtk-decoration-layout",":minimize,maximize,close",nullptr);
  until([&] { nb_linux_caption(app,id,insets); return !insets[1] && insets[2]>button; });
  nb_host_window_set_unified_titlebar(window,0);
  nb_linux_caption(app,id,insets);
  assert(!insets[0] && !insets[1] && !insets[2]);
  puts("LINUX_CAPTION_PASS");
  g_object_unref(top);
  nb_host_window_destroy(window);
  nb_host_app_destroy(app);
  puts("LINUX_WINDOW_PASS");
}
