#include "../nb_linux.h"
#include "../../../common/nb_text_ranges.h"
int nb_test_text_extent(int64_t,uint64_t);
#include <gtk/gtk.h>
#include <atspi/atspi.h>
#include <gdk/x11/gdkx.h>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <initializer_list>

extern "C" int nb_host_window_ax_text_v1(int64_t,uint32_t,uint64_t,const uint16_t *,int,int,int,
  const uint8_t *,const int *,int,const int *,int,int);

extern "C" int64_t nb_settings_start(int64_t);
extern "C" int nb_settings_take(int64_t);
extern "C" int nb_settings_reader(int64_t);
extern "C" void nb_settings_stop(int64_t);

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
  auto field=find(parent,"Name");
  auto text=atspi_accessible_get_text_iface(field);
  assert(text && atspi_text_get_character_count(text,nullptr)==3);
  auto value=atspi_text_get_text(text,0,-1,nullptr);
  assert(value && !std::strcmp(value,"A😀B"));
  g_free(value);
  int start=-1,end=-1;
  auto attributes=atspi_text_get_attribute_run(text,0,TRUE,&start,&end,nullptr);
  assert(attributes && start==0 && end==3);
  g_hash_table_unref(attributes);
  assert(atspi_text_get_caret_offset(text,nullptr)==2);
  auto selection=atspi_text_get_selection(text,0,nullptr);
  assert(selection && selection->start_offset==1 && selection->end_offset==2);
#if GTK_CHECK_VERSION(4,16,0)
  auto box=atspi_text_get_character_extents(text,1,ATSPI_COORD_TYPE_WINDOW,nullptr);
  assert(box && box->width==20 && box->height==16);
  assert(atspi_text_get_offset_at_point(text,box->x,box->y+3,ATSPI_COORD_TYPE_WINDOW,nullptr)==1);
  g_free(box);
#endif
#if GTK_CHECK_VERSION(4,22,0)
  assert(atspi_text_set_selection(text,0,1,2,nullptr));
  assert(atspi_text_set_caret_offset(text,2,nullptr));
#endif
  auto secret=atspi_accessible_get_text_iface(find(parent,"Secret"));
  assert(secret && atspi_text_get_character_count(secret,nullptr)==0);
  auto slider=atspi_accessible_get_value_iface(find(parent,"Volume"));
  assert(slider && atspi_value_get_current_value(slider,nullptr)==25.5);
  assert(atspi_value_set_current_value(slider,71.25,nullptr));
  if (g_getenv("NB_ORCA_PROBE")) {
    auto probe=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,"python3",g_getenv("NB_ORCA_PROBE"),nullptr);
    assert(probe && g_subprocess_wait_check(probe,nullptr,nullptr));
    g_object_unref(probe);
  }
  auto check=[&](const char *label,const char *expected) {
    auto node=find(parent,label);
    assert(node);
    g_autofree char *description=atspi_accessible_get_description(node,nullptr);
    assert(description && strstr(description,expected));
  };
  check("Data","5 rows, 4 columns");
  check("Header","row 1, column 2, spans 2 by 2, ascending");
  check("Here","current page");
  int count=0;
  auto listener=atspi_event_listener_new([](AtspiEvent *e,void *p) {
    if (G_VALUE_HOLDS_STRING(&e->any_data) && !g_strcmp0(g_value_get_string(&e->any_data),"Saved"))
      ++*static_cast<int *>(p);
  },&count,nullptr);
  assert(atspi_event_listener_register(listener,"object:announcement",nullptr));
  auto pin=find(parent,"Pin");
  auto toggle=atspi_accessible_get_action_iface(pin);
  assert(toggle && atspi_action_do_action(toggle,0,nullptr));
  auto action=atspi_accessible_get_action_iface(button);
  auto key=atspi_action_get_key_binding(action,0,nullptr);
  assert(key && strstr(key,"Control+S"));
  g_free(key);
  assert(action && atspi_action_get_n_actions(action,nullptr)>0);
  assert(atspi_action_do_action(action,0,nullptr));
  auto until=g_get_monotonic_time()+750000;
  while (g_get_monotonic_time()<until) { g_main_context_iteration(nullptr,false); g_usleep(1000); }
  fprintf(stderr,"AT-SPI announcements %d\n",count);
  assert(count==2);
  puts("LINUX_ATSPI_CLIENT_PASS");
}

