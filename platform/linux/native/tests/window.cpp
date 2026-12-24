#include "../nb_linux.h"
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

int main() {
  auto app = nb_host_app_create();
  assert(app);
  assert(!nb_host_window_create_ex(app,NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING,0,0,nullptr,0,320,200));
  auto window = nb_host_window_create(app,nullptr,0,320,200);
  assert(window && nb_host_window_resource_domain(window)==app);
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
  g_object_unref(top);
  nb_host_window_destroy(window);
  nb_host_app_destroy(app);
  puts("LINUX_WINDOW_PASS");
}
