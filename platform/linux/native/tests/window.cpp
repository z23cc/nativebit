#include "../nb_linux.h"
#include "../../../common/nb_ax_test_packet.h"
#include <gtk/gtk.h>
#include <cassert>
#include <cstring>
#include <cstdio>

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
  GObject *click=nullptr,*motion=nullptr,*keys=nullptr,*wheel=nullptr;
  for (unsigned i=0; i<g_list_model_get_n_items(controllers); ++i) {
    auto c = G_OBJECT(g_list_model_get_item(controllers,i));
    if (GTK_IS_GESTURE_CLICK(c)) click=c;
    if (GTK_IS_EVENT_CONTROLLER_MOTION(c)) motion=c;
    if (GTK_IS_EVENT_CONTROLLER_KEY(c)) keys=c;
    if (GTK_IS_EVENT_CONTROLLER_SCROLL(c)) wheel=c;
    g_object_unref(c);
  }
  assert(click && motion && keys && wheel);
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
  g_object_unref(controllers);
  auto other=nb_host_window_create_ex(app,0,0,nb_host_window_id(win),nullptr,0,320,200);
  assert(other && nb_host_window_id(other)>nb_host_window_id(win));
  gtk_window_close(top);
  assert(peek()>=1 && events[0].window_id==nb_host_window_id(win));
  take(0);
  assert((words[0]&65535)==4 && words[4]==1 && gtk_widget_get_visible(GTK_WIDGET(top)));
  nb_host_window_destroy(other);
}

int main() {
  auto app = nb_host_app_create();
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
  assert(!nb_host_window_op(app,id,11,v,nullptr,0));
  uint16_t name[] = {'T','e','s','t'};
  assert(nb_host_window_op(app,id,2,v,name,4));
  v[0] = 1;
  assert(nb_host_window_op(app,id,3,v,nullptr,0));
  auto top = GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  assert(top && !std::strcmp(gtk_window_get_title(top),"Test *"));
  nb_host_window_show(window);
  int px[2];
  float scale;
  until([&] {
    return gtk_widget_get_mapped(GTK_WIDGET(top)) && gtk_widget_get_width(GTK_WIDGET(top))>0 &&
           nb_host_window_get_metrics(window,px,&scale) && scale>=1;
  });
  std::printf("%s scale=%g width=%d height=%d\n",g_getenv("GDK_BACKEND"),scale,px[0],px[1]);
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
  auto gen = nb_host_window_metrics_gen(window);
  gtk_window_set_default_size(top,420,280);
  until([&]{ return nb_host_window_metrics_gen(window)>gen; });
  assert(submit()==NB_SUBMIT_NEED_FULL);
  assert(nb_host_window_get_metrics(window,px,&scale));
  h.viewport_w_px=px[0];
  h.viewport_h_px=px[1];
  frame.q.fill_rgba=0xff00ff00;
  assert(submit()==NB_SUBMIT_ACCEPTED);
  until([&]{ return nb_test_presented(window,0)==frame.q.fill_rgba; });
  input(app,window,top);
  g_object_unref(top);
  nb_host_window_destroy(window);
  nb_host_app_destroy(app);
  puts("LINUX_WINDOW_PASS");
}
