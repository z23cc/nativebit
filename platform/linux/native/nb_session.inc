namespace {
constexpr auto desktopName="org.freedesktop.portal.Desktop";
constexpr auto desktopPath="/org/freedesktop/portal/desktop";
constexpr auto inhibitIface="org.freedesktop.portal.Inhibit";
struct Session {
  App *app;
  GDBusConnection *bus=nullptr;
  std::string path,request,hold,reason;
  guint changed=0,response=0,timer=0;
  uint64_t token=0;
  explicit Session(App *a):app(a) {}
  void call(const char *method,GVariant *args) {
    g_dbus_connection_call(bus,desktopName,desktopPath,inhibitIface,method,args,nullptr,
                           G_DBUS_CALL_FLAGS_NONE,1000,nullptr,nullptr,nullptr);
  }
  void close(std::string &object,const char *iface="org.freedesktop.portal.Request") {
    if (!object.empty()) g_dbus_connection_call(bus,desktopName,object.c_str(),iface,"Close",
      nullptr,nullptr,G_DBUS_CALL_FLAGS_NONE,1000,nullptr,nullptr,nullptr);
    object.clear();
  }
  bool answer(uint64_t vote,bool accept) {
    if (!vote || vote!=token) return false;
    token=0;
    if (timer) { g_source_remove(timer); timer=0; }
    if (!accept) {
      GVariantBuilder options;
      g_variant_builder_init(&options,G_VARIANT_TYPE_VARDICT);
      auto name=next();
      hold=object(name);
      g_variant_builder_add(&options,"{sv}","handle_token",g_variant_new_string(name.c_str()));
      g_variant_builder_add(&options,"{sv}","reason",g_variant_new_string(
        reason.empty() ? "The application declined to close" : reason.c_str()));
      call("Inhibit",g_variant_new("(sua{sv})","",1u,&options));
    }
    call("QueryEndResponse",g_variant_new("(o)",path.c_str()));
    return true;
  }
  static std::string next() { return "nb"+std::to_string(g_random_int()); }
  std::string object(const std::string &name) {
    std::string sender=g_dbus_connection_get_unique_name(bus)+1;
    std::replace(sender.begin(),sender.end(),'.','_');
    return std::string(desktopPath)+"/request/"+sender+"/"+name;
  }
  void start(GDBusConnection *connection) {
    bus=connection;
    auto name=next();
    request=object(name);
    response=g_dbus_connection_signal_subscribe(bus,desktopName,"org.freedesktop.portal.Request",
      "Response",request.c_str(),nullptr,G_DBUS_SIGNAL_FLAGS_NONE,[](auto *,auto,auto,auto,auto,GVariant *v,void *p){
        auto s=static_cast<Session *>(p);
        if (!g_variant_is_of_type(v,G_VARIANT_TYPE("(ua{sv})"))) return;
        s->request.clear();
        guint result;
        g_autoptr(GVariant) dict=nullptr;
        g_variant_get(v,"(u@a{sv})",&result,&dict);
        const char *value;
        if (!result && g_variant_lookup(dict,"session_handle","&s",&value) && g_variant_is_object_path(value))
          s->path=value;
      },this,nullptr);
    changed=g_dbus_connection_signal_subscribe(bus,desktopName,inhibitIface,"StateChanged",desktopPath,nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE,[](auto *,auto,auto,auto,auto,GVariant *v,void *p){
        auto s=static_cast<Session *>(p);
        if (!g_variant_is_of_type(v,G_VARIANT_TYPE("(oa{sv})"))) return;
        const char *value;
        g_autoptr(GVariant) dict=nullptr;
        guint state;
        g_variant_get(v,"(&o@a{sv})",&value,&dict);
        if (s->path!=value || !g_variant_lookup(dict,"session-state","u",&state)) return;
        if (state!=2) {
          s->answer(s->token,true);
          s->close(s->hold);
        } else if (!s->token && s->hold.empty()) {
          s->token=quitRequest(s->app);
          // The portal needs a response within one second, even with a modal vote pending.
          s->timer=g_timeout_add(750,[](void *p)->gboolean {
            auto s=static_cast<Session *>(p);
            s->timer=0;
            s->answer(s->token,true);
            return G_SOURCE_REMOVE;
          },s);
        }
      },this,nullptr);
    GVariantBuilder options;
    g_variant_builder_init(&options,G_VARIANT_TYPE_VARDICT);
    for (auto key:{"handle_token","session_handle_token"})
      g_variant_builder_add(&options,"{sv}",key,g_variant_new_string(name.c_str()));
    call("CreateMonitor",g_variant_new("(sa{sv})","",&options));
  }
  ~Session() {
    if (!bus) return;
    for (auto id:{changed,response}) g_dbus_connection_signal_unsubscribe(bus,id);
    answer(token,true);
    close(hold);
    close(request);
    close(path,"org.freedesktop.portal.Session");
    // Keep the connection alive until the last Close has left the process.
    g_dbus_connection_flush(bus,nullptr,[](GObject *o,GAsyncResult *r,void *){
      g_dbus_connection_flush_finish(G_DBUS_CONNECTION(o),r,nullptr);
    },nullptr);
    g_object_unref(bus);
  }
};
}
extern "C" void nb_linux_session(int64_t h) {
  auto app=reinterpret_cast<App *>(h);
  if (!app || app->session) return;
  app->session=std::make_shared<Session>(app);
  using Weak=std::weak_ptr<Session>;
  g_bus_get(G_BUS_TYPE_SESSION,nullptr,[](GObject *,GAsyncResult *r,void *data){
    std::unique_ptr<Weak> owner(static_cast<Weak *>(data));
    g_autoptr(GDBusConnection) bus=g_bus_get_finish(r,nullptr);
    if (auto s=owner->lock(); s && bus) s->start(g_steal_pointer(&bus));
  },new Weak(app->session));
}
extern "C" int nb_machine_reason(int64_t h) {
  auto a=reinterpret_cast<App *>(h);
  return a && a->session && a->session->token ? 4 : 0;
}
// Remember the original path before an upgrade can add " (deleted)" to the proc link.
static const CString launchPath(g_file_read_link("/proc/self/exe",nullptr),g_free);
extern "C" int nb_machine_shell(int op,const char16_t *,int,void *) {
  if (op!=3 && op!=4) return -1;
  auto exe=launchPath.get();
  if (op==4) return exe && g_file_test(exe,G_FILE_TEST_IS_REGULAR) && access(exe,X_OK)==0;
  char *args[]={exe,nullptr};
  return exe && g_spawn_async(nullptr,args,nullptr,G_SPAWN_DEFAULT,nullptr,nullptr,nullptr,nullptr);
}
extern "C" void nb_host_app_set_shutdown_reason(int64_t h,const uint16_t *s,int n) {
  nb_linux_session(h);
  if (h) reinterpret_cast<App *>(h)->session->reason=utf8(s,n);
}
extern "C" int nb_host_app_confirm_quit(int64_t h,uint64_t token) {
  auto a=reinterpret_cast<App *>(h);
  return a && a->session && a->session->answer(token,true);
}
extern "C" int nb_host_app_cancel_quit(int64_t h,uint64_t token) {
  auto a=reinterpret_cast<App *>(h);
  return a && a->session && a->session->answer(token,false);
}
extern "C" uint64_t nb_linux_interval(int64_t h,uint32_t id) {
  auto &all=reinterpret_cast<App *>(h)->windows;
  if (auto it=all.find(id);it!=all.end()) {
    auto surface=native(it->second);
    auto monitor=gdk_display_get_monitor_at_surface(gdk_surface_get_display(surface),surface);
    int rate=monitor ? gdk_monitor_get_refresh_rate(monitor) : 0;
    if (rate>0) return (1000000000000ULL+rate/2)/rate;
  }
  return 16666667;
}
