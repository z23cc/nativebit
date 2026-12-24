#include "../nb_linux.h"
#include <gtk/gtk.h>
#include <atspi/atspi.h>
#include <gdk/x11/gdkx.h>
#include <cassert>
#include <cstdio>
#include <cstring>

static AtspiAccessible *find(AtspiAccessible *obj,const char *target,int depth=0) {
  auto name=atspi_accessible_get_name(obj,nullptr);
  bool found=name && !std::strcmp(name,target);
  g_free(name);
  if (found) return static_cast<AtspiAccessible *>(g_object_ref(obj));
  if (depth>10) return nullptr;
  int n=atspi_accessible_get_child_count(obj,nullptr);
  for (int i=0;i<n;++i) {
    auto child=atspi_accessible_get_child_at_index(obj,i,nullptr);
    if (!child) continue;
    auto result=find(child,target,depth+1);
    g_object_unref(child);
    if (result) return result;
  }
  return nullptr;
}

static void client() {
  assert(!atspi_init());
  auto desk=atspi_get_desktop(0);
  AtspiAccessible *button=nullptr;
  for (int i=0;!button && i<150;++i) {
    while (g_main_context_iteration(nullptr,FALSE)) {}
    button=find(desk,"Save");
    if (!button) g_usleep(30000);
  }
  assert(button && atspi_accessible_get_role(button,nullptr)==ATSPI_ROLE_PUSH_BUTTON);
  auto parent=atspi_accessible_get_parent(button,nullptr);
  auto name=atspi_accessible_get_name(parent,nullptr);
  assert(name && !std::strcmp(name,"Editor"));
  g_free(name);
  auto states=atspi_accessible_get_state_set(button);
  assert(atspi_state_set_contains(states,ATSPI_STATE_FOCUSED));
  auto action=atspi_accessible_get_action_iface(button);
  assert(action && atspi_action_get_n_actions(action,nullptr)>0);
  assert(atspi_action_do_action(action,0,nullptr));
  puts("LINUX_ATSPI_CLIENT_PASS");
}

struct Packet {
  NbAxHeader h{};
  NbAxNodeRecord nodes[2]{};
  char16_t text[11]=u"EditorSave";
  Packet() {
    h={NB_AX_MAGIC,NB_AX_VERSION_V7,32,1,1,2,32+72*2,32+72*2+20,1};
    auto &root=nodes[0];
    root.packed_id=97;
    root.parent_idx=-1;
    root.role=1;
    root.flags=NB_AX_NODE_FLAG_ENABLED;
    root.w=240;
    root.h=120;
    root.label_cu=6;
    auto &button=nodes[1];
    button.packed_id=98;
    button.role=2;
    button.flags=NB_AX_NODE_FLAG_ENABLED|NB_AX_NODE_FLAG_PRESS|NB_AX_NODE_FLAG_FOCUSED;
    button.label_off=12;
    button.label_cu=4;
    button.w=120;
    button.h=32;
  }
};

int main(int argc,char **) {
  if (argc>1) { client(); return 0; }
  g_set_prgname("NativeBitAX");
  auto app=nb_host_app_create();
  auto win=nb_host_window_create(app,nullptr,0,320,200);
  assert(win && !nb_host_window_ax_is_active(win));
  auto enable=[&](bool value) {
    auto bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
    auto reply=g_dbus_connection_call_sync(bus,"org.a11y.Bus","/org/a11y/bus",
      "org.freedesktop.DBus.Properties","Set",g_variant_new("(ssv)","org.a11y.Status","IsEnabled",
      g_variant_new_boolean(value)),nullptr,G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
    assert(reply);
    g_variant_unref(reply);
    g_object_unref(bus);
    auto deadline=g_get_monotonic_time()+3000000;
    while (nb_host_window_ax_is_active(win)!=value) {
      g_main_context_iteration(nullptr,FALSE);
      assert(g_get_monotonic_time()<deadline);
      g_usleep(1000);
    }
  };
  enable(true);
  nb_host_window_show(win);
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  auto display=gdk_x11_display_get_xdisplay(gdk_display_get_default());
  auto surface=gtk_native_get_surface(GTK_NATIVE(top));
  XSetInputFocus(display,gdk_x11_surface_get_xid(surface),RevertToParent,CurrentTime);
  auto publish=[&](Packet &p) {
    assert(nb_host_window_publish_ax_snapshot(win,reinterpret_cast<uint8_t *>(&p),p.h.total_bytes));
  };
  Packet packet;
  publish(packet);
  auto save=gtk_window_get_focus(top);
  assert(save && GTK_IS_BUTTON(save));
  auto take=[&](uint32_t version,int ms) {
    NbDispatchEntry entries[64];
    int n=nb_host_peek_dispatch(app,ms,entries,64);
    for (int i=0;i<n;++i) {
      auto &e=entries[i];
      if (e.channel!=NB_DISPATCH_CHAN_AX_ACTION) {
        nb_host_consume_dispatch_entry(app,e.channel,e.payload_handle);
        continue;
      }
      uint64_t id=0;
      uint32_t meta[3]{};
      int got=nb_host_take_ax_action(app,e.payload_handle,meta,&id,nullptr,0,nullptr);
      if (!version) assert(!got);
      else {
        assert(got==1 && meta[0]==NB_AX_ACTION_PRESS && id==98);
        assert(meta[1]==nb_host_window_id(win) && meta[2]==version);
      }
      return true;
    }
    return false;
  };
  g_signal_emit_by_name(save,"clicked");
  ++packet.h.rev_flags;
  publish(packet);
  assert(take(0,0));
  auto child=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,"/proc/self/exe","--client",nullptr);
  assert(child);
  auto end=g_get_monotonic_time()+10000000;
  while (!take(2,100)) assert(g_get_monotonic_time()<end);
  assert(g_subprocess_wait_check(child,nullptr,nullptr));
  g_object_unref(child);
  enable(false);
  assert(nb_host_window_ax_check_inactivity(win,0) && !nb_host_window_ax_check_inactivity(win,0));
  g_object_unref(top);
  nb_host_window_destroy(win);
  nb_host_app_destroy(app);
  puts("LINUX_ATSPI_ACTION_PASS");
}