struct Packet {
  NbAxHeader h{};
  NbAxNodeRecord nodes[12]{};
  int ext[5]{96,9,2,2,1};
  char16_t text[58]=u"EditorSaveNameSecretVolumeDataHeaderSavedHerePinControl+S";
  Packet() {
    h={NB_AX_MAGIC,NB_AX_VERSION_V7,32,1,1,12,32+72*12+20,32+72*12+20+114,1};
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
    button.flags|=NB_AX_NODE_SHORTCUT;
    button.label_off=12;
    button.label_cu=4;
    button.w=120;
    button.h=32;
    auto &field=nodes[2];
    field.packed_id=99;
    field.role=NB_AX_ROLE_TEXT_FIELD;
    field.flags=NB_AX_NODE_FLAG_ENABLED | (NB_AX_VALUE_MODE_EXTERNAL<<4);
    field.label_off=20;
    field.label_cu=4;
    field.value_total_cu=4;
    field.sel_start=1;
    field.sel_len=2;
    field.w=120;
    field.y=field.h=32;
    auto &secret=nodes[3];
    secret.packed_id=100;
    secret.role=NB_AX_ROLE_TEXT_FIELD;
    secret.flags=NB_AX_NODE_FLAG_ENABLED|NB_AX_NODE_SECURE;
    secret.label_off=28;
    secret.label_cu=6;
    auto &slider=nodes[4];
    slider.packed_id=101;
    slider.role=NB_AX_ROLE_SLIDER;
    slider.flags=NB_AX_NODE_FLAG_ENABLED|NB_AX_NODE_FLAG_SETTABLE|NB_AX_NODE_FLAG_FOCUSABLE;
    slider.label_off=40;
    slider.label_cu=6;
    slider.row_index=2550;
    slider.y=64;
    slider.w=160;
    slider.h=32;
    auto row=[&](int i,int role,int parent,int off,int len,int index=0,int count=0) {
      auto &r=nodes[i];
      r.packed_id=97+i;
      r.role=role; r.parent_idx=parent;
      r.flags=NB_AX_NODE_FLAG_ENABLED;
      r.label_off=off*2; r.label_cu=len;
      r.row_index=index; r.row_count=count;
      r.w=60; r.h=16;
    };
    row(5,NB_AX_ROLE_TABLE,0,26,4,5,4);
    row(6,NB_AX_ROLE_TABLE_ROW,5,0,6,1);
    row(7,NB_AX_ROLE_COLUMN_HEADER,6,30,6,1,2);
    row(8,NB_AX_ROLE_STATUS,0,36,5);
    row(9,1,0,0,0);
    row(10,NB_AX_ROLE_LINK,0,41,4,-1);
    nodes[10].flags|=1<<14;
    row(11,2,1,45,3);
    nodes[11].flags|=NB_AX_NODE_FLAG_PRESS|NB_AX_NODE_NAMED;
  }
};

