#include "../nb_linux.h"
#include "../../../common/nb_services.h"
#include <gtk/gtk.h>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <vector>
#include <string>

extern "C" {
uint64_t nb_host_dialog_begin(int64_t,int64_t,uint32_t,const uint8_t *,int);
int nb_host_dialog_cancel(int64_t,uint64_t);
int nb_host_dialog_read(int64_t,uint64_t,uint32_t *,uint32_t *,uint8_t *,int,int *);
void nb_host_dialog_release(int64_t,uint64_t);
void nb_links_send(int64_t,int,int,const uint16_t *,int);
int nb_notify_init(const uint16_t *,int);
void nb_notify_close();
int nb_linux_notification_actions();
void nb_host_app_set_shutdown_reason(int64_t,const char16_t *,int);
int nb_machine_reason(int64_t);
int nb_machine_shell(int,const char16_t *,int,void *);
int nb_host_app_cancel_quit(int64_t,uint64_t);
int nb_host_app_confirm_quit(int64_t,uint64_t);
uint64_t nb_linux_interval(int64_t,uint32_t);
void nb_notify_send(int64_t,int,int,const uint16_t *,int);
}

static void dialogs(int64_t app,int64_t win) {
  uint32_t bytes[]={0x4e424447,1,0,0,0,0,0,4,0x706d742f};
  auto data=reinterpret_cast<const uint8_t *>(bytes);
  assert(!nb_host_dialog_begin(app,win,1,data,sizeof(bytes)-1));
  assert(nb_host_shell_caps(app)&NB_SHELLCAP_SYSTEM_FILE_DIALOG);
  for (int kind : {1,2,3}) {
    bytes[2]=kind==1;
    auto id=nb_host_dialog_begin(app,win,kind,data,sizeof(bytes));
    assert(id && !nb_host_dialog_begin(app,win,kind,data,sizeof(bytes)));
    if (kind!=2) {
      while (g_list_model_get_n_items(gtk_window_get_toplevels())<2) g_main_context_iteration(nullptr,TRUE);
    }
    if (kind!=1) {
      if (kind==3) {
        auto end=g_get_monotonic_time()+300000;
        while (g_get_monotonic_time()<end) { g_main_context_iteration(nullptr,FALSE); g_usleep(1000); }
      }
      assert(nb_host_dialog_cancel(app,id));
      assert(!nb_host_dialog_cancel(app,id));
    } else {
      auto list=gtk_window_get_toplevels();
      bool picked=false;
      for (unsigned i=0;i<g_list_model_get_n_items(list);++i) {
        auto widget=g_list_model_get_item(list,i);
        if (gtk_window_get_transient_for(GTK_WINDOW(widget))) {
          g_timeout_add(400,[](void *p) -> gboolean {
            auto button=gtk_window_get_default_widget(GTK_WINDOW(p));
            if (!button || !gtk_widget_is_sensitive(button)) return G_SOURCE_CONTINUE;
            assert(gtk_widget_activate(button));
            g_object_unref(p);
            return G_SOURCE_REMOVE;
          },g_object_ref(widget));
          picked=true;
        }
        g_object_unref(widget);
      }
      assert(picked);
    }
    uint32_t status,count;
    int needed;
    bool completed=false;
    while (!completed) {
      NbDispatchEntry entries[32];
      int n=nb_host_poll_dispatch(app,100,entries,32);
      for (int i=0;i<n;++i) {
        auto &e=entries[i];
        if (e.channel!=NB_DISPATCH_CHAN_HOST_CMD) continue;
        uint32_t meta[4];
        uint64_t number;
        float xy[2];
        assert(nb_host_take_host_command(app,e.payload_handle,meta,&number,xy,nullptr,0,&needed)==1);
        assert(meta[0]==NB_HOST_CMD_DIALOG_COMPLETED && number==id);
        completed=true;
      }
    }
    uint8_t out[128];
    if (kind==1) assert(nb_host_dialog_read(app,id,&status,&count,out,1,&needed)==NB_POLL_BUFFER_TOO_SMALL);
    assert(nb_host_dialog_read(app,id,&status,&count,out,sizeof(out),&needed)==1);
    if (kind==1) assert(status==1 && count==1 && needed==8 && !std::memcmp(out+4,"/tmp",4));
    else assert(status==0 && !count && !needed);
    nb_host_dialog_release(app,id);
    assert(nb_host_dialog_read(app,id,&status,&count,out,sizeof(out),&needed)<0);
  }
  puts("LINUX_DIALOG_PASS");
}

