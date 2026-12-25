#include <sys/timerfd.h>
extern "C" {
int nb_test_clock_fd(int64_t);
int nb_settings_clock(uint16_t *,int);
int nb_settings_read(uint16_t *,int);
int nb_settings_units();
int64_t nb_settings_start(int64_t);
int nb_settings_take(int64_t);
int nb_settings_scrollbars(int64_t);
void nb_settings_stop(int64_t);
int nb_secret(int,const uint16_t *,int,const uint8_t *,int,uint8_t *);
int64_t nb_tray_put(int64_t,int64_t,const uint8_t *,int,int,int,const uint16_t *,int,
                    const uint16_t *,int,const uint8_t *,int);
void nb_tray_drop(int64_t);
int nb_tray_take(int64_t,double *);
}

static void preferences(int64_t app) {
  auto path=std::string(g_get_home_dir())+"/nb-test-localtime";
  assert(symlink("/usr/share/zoneinfo/Asia/Tokyo",path.c_str())==0);
  g_setenv("NB_TEST_LOCALTIME",path.c_str(),true);
  auto watch=nb_settings_start(app);
  assert(watch && nb_settings_take(watch) && !nb_settings_take(watch));
  uint16_t buf[4096];
  auto zone=[&]{
    int size=nb_settings_clock(buf,4096);
    return std::u16string(buf,buf+size);
  };
  assert(zone()==u"Asia/Tokyo\n");
  auto changed=[&]{
    for(int i=0;i<1000;i++) {
      g_main_context_iteration(nullptr,false);
      if(nb_settings_take(watch)==2) return true;
      g_usleep(1000);
    }
    return false;
  };
  int fd=nb_test_clock_fd(watch);
  itimerspec timer={};
  assert(timerfd_gettime(fd,&timer)==0 && timer.it_value.tv_sec>1000000000);
  timer.it_value.tv_sec=0;
  timer.it_value.tv_nsec=1;
  assert(timerfd_settime(fd,0,&timer,nullptr)==0 && changed());
  assert(timerfd_gettime(fd,&timer)==0 && timer.it_value.tv_sec>1000000000);
  assert(symlink("/usr/share/zoneinfo/Europe/Paris",(path+"2").c_str())==0);
  assert(rename((path+"2").c_str(),path.c_str())==0 && changed());
  assert(zone()==u"Europe/Paris\n");
  puts("LINUX_CLOCK_PASS");
  assert(!nb_settings_read(buf,1));
  auto settings=gtk_settings_get_default();
  gboolean initial=FALSE;
  g_object_get(settings,"gtk-enable-animations",&initial,nullptr);
  g_object_set(settings,"gtk-enable-animations",!initial,nullptr);
  assert(nb_settings_take(watch) && !nb_settings_take(watch));
  int n=nb_settings_read(buf,4096);
  assert(n>=10 && buf[n-3]==(initial ? '1' : '0'));
  g_object_set(settings,"gtk-enable-animations",initial,nullptr);
  for(bool on:{false,true}) {
    nb_settings_take(watch);
    g_object_set(settings,"gtk-overlay-scrolling",gboolean(on),nullptr);
    assert(nb_settings_take(watch) && nb_settings_scrollbars(watch)==int(on));
  }
  assert(nb_settings_units()==0); // the tests run with LC_ALL=C.UTF-8
  std::string all=g_getenv("LC_ALL");
  for (auto [name,units]:{std::pair{"en_US.UTF-8",34},{"en_GB.UTF-8",19},{"de_DE.UTF-8",17}}) {
    auto known=newlocale(LC_MEASUREMENT_MASK,name,nullptr);
    if (known) freelocale(known);
    g_setenv("LC_ALL",name,true);
    assert(nb_settings_units()==(known ? units : 0));
  }
  g_setenv("LC_ALL",all.c_str(),true);
  assert(nb_settings_scrollbars(0)==-1);
  nb_settings_stop(watch);
  unlink(path.c_str());
  g_unsetenv("NB_TEST_LOCALTIME");

  const uint16_t key[]={'t','e','s','t','/','a'};
  const uint8_t data[]={0,127,255,0,17};
  uint8_t out[2560]{};
  auto exchange=[&](int op) { return nb_secret(op,key,6,data,5,out); };
  assert(exchange(0)==-1);
  assert(exchange(1)==-1);
  assert(exchange(0)==5 && !std::memcmp(data,out,5));
  assert(exchange(2)==-1 && exchange(0)==-1);
  assert(nb_secret(1,key,6,data,2561,out)==-5);
  puts("LINUX_SETTINGS_SECRET_PASS");
}