int main(int argc,char **) {
  if (argc>1) { client(); return 0; }
  g_set_prgname("NativeBitAX");
  auto app=nb_host_app_create();
  auto win=nb_host_window_create(app,nullptr,0,320,200);
  assert(win && !nb_host_window_ax_is_active(win));
  auto setStatus=[&](const char *key,bool value) {
    auto bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
    auto reply=g_dbus_connection_call_sync(bus,"org.a11y.Bus","/org/a11y/bus",
      "org.freedesktop.DBus.Properties","Set",g_variant_new("(ssv)","org.a11y.Status",key,
      g_variant_new_boolean(value)),nullptr,G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
    assert(reply);
    g_variant_unref(reply);
    g_object_unref(bus);
  };
  auto enable=[&](bool value) {
    setStatus("IsEnabled",value);
    auto deadline=g_get_monotonic_time()+3000000;
    while (nb_host_window_ax_is_active(win)!=value) {
      g_main_context_iteration(nullptr,FALSE);
      assert(g_get_monotonic_time()<deadline);
      g_usleep(1000);
    }
  };
  enable(true);
  auto watch=nb_settings_start(app);
  for(bool on:{true,false}) {
    setStatus("ScreenReaderEnabled",on);
    auto deadline=g_get_monotonic_time()+3000000;
    while (nb_settings_reader(watch)!=int(on)) {
      g_main_context_iteration(nullptr,FALSE);
      assert(g_get_monotonic_time()<deadline);
      g_usleep(1000);
    }
    assert(nb_settings_take(watch));
  }
  nb_settings_stop(watch);
  enable(true);
  nb_host_window_show(win);
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  auto display=gdk_x11_display_get_xdisplay(gdk_display_get_default());
  auto surface=gtk_native_get_surface(GTK_NATIVE(top));
  XSetInputFocus(display,gdk_x11_surface_get_xid(surface),RevertToParent,CurrentTime);
  auto publish=[&](Packet &p) {
    uint16_t s[]={65,0xd83d,0xde00,66};
    uint8_t marks[]={7,1,0,1,7};
    bool changed=p.h.rev_flags==1;
    if (!changed) p.nodes[2].flags=NB_AX_NODE_FLAG_ENABLED|(NB_AX_VALUE_MODE_UNCHANGED<<4);
    NbTextBox boxes[]={{0,1,0,34,10,16,0},{1,3,10,34,20,16,10},{3,4,30,34,10,16,30}};
    auto words=reinterpret_cast<const int *>(boxes);
    assert(nb_host_window_ax_text_v1(win,p.h.rev_flags,99,s,4,3,0,marks,nullptr,0,words,21,changed));
    assert(nb_host_window_ax_text_v1(win,p.h.rev_flags,100,nullptr,0,-1,0,nullptr,nullptr,0,nullptr,0,0));
    assert(nb_host_window_publish_ax_snapshot(win,reinterpret_cast<uint8_t *>(&p),p.h.total_bytes));
  };
  Packet packet;
  publish(packet);
  auto save=gtk_window_get_focus(top);
  assert(save && GTK_IS_BUTTON(save));
  bool set=false,pinned=false;
  int selectionCount=0;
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
      if (got==NB_POLL_BUFFER_TOO_SMALL) {
        uint8_t bytes[14];
        assert(nb_host_take_ax_action(app,e.payload_handle,meta,&id,bytes,14,nullptr)==1);
        if (id==99) {
          assert(meta[0]==9 && (!memcmp(bytes,"00000010000003",14) || !memcmp(bytes,"00000030000003",14)));
          ++selectionCount;
          continue;
        }
        assert(id==101 && meta[0]==NB_AX_ACTION_SET_RANGE && !std::memcmp(bytes,"7125",4));
        set=true;
        continue;
      }
      if (!version) assert(!got);
      else {
        if (got==1 && meta[0]==NB_AX_ACTION_PRESS && id==108) { pinned=true; continue; }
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
  assert(nb_test_text_extent(win,99) && !nb_test_text_extent(win,100));
  auto child=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,"/proc/self/exe","--client",nullptr);
  assert(child);
  auto end=g_get_monotonic_time()+10000000;
  while (!take(2,100)) assert(g_get_monotonic_time()<end);
  assert(pinned && set && selectionCount==(GTK_CHECK_VERSION(4,22,0) ? 3 : 1));
  for (int serial:{1,1,2,2,3}) {
    ++packet.h.rev_flags;
    packet.nodes[8].row_count=serial;
    packet.nodes[9].role=packet.h.rev_flags==5 ? NB_AX_ROLE_MODAL_DIALOG : 1;
    publish(packet);
  }
  auto until=g_get_monotonic_time()+500000;
  while (g_get_monotonic_time()<until) { g_main_context_iteration(nullptr,false); g_usleep(1000); }
  puts("LINUX_TEXT_GEOMETRY_PASS");
  assert(g_subprocess_wait_check(child,nullptr,nullptr));
  g_object_unref(child);
  enable(false);
  assert(nb_host_window_ax_check_inactivity(win,0) && !nb_host_window_ax_check_inactivity(win,0));
  g_object_unref(top);
  nb_host_window_destroy(win);
  nb_host_app_destroy(app);
  puts("LINUX_ATSPI_ACTION_PASS");
}
