#include "../nb_linux.h"
#include <gtk/gtk.h>
#include <cassert>
#include <cstdio>
#include <string>

uint32_t nb_test_presented(int64_t,int);
unsigned nb_test_mismatches(int64_t);
template<class F> void wait_for(F condition) {
  auto until=g_get_monotonic_time()+9000000;
  while (!condition()) {
    assert(g_get_monotonic_time()<until);
    g_main_context_iteration(nullptr,FALSE);
    g_usleep(1000);
  }
}

extern "C" int nb_host_clipboard_write_system_utf16(const uint16_t *,int);
extern "C" int64_t nb_win_window_create_standard(int64_t,const uint8_t *,int,int,int);

int main(int argc,char **argv) {
  assert(argc==2);
  setbuf(stdout,nullptr);
  std::string mode=argv[1];
  auto app=nb_host_app_create();
  auto window=nb_win_window_create_standard(app,(const uint8_t *)argv[1],mode.size(),321,203);
  assert(window);
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  assert(gtk_window_get_decorated(top) && mode==gtk_window_get_title(top));
  gtk_window_set_decorated(top,false);
  if (mode=="receiver") {
    auto target=gtk_drop_target_new(GDK_TYPE_FILE_LIST,GDK_ACTION_COPY);
    g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTarget *,const GValue *v,double,double,void *)->gboolean {
      auto files=gdk_file_list_get_files(static_cast<GdkFileList *>(g_value_get_boxed(v)));
      g_autofree char *bytes=nullptr;
      assert(files && !files->next && g_file_load_contents(G_FILE(files->data),nullptr,&bytes,nullptr,nullptr,nullptr));
      assert(!strcmp(bytes,"dragged"));
      puts("DROP_OK");
      return TRUE;
    }),nullptr);
    gtk_widget_add_controller(GTK_WIDGET(top),GTK_EVENT_CONTROLLER(target));
  }
  nb_host_window_show(window);
  int px[2];
  float scale;
  wait_for([&] { return gtk_widget_get_mapped(GTK_WIDGET(top)) && gtk_widget_get_width(GTK_WIDGET(top))>0 &&
    nb_host_window_get_metrics(window,px,&scale) && (mode!="fraction" || gdk_surface_get_scale(gtk_native_get_surface(GTK_NATIVE(top)))==atof(g_getenv("SCALE"))); });
  if (mode=="fraction") {
    assert(px[0]==321*scale && px[1]==203*scale);
    printf("display %s render %.2f GTK %dx%d target %dx%d\n",g_getenv("SCALE"),scale,gtk_widget_get_width(GTK_WIDGET(top)),gtk_widget_get_height(GTK_WIDGET(top)),px[0],px[1]);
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
    wait_for([&]{ return nb_test_presented(window,0)!=0; });
    std::printf("top %08x bottom %08x\n",nb_test_presented(window,0),nb_test_presented(window,1));
    assert(nb_test_presented(window,0)==frame.q.fill_rgba && nb_test_presented(window,1)==h.clear_rgba);
    assert(!nb_test_mismatches(window));
    puts("SCALE_OK");
  } else if (mode=="receiver") {
    puts("READY");
    uint16_t text[20]{};
    wait_for([&]{return nb_host_clipboard_get_utf16(text,20)==5 && !memcmp(text,u"copy中",10);});
    // A foreign offer supersedes the previous Wayland input serial. Copy
    // from a new key event, as the app does when its user presses Ctrl+C.
    text[0]='C';
    assert(!nb_host_clipboard_write_system_utf16(text,5));
    bool copy=false;
    auto key=gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(key,GTK_PHASE_CAPTURE);
    g_signal_connect(key,"key-pressed",G_CALLBACK(+[](GtkEventControllerKey *,guint k,guint,
            GdkModifierType,void *p)->gboolean {
      if (k==GDK_KEY_F2) *static_cast<bool *>(p)=true;
      return FALSE;
    }),&copy);
    gtk_widget_add_controller(GTK_WIDGET(top),key);
    puts("CLIP_READ");
    wait_for([&]{return copy;});
    gtk_widget_remove_controller(GTK_WIDGET(top),key);
    assert(nb_host_clipboard_write_system_utf16(text,5));
    gdk_display_sync(gdk_display_get_default());
    puts("CLIP_OK");
    while (true) g_main_context_iteration(nullptr,TRUE);
  } else {
    puts("READY");
    wait_for([&]{
      NbDispatchEntry events[32];
      int n=nb_host_peek_dispatch(app,0,events,32);
      for (int i=0;i<n;++i) {
        uint32_t words[64];
        int len=nb_host_take_event_group(app,events[i].payload_handle,(uint8_t *)words,sizeof words,nullptr);
        nb_host_consume_dispatch_entry(app,events[i].channel,events[i].payload_handle);
        nb_host_ack_barrier(app,events[i].barrier_serial);
        if (len>0 && (words[0]&65535)==1 && !words[5]) return true;
      }
      return false;
    });
    auto path=g_utf8_to_utf16(g_getenv("DRAG_FILE"),-1,nullptr,nullptr,nullptr);
    int len=0;
    while(path[len]) ++len;
    assert(nb_host_transfer(window,1,nullptr,0,path,len,nullptr,0)==1);
    g_free(path);
    puts("DRAG");
    int result=0;
    wait_for([&]{result=nb_host_transfer(window,-1,nullptr,0,nullptr,0,nullptr,0);return result!=0;});
    assert(result==1);
    puts("COPY_OK");
  }
  nb_host_app_destroy(app);
}
