namespace {
struct SettingsWatch {
  App *app;
  GtkSettings *settings;
  bool pending=true;
};
}

extern "C" {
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
int64_t nb_settings_start(int64_t h) {
  auto s=gtk_settings_get_default();
  if (!s || !h) return 0;
  auto w=new SettingsWatch{application(h),s};
  auto changed=+[](GtkSettings *,GParamSpec *,SettingsWatch *watch) {
    watch->pending=true;
    watch->app->ledger.frame=true;
  };
  for (auto name:{"notify::gtk-theme-name","notify::gtk-enable-animations","notify::gtk-xft-dpi"})
    g_signal_connect(s,name,G_CALLBACK(changed),w);
  return reinterpret_cast<int64_t>(w);
}
int nb_settings_take(int64_t h) {
  auto w=reinterpret_cast<SettingsWatch *>(h);
  if (!w || !w->pending) return 0;
  w->pending=false;
  return 1;
}
void nb_settings_stop(int64_t h) {
  auto w=reinterpret_cast<SettingsWatch *>(h);
  if (!w) return;
  g_signal_handlers_disconnect_by_data(w->settings,w);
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