#include "launch.h"
#include "panels.h"
static unsigned shown,closed;
static void method(GDBusConnection *,const char *,const char *,const char *,const char *name,
                   GVariant *params,GDBusMethodInvocation *inv,void *) {
  if (!std::strcmp(name,"GetCapabilities")) {
    const char *list[]={"actions","body-markup",nullptr};
    g_dbus_method_invocation_return_value(inv,g_variant_new("(^as)",list+(shown<2 ? 0 : 1)));
  } else if (!std::strcmp(name,"Notify")) {
    g_autoptr(GVariant) keys=g_variant_get_child_value(params,5);
    assert(g_variant_n_children(keys)==(shown<2 ? 4 : 0));
    g_autoptr(GVariant) hints=g_variant_get_child_value(params,6);
    gboolean silent=false;
    g_variant_lookup(hints,"suppress-sound","b",&silent);
    assert(silent==(shown==1));
    uint32_t prior;
    const char *body;
    g_variant_get_child(params,1,"u",&prior);
    g_variant_get_child(params,4,"&s",&body);
    if (shown>=2) assert(shown==closed+1);
    assert(prior==(shown==1 ? 81u : 0u) && !std::strcmp(body,"&lt;a&gt;"));
    ++shown;
    g_dbus_method_invocation_return_value(inv,g_variant_new("(u)",81u));
  } else {
    uint32_t id;
    g_variant_get(params,"(u)",&id);
    assert(id==81 && shown==closed+2);
    ++closed;
    g_dbus_method_invocation_return_value(inv,nullptr);
  }
}