#ifdef NB_DBUSMENU_CLIENT
#include <libdbusmenu-glib/client.h>
#endif
static void tray(int64_t app) {
  std::vector<uint32_t> menu={0x4E424D4E,1,0,1,0,1,42,0,0x300,4,0x6e65704f};
  uint8_t bgra[]={0x33,0x22,0x11,0xff};
  auto put=[&](int64_t h) {
    return nb_tray_put(app,h,bgra,1,4,0,nullptr,0,nullptr,0,reinterpret_cast<uint8_t *>(menu.data()),menu.size()*4);
  };
  assert(!put(0));
  auto c=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  auto reply=g_dbus_connection_call_sync(c,"org.freedesktop.DBus","/org/freedesktop/DBus",
    "org.freedesktop.DBus","RequestName",g_variant_new("(su)","org.kde.StatusNotifierWatcher",0u),
    G_VARIANT_TYPE("(u)"),G_DBUS_CALL_FLAGS_NONE,2000,nullptr,nullptr);
  assert(reply);
  g_variant_unref(reply);
  auto info=g_dbus_node_info_new_for_xml(
      "<node><interface name='org.kde.StatusNotifierWatcher'>"
      "<method name='RegisterStatusNotifierItem'><arg type='s'/></method></interface></node>",nullptr);
  GDBusInterfaceVTable vtable{};
  std::string sender;
  vtable.method_call=[](GDBusConnection *,const char *name,const char *,const char *,const char *,
                        GVariant *,GDBusMethodInvocation *inv,void *data) {
    *static_cast<std::string *>(data)=name;
    g_dbus_method_invocation_return_value(inv,nullptr);
  };
  auto reg=g_dbus_connection_register_object(c,"/StatusNotifierWatcher",info->interfaces[0],
                                              &vtable,&sender,nullptr,nullptr);
  auto h=put(0);
  assert(reg && h && put(h)==h);
  while (sender.empty()) g_main_context_iteration(nullptr,TRUE);
  auto call=[&](const char *path,const char *iface,const char *method,GVariant *args) {
    GVariant *result=nullptr;
    g_dbus_connection_call(c,sender.c_str(),path,iface,method,args,nullptr,G_DBUS_CALL_FLAGS_NONE,3000,
        nullptr,[](GObject *obj,GAsyncResult *r,void *data) {
          auto answer=g_dbus_connection_call_finish(G_DBUS_CONNECTION(obj),r,nullptr);
          assert(answer);
          *static_cast<GVariant **>(data)=answer;
        },&result);
    while (!result) g_main_context_iteration(nullptr,TRUE);
    return result;
  };
  auto item="org.kde.StatusNotifierItem";
  auto iface="com.canonical.dbusmenu";
  reply=call("/StatusNotifierItem","org.freedesktop.DBus.Properties","Get",g_variant_new("(ss)",item,"IconPixmap"));
  char *icon=g_variant_print(reply,FALSE);
  assert(std::strstr(icon,"0xff, 0x11, 0x22, 0x33"));
  g_free(icon);
  g_variant_unref(reply);
  reply=call("/Menu",iface,"GetLayout",g_variant_new("(iias)",0,-1,nullptr));
  char *layout=g_variant_print(reply,FALSE);
  assert(std::strstr(layout,"Open") && std::strstr(layout,"checkmark"));
  g_free(layout);
  g_variant_unref(reply);
  int ids[]={42,77};
  const char *labels[]={"label",nullptr};
  auto group=[&](const char **names) {
    auto items=g_variant_new_fixed_array(G_VARIANT_TYPE_INT32,ids,2,4);
    return call("/Menu",iface,"GetGroupProperties",g_variant_new("(@ai^as)",items,names));
  };
  const char *all[]={nullptr};
  for (auto names:{all,labels}) {
    reply=group(names);
    auto values=g_variant_print(reply,FALSE);
    assert(std::strstr(values,"Open") && bool(std::strstr(values,"checkmark"))==(names==all));
    g_free(values);
    g_variant_unref(reply);
  }
  reply=call("/Menu",iface,"GetProperty",g_variant_new("(is)",42,"label"));
  auto label=g_variant_print(reply,FALSE);
  assert(std::strstr(label,"Open"));
  g_free(label);
  g_variant_unref(reply);
  g_variant_unref(call("/Menu",iface,"AboutToShowGroup",g_variant_new("(ai)",nullptr)));
#ifdef NB_DBUSMENU_CLIENT
  auto client=dbusmenu_client_new(sender.c_str(),"/Menu");
  const char *text=nullptr;
  while (!text) {
    g_main_context_iteration(nullptr,TRUE);
    auto root=dbusmenu_client_get_root(client);
    auto child=root ? dbusmenu_menuitem_find_id(root,42) : nullptr;
    if (child) text=dbusmenu_menuitem_property_get(child,"label");
  }
  assert(!std::strcmp(text,"Open"));
  puts("LIBDBUSMENU_CLIENT_PASS");
  g_object_unref(client);
#endif
  g_variant_unref(call("/StatusNotifierItem",item,"Activate",g_variant_new("(ii)",13,21)));
  g_variant_unref(call("/Menu",iface,"Event",g_variant_new("(isvu)",42,"clicked",g_variant_new_int32(0),0u)));
  double out[4];
  assert(nb_tray_take(h,out)==1 && out[0]==13 && out[1]==21);
  assert(nb_tray_take(h,out)==3 && out[0]==42);
  assert(!nb_tray_take(h,out));
  GVariantBuilder events;
  g_variant_builder_init(&events,G_VARIANT_TYPE("a(isvu)"));
  for (auto id:ids) g_variant_builder_add(&events,"(isvu)",id,"clicked",g_variant_new_int32(0),0u);
  reply=call("/Menu",iface,"EventGroup",g_variant_new("(a(isvu))",&events));
  auto errors=g_variant_print(reply,FALSE);
  assert(!std::strcmp(errors,"([77],)") && nb_tray_take(h,out)==3 && out[0]==42);
  g_free(errors);
  g_variant_unref(reply);
  menu.resize(6);
  menu[5]=20;
  for (unsigned i=1;i<=20;++i) menu.insert(menu.end(),{i,i-1,0x101,4,0x6e65704f});
  assert(put(h)==h);
  reply=call("/Menu",iface,"GetLayout",g_variant_new("(ii^as)",0,-1,labels));
  layout=g_variant_print(reply,FALSE);
  assert(std::strstr(layout,"Open") && !std::strstr(layout,"enabled") && !std::strstr(layout,"(17,"));
  g_free(layout);
  g_variant_unref(reply);
  g_variant_unref(call("/StatusNotifierItem",item,"Activate",g_variant_new("(ii)",13,21)));
  assert(nb_tray_take(h,out)==1);
  nb_tray_drop(h);
  g_dbus_connection_unregister_object(c,reg);
  g_dbus_node_info_unref(info);
  g_object_unref(c);
  puts("LINUX_TRAY_PASS");
}
