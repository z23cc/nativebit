namespace {
constexpr char loginName[]="org.freedesktop.login1", loginPath[]="/org/freedesktop/login1";
constexpr char saverName[]="org.freedesktop.ScreenSaver", saverPath[]="/org/freedesktop/ScreenSaver";
constexpr char upower[]="org.freedesktop.UPower",powerPath[]="/org/freedesktop/UPower";
constexpr char displayPath[]="/org/freedesktop/UPower/devices/DisplayDevice";
struct Shortcuts;
struct Machine {
  std::shared_ptr<Shortcuts> keys;
  App *app;
  int group=0;
  std::deque<int> events;
  GMemoryMonitor *memory=g_memory_monitor_dup_default();
  GtkSettings *settings=gtk_settings_get_default();
  GNetworkMonitor *monitor=g_network_monitor_get_default();
  GDBusConnection *system=nullptr;
  GCancellable *loads=g_cancellable_new();
  int lastPower=-1,lastActive=-1;
  GDBusConnection *session=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  std::vector<std::pair<GDBusConnection *,guint>> listeners;
  GDBusProxy *battery=nullptr,*power=nullptr,*active=nullptr;
  explicit Machine(App *a):app(a) {}
  ~Machine() {
    g_cancellable_cancel(loads);
    g_object_unref(loads);
    g_signal_handlers_disconnect_by_data(settings,this);
    g_signal_handlers_disconnect_by_data(memory,this);
    g_object_unref(memory);
    g_signal_handlers_disconnect_by_data(monitor,this);
    for (auto [bus,id]:listeners) g_dbus_connection_signal_unsubscribe(bus,id);
    for (auto p:{power,battery,active}) if (p) {
      g_signal_handlers_disconnect_by_data(p,this);
      g_object_unref(p);
    }
    g_clear_object(&session);
    g_clear_object(&system);
  }
  void push(int code) {
    if (events.size()<256) events.push_back(code);
    else events.back()=10;
    app->ledger.frame=true;
  }
  static void network(GObject *,GParamSpec *,void *p) {
    auto m=static_cast<Machine *>(p);
    m->push(24 | int(g_network_monitor_get_network_available(m->monitor)) |
            (g_network_monitor_get_network_metered(m->monitor) ? 2 : 0));
  }
  void listen(GDBusConnection *bus,const char *name,const char *path,const char *iface,const char *signal,
              GDBusSignalCallback callback) {
    if (bus) listeners.emplace_back(bus,g_dbus_connection_signal_subscribe(bus,name,iface,signal,path,nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE,callback,this,nullptr));
  }
  static void edge(GDBusConnection *,const char *,const char *,const char *,const char *signal,
                   GVariant *params,void *data) {
    if (!g_variant_is_of_type(params,G_VARIANT_TYPE("(b)"))) return;
    gboolean on;
    g_variant_get(params,"(b)",&on);
    static_cast<Machine *>(data)->push((strcmp(signal,"PrepareForSleep")==0 ? 2 : 4)-on);
  }
  static bool flag(GDBusProxy *p,const char *name) {
    g_autoptr(GVariant) v=p ? g_dbus_proxy_get_cached_property(p,name) : nullptr;
    return v && g_variant_is_of_type(v,G_VARIANT_TYPE_BOOLEAN) && g_variant_get_boolean(v);
  }
  static void change(GDBusProxy *p,GVariant *,char **,void *data) {
    auto m=static_cast<Machine *>(data);
    if (p==m->active) {
      g_autoptr(GVariant) v=g_dbus_proxy_get_cached_property(p,"Active");
      int code=flag(p,"Active") ? 6 : 5;
      if (v && code!=m->lastActive) m->push(m->lastActive=code);
      return;
    }
    if (!m->power || !m->battery) return;
    g_autoptr(GVariant) supply=g_dbus_proxy_get_cached_property(m->power,"OnBattery");
    if (!supply) return;
    g_autoptr(GVariant) value=m->battery ? g_dbus_proxy_get_cached_property(m->battery,"Percentage") : nullptr;
    double pct=value && g_variant_is_of_type(value,G_VARIANT_TYPE_DOUBLE) ? g_variant_get_double(value) : -1;
    int n=flag(m->battery,"IsPresent") && pct>=0 && pct<=100 ? int(pct+0.5) : 127;
    int code=256 | n | (flag(m->power,"OnBattery") ? 128 : 0);
    if (code!=m->lastPower) m->push(m->lastPower=code);
  }
  struct Pending {
    Machine *owner;
    GCancellable *cancel;
    GDBusProxy **slot=nullptr;
    explicit Pending(Machine *m,GDBusProxy **s=nullptr):owner(m),cancel(G_CANCELLABLE(g_object_ref(m->loads))),slot(s) {}
    ~Pending(){g_object_unref(cancel);}
    bool closed(){return g_cancellable_is_cancelled(cancel);}
  };
  void proxy(GDBusProxy **slot,const char *name,const char *path,const char *iface) {
    g_dbus_proxy_new(system,G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START,nullptr,name,path,iface,loads,
      [](GObject *,GAsyncResult *r,void *data) {
        std::unique_ptr<Pending> j(static_cast<Pending *>(data));
        g_autoptr(GDBusProxy) p=g_dbus_proxy_new_finish(r,nullptr);
        if (j->closed() || !p) return;
        g_signal_connect(p,"g-properties-changed",G_CALLBACK(change),j->owner);
        *j->slot=g_steal_pointer(&p);
        change(*j->slot,nullptr,nullptr,j->owner);
      },new Pending(this,slot));
  }
  bool portalAccent=false,changedAccent=false;
  void color(GVariant *v) {
    if (!g_variant_is_of_type(v,G_VARIANT_TYPE("(ddd)"))) return;
    double r,g,b;
    g_variant_get(v,"(ddd)",&r,&g,&b);
    portalAccent=r>=0 && r<=1 && g>=0 && g<=1 && b>=0 && b<=1;
    if (!portalAccent) { accent(nullptr,nullptr,this); return; }
    push(0x1000000 | (int(lround(r*255))<<16) | (int(lround(g*255))<<8) | int(lround(b*255)));
  }
  void readAccent() {
    if (!session) return;
    const char *iface="org.freedesktop.portal.Settings";
    listen(session,desktopName,desktopPath,iface,"SettingChanged",[](auto *,auto,auto,auto,auto,GVariant *v,void *p){
      if (!g_variant_is_of_type(v,G_VARIANT_TYPE("(ssv)"))) return;
      const char *group,*name;
      g_autoptr(GVariant) value=nullptr;
      g_variant_get(v,"(&s&sv)",&group,&name,&value);
      if (strcmp(group,"org.freedesktop.appearance") || strcmp(name,"accent-color")) return;
      auto m=static_cast<Machine *>(p);
      m->changedAccent=true;
      m->color(value);
    });
    g_dbus_connection_call(session,desktopName,desktopPath,iface,"ReadOne",
      g_variant_new("(ss)","org.freedesktop.appearance","accent-color"),G_VARIANT_TYPE("(v)"),
      G_DBUS_CALL_FLAGS_NONE,1500,loads,[](GObject *o,GAsyncResult *r,void *p){
        std::unique_ptr<Pending> j(static_cast<Pending *>(p));
        g_autoptr(GVariant) reply=g_dbus_connection_call_finish(G_DBUS_CONNECTION(o),r,nullptr);
        if (!reply || j->closed() || j->owner->changedAccent) return;
        g_autoptr(GVariant) value=nullptr;
        g_variant_get(reply,"(v)",&value);
        j->owner->color(value);
      },new Pending(this));
  }
  static void accent(GObject *,GParamSpec *,void *p) {
    if (static_cast<Machine *>(p)->portalAccent) return;
    GdkRGBA c{};
    auto label=gtk_label_new(nullptr);
    g_object_ref_sink(label);
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    auto context=gtk_widget_get_style_context(label);
    bool found=gtk_style_context_lookup_color(context,"accent_color",&c) ||
               gtk_style_context_lookup_color(context,"theme_selected_bg_color",&c);
    G_GNUC_END_IGNORE_DEPRECATIONS
    g_object_unref(label);
    auto byte=[](float v){return int(lround(std::clamp(v,0.f,1.f)*255));};
    static_cast<Machine *>(p)->push(found ? 0x1000000+(byte(c.red)<<16)+(byte(c.green)<<8)+byte(c.blue) : 13);
  }
  static void pressure(GMemoryMonitor *,GMemoryMonitorWarningLevel level,void *p) {
    static_cast<Machine *>(p)->push(level>=G_MEMORY_MONITOR_WARNING_LEVEL_CRITICAL ? 12 : 11);
  }
  void start() {
    push(9);
    network(nullptr,nullptr,this);
    accent(nullptr,nullptr,this);
    readAccent();
    g_signal_connect_after(settings,"notify::gtk-theme-name",G_CALLBACK(accent),this);
    g_signal_connect_after(settings,"notify::gtk-application-prefer-dark-theme",G_CALLBACK(accent),this);
    g_signal_connect(memory,"low-memory-warning",G_CALLBACK(pressure),this);
    for (auto s:{"notify::network-available","notify::network-metered"})
      g_signal_connect(monitor,s,G_CALLBACK(network),this);
    listen(session,saverName,saverPath,saverName,"ActiveChanged",edge);
    g_bus_get(G_BUS_TYPE_SYSTEM,loads,[](GObject *,GAsyncResult *r,void *data) {
      std::unique_ptr<Pending> j(static_cast<Pending *>(data));
      g_autoptr(GDBusConnection) bus=g_bus_get_finish(r,nullptr);
      if (!j->closed() && bus) j->owner->connected(g_steal_pointer(&bus));
    },new Pending(this));
  }
  void connected(GDBusConnection *bus) {
    system=bus;
    listen(system,loginName,loginPath,"org.freedesktop.login1.Manager","PrepareForSleep",edge);
    proxy(&power,upower,powerPath,upower);
    proxy(&battery,upower,displayPath,"org.freedesktop.UPower.Device");
    g_dbus_connection_call(system,loginName,loginPath,"org.freedesktop.login1.Manager","GetSessionByPID",
      g_variant_new("(u)",getpid()),G_VARIANT_TYPE("(o)"),G_DBUS_CALL_FLAGS_NO_AUTO_START,1500,loads,
      [](GObject *o,GAsyncResult *r,void *data) {
        std::unique_ptr<Pending> j(static_cast<Pending *>(data));
        g_autoptr(GVariant) v=g_dbus_connection_call_finish(G_DBUS_CONNECTION(o),r,nullptr);
        if (!v || j->closed()) return;
        const char *path;
        g_variant_get(v,"(&o)",&path);
        j->owner->proxy(&j->owner->active,loginName,path,"org.freedesktop.login1.Session");
      },new Pending(this));
  }
};
static Machine *machine;
static void keyboard_group(App *app,int group) {
  if (machine && machine->app==app && (machine->group!=group || group<0)) {
    if (group>=0) machine->group=group;
    machine->push(9);
  }
}
struct Lease {
  GDBusConnection *session=nullptr;
  guint cookie=0;
  bool held=false;
  int fd=-1;
  ~Lease() {
    if (fd>=0) close(fd);
    if (held) g_dbus_connection_call(session,saverName,saverPath,saverName,"UnInhibit",
        g_variant_new("(u)",cookie),nullptr,G_DBUS_CALL_FLAGS_NONE,1500,nullptr,nullptr,nullptr);
    g_clear_object(&session);
  }
};
}
extern "C" {
int64_t nb_machine_start(int64_t h) {
  if (!h || machine) return 0;
  machine=new Machine(reinterpret_cast<App *>(h));
  machine->start();
  return reinterpret_cast<int64_t>(machine);
}
int nb_machine_next(int64_t h,uint16_t *out,int cap) {
  auto m=reinterpret_cast<Machine *>(h);
  if (!m || m->events.empty()) return 0;
  int code=m->events.front();
  m->events.pop_front();
  if (code!=9) return code;
  auto display=gdk_display_get_default();
  if (!display) return 10;
  Units text=utf16(("group-"+std::to_string(m->group)+"\n").c_str());
  for (int scan:{30,48,46,32,18,33,34,35,23,36,37,38,50,49,24,25,16,19,31,20,22,47,17,45,21,44,11,2,3,4,5,6,7,8,9,10}) {
    text.push_back('\n');
    guint symbol;
    if (gdk_display_translate_key(display,scan+8,GdkModifierType(0),m->group,&symbol,nullptr,nullptr,nullptr)) {
      gunichar c=gdk_keyval_to_unicode(symbol);
      if (c && c!='\n') {
        char buf[8];
        auto s=utf16(buf,g_unichar_to_utf8(c,buf));
        text.insert(text.end(),s.begin(),s.end());
      }
    }
  }
  if (int(text.size())>cap) return 10;
  memcpy(out,text.data(),text.size()*2);
  return -int(text.size());
}
void nb_machine_stop(int64_t h) {
  if (h && reinterpret_cast<Machine *>(h)==machine) { delete machine; machine=nullptr; }
}
int64_t nb_machine_hold(int display,const uint16_t *s,int n) {
  auto lease=std::make_unique<Lease>();
  auto why=utf8(s,n);
  if (display) {
    lease->session=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
    if (!lease->session) return 0;
    g_autoptr(GVariant) reply=g_dbus_connection_call_sync(lease->session,saverName,saverPath,saverName,
       "Inhibit",g_variant_new("(ss)","NativeBit",why.c_str()),G_VARIANT_TYPE("(u)"),
       G_DBUS_CALL_FLAGS_NONE,1500,nullptr,nullptr);
    if (!reply) return 0;
    g_variant_get(reply,"(u)",&lease->cookie);
    lease->held=true;
  } else {
    g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SYSTEM,nullptr,nullptr);
    if (!bus) return 0;
    g_autoptr(GUnixFDList) handles=nullptr;
    g_autoptr(GVariant) reply=g_dbus_connection_call_with_unix_fd_list_sync(bus,loginName,loginPath,
      "org.freedesktop.login1.Manager","Inhibit",g_variant_new("(ssss)","sleep","NativeBit",why.c_str(),"block"),
      G_VARIANT_TYPE("(h)"),G_DBUS_CALL_FLAGS_NONE,1500,nullptr,&handles,nullptr,nullptr);
    if (!reply || !handles) return 0;
    int index;
    g_variant_get(reply,"(h)",&index);
    lease->fd=g_unix_fd_list_get(handles,index,nullptr);
    if (lease->fd<0) return 0;
  }
  return reinterpret_cast<int64_t>(lease.release());
}
void nb_machine_release(int64_t h) { delete reinterpret_cast<Lease *>(h); }
}