static void services(int64_t app) {
  auto q=nb_services_new(app);
  assert(q);
  auto wait=[&](int expected) {
    int code;
    while (!nb_services_take(q,&code)) {
      NbDispatchEntry entry;
      nb_host_poll_dispatch(app,-1,&entry,1);
    }
    assert(code==expected);
  };
  const uint16_t invalid[]={'b','a','d'};
  nb_links_send(q,1,0,invalid,3);
  wait(INT32_MIN);
  nb_links_send(q,2,1,invalid,3);
  wait(INT32_MIN);
  auto uri=g_utf8_to_utf16("nbtest://example",-1,nullptr,nullptr,nullptr);
  nb_links_send(q,3,0,uri,16);
  g_free(uri);
  wait(0);
  char16_t withKey[]=u"a\0T\0<a>\0b\0open\0Open";
  assert(nb_notify_init(nullptr,0)==1);
  nb_notify_send(q,7,0,nullptr,0);
  wait(0);
  assert(nb_linux_notification_actions()==-1);
  nb_notify_send(q,8,8,nullptr,0);
  wait(3);
  nb_notify_send(q,8,6,reinterpret_cast<const uint16_t *>(withKey),sizeof(withKey)/2-1);
  wait(3);
  nb_notify_send(q,8,2,reinterpret_cast<const uint16_t *>(withKey),sizeof(withKey)/2-1);
  wait(1);
  std::u16string clicked;
  while ((clicked=arrival()).empty()) g_main_context_iteration(nullptr,true);
  assert(clicked==std::u16string(u"na\0open",7));
  nb_notify_send(q,9,4,nullptr,0);
  wait(1);
  puts("LINUX_PORTAL_NOTIFY_PASS");
  auto bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  auto result=g_dbus_connection_call_sync(bus,"org.freedesktop.DBus","/org/freedesktop/DBus",
    "org.freedesktop.DBus","RequestName",g_variant_new("(su)","org.freedesktop.Notifications",0u),
    G_VARIANT_TYPE("(u)"),G_DBUS_CALL_FLAGS_NONE,2000,nullptr,nullptr);
  assert(result);
  g_variant_unref(result);
  auto info=g_dbus_node_info_new_for_xml(
    "<node><interface name='org.freedesktop.Notifications'><method name='GetCapabilities'><arg direction='out' type='as'/></method>"
    "<property name='Inhibited' type='b' access='read'/><method name='Notify'>"
    "<arg type='s'/><arg type='u'/><arg type='s'/><arg type='s'/><arg type='s'/>"
    "<arg type='as'/><arg type='a{sv}'/><arg type='i'/><arg direction='out' type='u'/></method>"
    "<method name='CloseNotification'><arg type='u'/></method></interface></node>",nullptr);
  GDBusInterfaceVTable table{};
  table.method_call=method;
  table.get_property=[](GDBusConnection *,const char *,const char *,const char *,const char *,GError **,void *){
    return g_variant_new_boolean(true);
  };
  auto reg=g_dbus_connection_register_object(bus,"/org/freedesktop/Notifications",info->interfaces[0],
                                              &table,nullptr,nullptr,nullptr);
  assert(reg);
  uint16_t notice[]={'a',0,'T',0,'<','a','>'};
  nb_notify_send(q,3,8,nullptr,0);
  wait(2);
  nb_notify_send(q,3,1,nullptr,0);
  wait(0);
  assert(nb_linux_notification_actions()==1);
  for (int i=0;i<2;++i) {
    nb_notify_send(q,4+i,i ? 6 : 2,reinterpret_cast<const uint16_t *>(withKey),sizeof(withKey)/2-1);
    wait(1);
  }
  for (auto key:{"default","nb-open"}) {
    assert(g_dbus_connection_emit_signal(bus,nullptr,"/org/freedesktop/Notifications",
      "org.freedesktop.Notifications","ActionInvoked",g_variant_new("(us)",81u,key),nullptr));
    std::u16string a;
    while ((a=arrival()).empty()) g_main_context_iteration(nullptr,true);
    assert(a==(!strcmp(key,"default") ? u"na" : std::u16string(u"na\0open",7)));
  }
  nb_notify_send(q,6,3,notice,1);
  wait(1);
  assert(shown==2 && closed==1);
  // At most 64 live tickets per service queue.
  auto other=nb_services_new(app);
  for (int i=1;i<=50;++i) {
    nb_notify_send(q,i,2,notice,7);
    nb_notify_send(other,i,3,notice,1);
  }
  for (auto queue:{q,other}) for (int i=1;i<=50;++i) {
    int code,ticket;
    while (!(ticket=nb_services_take(queue,&code))) {
      NbDispatchEntry entry;
      nb_host_poll_dispatch(app,50,&entry,1);
    }
    assert(ticket==i && code==1);
  }
  assert(shown==52 && closed==51 && nb_linux_notification_actions()==0);
  nb_services_close(other);
  puts("LINUX_NOTIFY_FIFO_PASS");
  nb_notify_close();
  g_dbus_connection_unregister_object(bus,reg);
  g_dbus_node_info_unref(info);
  g_object_unref(bus);
  nb_services_close(q);
  puts("LINUX_LINKS_NOTIFY_PASS");
}

#include "preferences.h"

#include "files.h"

