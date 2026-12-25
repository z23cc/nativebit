#include <sys/timerfd.h>
#include <glib-unix.h>
namespace {
static const char *zone_link() {
#ifdef NB_LINUX_TEST
  if (const char *p=g_getenv("NB_TEST_LOCALTIME")) return p;
#endif
  return "/etc/localtime";
}
struct SettingsWatch {
  App *app;
  GtkSettings *settings;
  GDBusProxy *status=nullptr;
  GCancellable *cancel=g_cancellable_new();
  bool pending=true,adjusted=false;
  int timer=-1;
  guint source=0;
  GFileMonitor *monitor=nullptr;
  void changed() {
    pending=adjusted=true;
    app->ledger.frame=true;
  }
  bool arm() {
    // A distant absolute expiry lets a discontinuity cancel the wait.
    itimerspec t={};
    t.it_value.tv_sec=INT64_C(8000000000);
    return timerfd_settime(timer,TFD_TIMER_ABSTIME|TFD_TIMER_CANCEL_ON_SET,&t,nullptr)==0;
  }
};
}

extern "C" {
int nb_settings_clock(uint16_t *out,int cap) {
  char path[PATH_MAX];
  std::string zone;
  const char *root="/usr/share/zoneinfo/";
  if (realpath(zone_link(),path) && g_str_has_prefix(path,root)) zone=path+strlen(root);
  auto value=utf16((zone+"\n").c_str());
  if (cap<1 || value.size()>unsigned(cap)) return 0;
  std::copy(value.begin(),value.end(),out);
  return value.size();
}
#ifdef NB_LINUX_TEST
int nb_test_clock_fd(int64_t h) {return reinterpret_cast<SettingsWatch *>(h)->timer;}
#endif
int nb_settings_read(uint16_t *out,int cap) {
  if (!out || cap<1) return 0;
  std::string tags,region;
  for (auto names=g_get_language_names();*names;++names) {
    std::string lang=*names;
    if (lang=="C" || lang.find_first_of(".@\n,")!=std::string::npos) continue;
    auto pos=lang.find('_');
    if (pos!=std::string::npos) {
      if (region.empty()) region=lang.substr(pos+1);
      lang[pos]='-';
    }
    if (!tags.empty()) tags+=',';
    tags+=lang;
  }
  if (tags.empty()) tags="en";
  int dpi=0;
  char *theme=nullptr;
  if (auto s=gtk_settings_get_default()) g_object_get(s,"gtk-xft-dpi",&dpi,"gtk-theme-name",&theme,nullptr);
  bool contrast=theme && g_strrstr(theme,"HighContrast");
  g_free(theme);
  auto locale=newlocale(LC_TIME_MASK,"",nullptr);
  int day=1;
  bool hour24=true;
  if (locale) {
    auto first=*reinterpret_cast<const unsigned char *>(nl_langinfo_l(_NL_TIME_FIRST_WEEKDAY,locale));
    bool sunday=reinterpret_cast<uintptr_t>(nl_langinfo_l(_NL_TIME_WEEK_1STDAY,locale))==19971130;
    day=(first+6-int(sunday))%7+1;
    std::string format=nl_langinfo_l(T_FMT,locale);
    hour24=format.find("%I")==std::string::npos && format.find("%r")==std::string::npos;
    freelocale(locale);
  }
  auto line=tags+"\n"+region+"\n"+std::to_string(day)+(hour24 ? "\n1\n" : "\n0\n")+
            std::to_string(dpi>0 ? std::lround(dpi/983.04) : 100)+
            (nb_host_prefers_reduced_motion() ? "\n1" : "\n0")+(contrast ? "\n1" : "\n0");
  auto result=utf16(line.c_str());
  if (result.size()>unsigned(cap)) return 0;
  std::copy(result.begin(),result.end(),out);
  return result.size();
}
// LC_MEASUREMENT: the measure (1 metric, 2 US, 3 UK) plus 16 times the
// temperature (1 Celsius, 2 Fahrenheit) that goes with it, 0 in the C locale.
int nb_settings_units() {
  std::string name;
  for (auto key:{"LC_ALL","LC_MEASUREMENT","LANG"})
    if (auto v=g_getenv(key); name.empty() && v) name=v;
  if (name.empty() || name=="POSIX" || name=="C" || name.rfind("C.",0)==0) return 0;
  auto locale=newlocale(LC_MEASUREMENT_MASK,name.c_str(),nullptr);
  if (!locale) return 0;
  bool us=*nl_langinfo_l(_NL_MEASUREMENT_MEASUREMENT,locale)==2;
  freelocale(locale);
  return us ? 34 : name.find("_GB")!=std::string::npos ? 19 : 17;
}
int64_t nb_settings_start(int64_t h) {
  auto s=gtk_settings_get_default();
  if (!s || !h) return 0;
  auto w=new SettingsWatch{application(h),s};
  w->timer=timerfd_create(CLOCK_REALTIME,TFD_CLOEXEC|TFD_NONBLOCK);
  if (w->timer>=0 && w->arm()) {
    w->source=g_unix_fd_add(w->timer,GIOCondition(G_IO_IN|G_IO_ERR),+[](int fd,GIOCondition,gpointer data)->gboolean {
      auto watch=static_cast<SettingsWatch *>(data);
      uint64_t n;
      if (read(fd,&n,sizeof n)>0 || errno==ECANCELED) watch->changed();
      if (watch->arm()) return G_SOURCE_CONTINUE;
      watch->source=0;
      return G_SOURCE_REMOVE;
    },w);
  }
  auto file=g_file_new_for_path(zone_link());
  w->monitor=g_file_monitor_file(file,G_FILE_MONITOR_WATCH_MOVES,nullptr,nullptr);
  g_object_unref(file);
  auto zone=+[](GFileMonitor *,GFile *,GFile *,GFileMonitorEvent,SettingsWatch *watch){watch->changed();};
  if (w->monitor) g_signal_connect(w->monitor,"changed",G_CALLBACK(zone),w);
  auto changed=+[](GtkSettings *,GParamSpec *,SettingsWatch *watch) {
    watch->pending=true;
    watch->app->ledger.frame=true;
  };
  for (auto name:{"notify::gtk-theme-name","notify::gtk-enable-animations","notify::gtk-xft-dpi",
                  "notify::gtk-overlay-scrolling"})
    g_signal_connect(s,name,G_CALLBACK(changed),w);
  g_object_set_data(G_OBJECT(w->cancel),"watch",w);
  g_dbus_proxy_new_for_bus(G_BUS_TYPE_SESSION,G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START,nullptr,"org.a11y.Bus",
    "/org/a11y/bus","org.a11y.Status",w->cancel,[](GObject *,GAsyncResult *r,void *data) {
      auto p=g_dbus_proxy_new_for_bus_finish(r,nullptr);
      auto w=static_cast<SettingsWatch *>(g_object_get_data(G_OBJECT(data),"watch"));
      if (p && w) {
        w->status=p;
        auto update=+[](GDBusProxy *,GVariant *,const char **,SettingsWatch *watch) {
          watch->pending=true;
          watch->app->ledger.frame=true;
        };
        g_signal_connect(p,"g-properties-changed",G_CALLBACK(update),w);
        update(p,nullptr,nullptr,w);
      } else g_clear_object(&p);
      g_object_unref(data);
    },g_object_ref(w->cancel));
  return reinterpret_cast<int64_t>(w);
}
int nb_settings_reader(int64_t h) {
  auto w=reinterpret_cast<SettingsWatch *>(h);
  auto v=w && w->status ? g_dbus_proxy_get_cached_property(w->status,"ScreenReaderEnabled") : nullptr;
  int state=v && g_variant_is_of_type(v,G_VARIANT_TYPE_BOOLEAN) ? int(g_variant_get_boolean(v)) : -1;
  if (v) g_variant_unref(v);
  return state;
}
int nb_settings_scrollbars(int64_t h) {
  auto w=reinterpret_cast<SettingsWatch *>(h);
  if (!w) return -1;
  gboolean on=TRUE;
  g_object_get(w->settings,"gtk-overlay-scrolling",&on,nullptr);
  return on ? 1 : 0;
}
int nb_settings_take(int64_t h) {
  auto w=reinterpret_cast<SettingsWatch *>(h);
  if (!w || !w->pending) return 0;
  w->pending=false;
  int result=w->adjusted ? 2 : 1;
  w->adjusted=false;
  return result;
}
void nb_settings_stop(int64_t h) {
  auto w=reinterpret_cast<SettingsWatch *>(h);
  if (!w) return;
  g_signal_handlers_disconnect_by_data(w->settings,w);
  if (w->source) g_source_remove(w->source);
  if (w->timer>=0) close(w->timer);
  if (w->monitor) {
    g_signal_handlers_disconnect_by_data(w->monitor,w);
    g_file_monitor_cancel(w->monitor);
    g_object_unref(w->monitor);
  }
  g_object_set_data(G_OBJECT(w->cancel),"watch",nullptr);
  g_cancellable_cancel(w->cancel);
  g_clear_object(&w->cancel);
  if (w->status) g_signal_handlers_disconnect_by_data(w->status,w);
  g_clear_object(&w->status);
  delete w;
}

int nb_secret(int op,const uint16_t *s,int n,const uint8_t *data,int size,uint8_t *out) {
  auto key=utf8(s,n);
  if (key.empty() || key.find('/')==std::string::npos || op<0 || op>2 ||
      size<0 || size>2560 || (size && !data) || (!op && !out)) return -5;
  static auto schema=secret_schema_new("org.nativebit.Secret",SECRET_SCHEMA_NONE,
                                       "key",SECRET_SCHEMA_ATTRIBUTE_STRING,nullptr);
  GError *e=nullptr;
  int code=-1;
  if (!op) {
    auto value=secret_password_lookup_binary_sync(schema,nullptr,&e,"key",key.c_str(),nullptr);
    if (value) {
      gsize length=0;
      auto bytes=secret_value_get(value,&length);
      if (length<=2560) {
        if (length) std::memcpy(out,bytes,length);
        code=length;
      } else code=-5;
      secret_value_unref(value);
    }
  } else if (op==1) {
    auto value=secret_value_new(size ? reinterpret_cast<const char *>(data) : "",size,"application/octet-stream");
    if (!secret_password_store_binary_sync(schema,SECRET_COLLECTION_DEFAULT,key.c_str(),value,
                                            nullptr,&e,"key",key.c_str(),nullptr)) code=-3;
    secret_value_unref(value);
  } else secret_password_clear_sync(schema,nullptr,&e,"key",key.c_str(),nullptr);
  if (e) {
    code=g_error_matches(e,SECRET_ERROR,SECRET_ERROR_IS_LOCKED) ? -2 :
         g_error_matches(e,G_IO_ERROR,G_IO_ERROR_CANCELLED) ? -4 : -3;
    g_error_free(e);
  }
  return code;
}
}
