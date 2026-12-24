extern "C" {
int nb_settings_read(uint16_t *,int);
int64_t nb_settings_start(int64_t);
int nb_settings_take(int64_t);
void nb_settings_stop(int64_t);
int nb_secret(int,const uint16_t *,int,const uint8_t *,int,uint8_t *);
int64_t nb_tray_put(int64_t,int64_t,const uint8_t *,int,int,int,const uint16_t *,int,
                    const uint16_t *,int,const uint8_t *,int);
void nb_tray_drop(int64_t);
int nb_tray_take(int64_t,double *);
}

static void preferences(int64_t app) {
  auto watch=nb_settings_start(app);
  assert(watch && nb_settings_take(watch) && !nb_settings_take(watch));
  uint16_t buf[4096];
  assert(!nb_settings_read(buf,1));
  auto settings=gtk_settings_get_default();
  gboolean initial=FALSE;
  g_object_get(settings,"gtk-enable-animations",&initial,nullptr);
  g_object_set(settings,"gtk-enable-animations",!initial,nullptr);
  assert(nb_settings_take(watch) && !nb_settings_take(watch));
  int n=nb_settings_read(buf,4096);
  assert(n>=10 && buf[n-3]==(initial ? '1' : '0'));
  g_object_set(settings,"gtk-enable-animations",initial,nullptr);
  nb_settings_stop(watch);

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

static void tray(int64_t app) {
  uint32_t menu[]={0x4E424D4E,1,0,1,0,1,42,0,0x300,4,0x6e65704f};
  uint8_t bgra[]={0x33,0x22,0x11,0xff};
  auto put=[&](int64_t h) {
    return nb_tray_put(app,h,bgra,1,4,0,nullptr,0,nullptr,0,reinterpret_cast<uint8_t *>(menu),sizeof(menu));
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
  g_variant_unref(call("/StatusNotifierItem",item,"Activate",g_variant_new("(ii)",13,21)));
  g_variant_unref(call("/Menu",iface,"Event",g_variant_new("(isvu)",42,"clicked",g_variant_new_int32(0),0u)));
  double out[4];
  assert(nb_tray_take(h,out)==1 && out[0]==13 && out[1]==21);
  assert(nb_tray_take(h,out)==3 && out[0]==42);
  assert(!nb_tray_take(h,out));
  nb_tray_drop(h);
  g_dbus_connection_unregister_object(c,reg);
  g_dbus_node_info_unref(info);
  g_object_unref(c);
  puts("LINUX_TRAY_PASS");
}
