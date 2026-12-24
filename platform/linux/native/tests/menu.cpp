#include <utility>
#include "../nb_linux.h"
#include <gtk/gtk.h>
#include <gdk/x11/gdkx.h>
#include <cassert>
#include <cstring>

// Keep the owner in a different process, as with a copy in another app.
extern "C" int nb_test_offer(int which) {
  static GSubprocess *child;
  static int64_t app,win;
  if (g_strcmp0(g_getenv("GDK_BACKEND"),"x11")) return 0;
  if (!app) {
    app=nb_host_app_create();
    win=nb_host_window_create(app,nullptr,0,320,200);
    nb_host_window_show(win);
    auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
    auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto s=gtk_native_get_surface(GTK_NATIVE(top));
    XSetInputFocus(d,gdk_x11_surface_get_xid(s),RevertToParent,CurrentTime);
    g_object_unref(top);
  }
  if (child) {
    g_subprocess_force_exit(child);
    g_subprocess_wait(child,nullptr,nullptr);
    g_clear_object(&child);
  }
  if (!which) {
    nb_host_window_destroy(win);
    nb_host_app_destroy(app);
    return 1;
  }
  child=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,g_getenv("NB_CLIP_OWNER"),"--text",
                         which==1 ? "first" : "second",nullptr);
  assert(child);
  auto end=g_get_monotonic_time()+5000000;
  while (nb_host_clipboard_get_utf16(nullptr,0)!=which+4) {
    g_main_context_iteration(nullptr,FALSE);
    g_usleep(1000);
    assert(g_get_monotonic_time()<end);
  }
  return 1;
}

#include "../../../common/nb_services.h"

static gint64 sent;
extern "C" void nb_test_worker(int64_t q,int ticket) {
  nb_services_hold(q);
  auto payload=new std::pair<int64_t,int>(q,ticket);
  g_thread_unref(g_thread_new("test-worker",[](void *p) -> void * {
    auto job=static_cast<std::pair<int64_t,int> *>(p);
    // Longer than a slow start: only an idle poll shows whether the reply wakes it.
    g_usleep(2000000);
    sent=g_get_monotonic_time();
    nb_services_done(job->first,job->second,42);
    delete job;
    return nullptr;
  },payload));
}

extern "C" int nb_test_elapsed() { return int(g_get_monotonic_time()-sent); }