static void logout() {
  auto app=nb_host_app_create();
  nb_host_app_set_shutdown_reason(app,u"Unsaved",7);
  for (int i=0;i<3;++i) {
    NbDispatchEntry e{};
    while (!nb_host_peek_dispatch(app,-1,&e,1)) {}
    uint32_t meta[4];
    uint64_t token;
    float xy[2];
    int n;
    assert(nb_host_take_host_command(app,e.payload_handle,meta,&token,xy,nullptr,0,&n)==1);
    assert(meta[0]==NB_HOST_CMD_APP_QUIT_REQUESTED && token);
    assert(nb_machine_reason(app)==4);
    if (!i) assert(nb_host_app_cancel_quit(app,token));
    if (i==2) assert(nb_host_app_confirm_quit(app,token));
    if (i!=1) assert(!nb_machine_reason(app));
    if (i!=1) assert(!nb_host_app_cancel_quit(app,token));
  }
  nb_host_app_destroy(app);
}

int main(int argc,char **argv) {
  if (argc>1 && !strcmp(argv[1],"proc-helper")) return proc_test::helper(argc,argv);
  if (g_getenv("NB_TEST_SECOND") || (argc>1 && !strncmp(argv[1],"--nb-file",9))) return nb_launch_start(std::u16string(80,u'x').c_str(),80)==-1 ? 0 : 1;
  if (auto marker=g_getenv("NB_TEST_RESTART")) return !g_file_set_contents(marker,"ok",2,nullptr);
  if (argc>1 && !strcmp(argv[1],"restart-helper")) {
    g_autoptr(GFile) exe=g_file_new_for_path(argv[0]);
    auto temp=std::string(argv[0])+".new";
    g_autoptr(GFile) replacement=g_file_new_for_path(temp.c_str());
    assert(g_file_copy(exe,replacement,G_FILE_COPY_NONE,nullptr,nullptr,nullptr,nullptr));
    assert(!rename(temp.c_str(),argv[0]));
    g_autofree auto link=g_file_read_link("/proc/self/exe",nullptr);
    fprintf(stderr,"replaced binary link: %s\n",link);
    assert(nb_machine_shell(4,u"",0,nullptr)==1);
    auto marker=std::string(g_get_home_dir())+"/restarted";
    g_setenv("NB_TEST_RESTART",marker.c_str(),true);
    assert(nb_machine_shell(3,u"",0,nullptr)==1);
    g_unsetenv("NB_TEST_RESTART");
    for (int i=0;i<200 && !g_file_test(marker.c_str(),G_FILE_TEST_EXISTS);++i) g_usleep(10000);
    assert(g_file_test(marker.c_str(),G_FILE_TEST_EXISTS));
    assert(nb_machine_shell(1,u"",0,nullptr)==-1);
    assert(!unlink(argv[0]));
    assert(!nb_machine_shell(4,u"",0,nullptr));
    return 0;
  }
  auto helper=std::string(g_get_home_dir())+"/restart";
  g_autoptr(GFile) current=g_file_new_for_path(argv[0]);
  g_autoptr(GFile) copy=g_file_new_for_path(helper.c_str());
  assert(g_file_copy(current,copy,G_FILE_COPY_NONE,nullptr,nullptr,nullptr,nullptr));
  char arg[]="restart-helper";
  char *args[]={helper.data(),arg,nullptr};
  int status=0;
  assert(g_spawn_sync(nullptr,args,nullptr,G_SPAWN_DEFAULT,nullptr,nullptr,nullptr,nullptr,&status,nullptr) && !status);
  puts("LINUX_REPLACED_RESTART_PASS");
  files(argv[0]);
  g_set_prgname("NativeBit");
  auto app=nb_host_app_create();
  auto win=nb_host_window_create(app,nullptr,0,320,200);
  assert(win);
  nb_host_window_show(win);
  assert(nb_linux_interval(app,nb_host_window_id(win))>0);
  logout();
  launch(argv[0],app);
  preferences(app);
  tray(app);
  services(app);
  spelling();
  panels(app,win);
  machine(app);
  dialogs(app,win);
  nb_launch_close();
  nb_host_app_destroy(app);
}
