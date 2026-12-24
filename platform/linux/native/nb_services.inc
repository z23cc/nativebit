static bool nb_services_prepare(int64_t h) { return h!=0; }
static void nb_services_wake(int64_t h) {
  application(h)->ledger.services.store(true);
  g_main_context_wakeup(nullptr);
}
#define NB_SERVICES_IMPLEMENTATION
#include "../../common/nb_services.h"
#include <fstream>
#include <filesystem>
#include "nb_launch.inc"

namespace {
struct Service {
  int64_t queue;
  int ticket,op;
  Service(int64_t q,int t,int action) : queue(q),ticket(t),op(action) { if (q) nb_services_hold(q); }
  void done(int code) { if (queue) nb_services_done(queue,ticket,code); }

  static void linked(GObject *source,GAsyncResult *result,void *data) {
    std::unique_ptr<Service> s(static_cast<Service *>(data));
    GError *err=nullptr;
    if (!s->op) gtk_uri_launcher_launch_finish(GTK_URI_LAUNCHER(source),result,&err);
    else if (s->op==4) g_file_trash_finish(G_FILE(source),result,&err);
    else (s->op==3 ? gtk_file_launcher_open_containing_folder_finish :
                     gtk_file_launcher_launch_finish)(GTK_FILE_LAUNCHER(source),result,&err);
    s->done(err ? -err->code-1 : 0);
    g_clear_error(&err);
  }
};

std::vector<std::string> parts(const uint16_t *s,int n) {
  std::vector<std::string> result;
  for (int i=0;i<=n;) {
    int j=i;
    while (j<n && s[j]) ++j;
    result.push_back(j==i ? "" : utf8(s+i,j-i));
    i=j+1;
  }
  return result;
}

struct Notices {
  std::map<std::string,uint32_t> live;
  std::string name;
  GDBusConnection *bus=nullptr;
  guint subscription=0,portalSubscription=0;
  std::atomic<int> buttons{-1};
  std::map<std::string,bool> portal;
  std::mutex lock;
  std::map<uint32_t,std::string> actions;
  ~Notices() { g_clear_object(&bus); }
  static void clicked(GDBusConnection *,const char *,const char *,const char *,const char *,
                      GVariant *params,void *data) {
    auto self=static_cast<Notices *>(data);
    if (!linux_launch::inbox.active) return;
    const char *key;
    std::lock_guard<std::mutex> guard(self->lock);
    Units payload;
    if (g_variant_is_of_type(params,G_VARIANT_TYPE("(us)"))) {
      guint id;
      g_variant_get(params,"(u&s)",&id,&key);
      auto it=self->actions.find(id);
      if (it==self->actions.end()) return;
      payload=utf16(it->second.c_str());
    } else if (g_variant_is_of_type(params,G_VARIANT_TYPE("(ssav)"))) {
      const char *id;
      g_variant_get(params,"(&s&s*)",&id,&key,nullptr);
      if (!self->portal.count(id)) return;
      payload=utf16(id);
    } else return;
    if (strcmp(key,"default")) {
      if (!g_str_has_prefix(key,"nb-")) return;
      auto action=utf16(key+3);
      payload.push_back(0);
      payload.insert(payload.end(),action.begin(),action.end());
    }
    linux_launch::enqueue('n',payload.data(),payload.size()*2);
  }
};
thread_local std::shared_ptr<Notices> notices;

struct Notice : Service {
  std::shared_ptr<Notices> state=notices;
  std::vector<std::string> fields;
  using Service::Service;

  int viaPortal() {
    auto ask=[&](const char *method,GVariant *args) {
      g_autoptr(GVariant) v=g_dbus_connection_call_sync(state->bus,desktopName,desktopPath,
        "org.freedesktop.portal.Notification",method,args,G_VARIANT_TYPE_UNIT,G_DBUS_CALL_FLAGS_NONE,
        3000,nullptr,nullptr);
      return v!=nullptr;
    };
    if (op<2) {
      g_autoptr(GVariant) v=g_dbus_connection_call_sync(state->bus,desktopName,desktopPath,
        "org.freedesktop.DBus.Properties","Get",g_variant_new("(ss)","org.freedesktop.portal.Notification","version"),
        G_VARIANT_TYPE("(v)"),G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
      return v ? 0 : -1;
    }
    GVariantBuilder n,buttons;
    g_variant_builder_init(&n,G_VARIANT_TYPE_VARDICT);
    g_variant_builder_init(&buttons,G_VARIANT_TYPE("aa{sv}"));
    g_variant_builder_add(&n,"{sv}","title",g_variant_new_string(fields[1].c_str()));
    g_variant_builder_add(&n,"{sv}","body",g_variant_new_string(fields[2].c_str()));
    g_variant_builder_add(&n,"{sv}","default-action",g_variant_new_string("default"));
    for (size_t i=3;i<fields.size();i+=3)
      {
        g_variant_builder_open(&buttons,G_VARIANT_TYPE_VARDICT);
        g_variant_builder_add(&buttons,"{sv}","label",g_variant_new_string(fields[i+2].c_str()));
        g_variant_builder_add(&buttons,"{sv}","action",g_variant_new_string(("nb-"+fields[i+1]).c_str()));
        g_variant_builder_close(&buttons);
      }
    g_variant_builder_add(&n,"{sv}","buttons",g_variant_builder_end(&buttons));
    if (!ask("AddNotification",g_variant_new("(sa{sv})",fields[0].c_str(),&n))) return -1;
    std::lock_guard<std::mutex> guard(state->lock);
    state->portal[fields[0]]=true;
    return 1;
  }

  int run() {
    if (!state || fields.empty()) return -1;
    auto bus=state->bus;
    bool silent=op==6;
    if (silent) op=2;
    if (op==7 || op==9) return 3;
    if (op==8) {
      g_autoptr(GVariant) reply=g_dbus_connection_call_sync(bus,"org.freedesktop.Notifications",
        "/org/freedesktop/Notifications","org.freedesktop.DBus.Properties","Get",
        g_variant_new("(ss)","org.freedesktop.Notifications","Inhibited"),
        G_VARIANT_TYPE("(v)"),G_DBUS_CALL_FLAGS_NO_AUTO_START,1500,nullptr,nullptr);
      if (!reply) return 3;
      g_autoptr(GVariant) value=nullptr;
      g_variant_get(reply,"(v)",&value);
      if (!g_variant_is_of_type(value,G_VARIANT_TYPE_BOOLEAN)) return 3;
      return g_variant_get_boolean(value) ? 2 : 1;
    }
    if (!bus) return -1;
    auto call=[&](const char *method,GVariant *args,const char *type) {
      return g_dbus_connection_call_sync(bus,"org.freedesktop.Notifications",
        "/org/freedesktop/Notifications","org.freedesktop.Notifications",method,args,
        G_VARIANT_TYPE(type),G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
    };
    auto &live=state->live;
    auto &id=fields[0];
    int code=1;
    bool actions=false,markup=false;
    if (op<=2) {
      if (op==2 && (fields.size()<3 || fields.size()>9 || fields.size()%3)) return -2147024809;
      state->buttons=-1;
      g_autoptr(GError) error=nullptr;
      g_autoptr(GVariant) caps=g_dbus_connection_call_sync(bus,"org.freedesktop.Notifications",
        "/org/freedesktop/Notifications","org.freedesktop.Notifications","GetCapabilities",nullptr,
        G_VARIANT_TYPE("(as)"),G_DBUS_CALL_FLAGS_NONE,3000,nullptr,&error);
      if (!caps) return g_error_matches(error,G_DBUS_ERROR,G_DBUS_ERROR_SERVICE_UNKNOWN) ? (silent ? 3 : viaPortal()) : -1;
      g_autoptr(GVariant) list=g_variant_get_child_value(caps,0);
      g_autofree const char **names=g_variant_get_strv(list,nullptr);
      actions=g_strv_contains(names,"actions");
      markup=g_strv_contains(names,"body-markup");
      state->buttons=actions;
      if (op<2) return 0; // Capabilities do not tell us the user's permission.
    }
    if (op==2) {
      GVariantBuilder keys;
      g_variant_builder_init(&keys,G_VARIANT_TYPE("as"));
      if (actions) g_variant_builder_add(&keys,"s","default");
      if (actions) g_variant_builder_add(&keys,"s","");
      for (size_t i=3;i<fields.size();i+=3) {
        if (actions) g_variant_builder_add(&keys,"s",("nb-"+fields[i+1]).c_str());
        if (actions) g_variant_builder_add(&keys,"s",fields[i+2].c_str());
      }
      CString body(g_markup_escape_text(fields[2].c_str(),-1),g_free);
      GVariantBuilder hints;
      g_variant_builder_init(&hints,G_VARIANT_TYPE_VARDICT);
      if (silent) g_variant_builder_add(&hints,"{sv}","suppress-sound",g_variant_new_boolean(true));
      auto args=g_variant_new("(susssasa{sv}i)",state->name.c_str(),live.count(id) ? live[id] : 0u,
        "",fields[1].c_str(),markup ? body.get() : fields[2].c_str(),&keys,&hints,-1);
      auto v=call("Notify",args,"(u)");
      if (v) {
        std::lock_guard<std::mutex> guard(state->lock);
        state->actions.erase(live[id]);
        g_variant_get(v,"(u)",&live[id]);
        state->actions[live[id]]=id;
        g_variant_unref(v);
      } else code=-1;
    } else if (op==3 || op==4) {
      for (auto it=state->portal.begin();it!=state->portal.end();) {
        if (op==3 && it->first!=id) { ++it; continue; }
        g_autoptr(GVariant) v=g_dbus_connection_call_sync(bus,desktopName,desktopPath,
          "org.freedesktop.portal.Notification","RemoveNotification",g_variant_new("(s)",it->first.c_str()),
          G_VARIANT_TYPE_UNIT,G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
        if (!v) return -1;
        std::lock_guard<std::mutex> guard(state->lock);
        it=state->portal.erase(it);
      }
      for (auto it=live.begin();it!=live.end();) {
        if (op==3 && it->first!=id) { ++it; continue; }
        auto v=call("CloseNotification",g_variant_new("(u)",it->second),"()");
        if (!v) { code=-1; break; }
        g_variant_unref(v);
        std::lock_guard<std::mutex> guard(state->lock);
        state->actions.erase(it->second);
        it=live.erase(it);
      }
    } else code=-2147024809;

    return code;
  }
};
} // namespace

extern "C" {
void nb_links_send(int64_t q,int ticket,int op,const uint16_t *s,int n) {
  auto job=new Service(q,ticket,op);
  auto path=utf8(s,n);
  if (path.empty() || n>32767 || std::find(s,s+n,0)!=s+n ||
      (op ? (path.front()!='/' || (op!=1 && op!=3 && op!=4)) :
       !g_uri_is_valid(path.c_str(),G_URI_FLAGS_NONE,nullptr))) {
    job->done(INT32_MIN);
    delete job;
    return;
  }
  if (!op) {
    auto launcher=gtk_uri_launcher_new(path.c_str());
    gtk_uri_launcher_launch(launcher,nullptr,nullptr,Service::linked,job);
    g_object_unref(launcher);
  } else {
    auto file=g_file_new_for_path(path.c_str());
    if (op==4) g_file_trash_async(file,G_PRIORITY_DEFAULT,nullptr,Service::linked,job);
    else {
      auto launcher=gtk_file_launcher_new(file);
      (op==3 ? gtk_file_launcher_open_containing_folder : gtk_file_launcher_launch)
        (launcher,nullptr,nullptr,Service::linked,job);
      g_object_unref(launcher);
    }
    g_object_unref(file);
  }
}

int nb_notify_init(const uint16_t *s,int n) {
  if (!g_getenv("DBUS_SESSION_BUS_ADDRESS")) return -1;
  if (notices) return -1;
  notices=std::make_shared<Notices>();
  notices->bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  if (!notices->bus) { notices.reset(); return -1; }
  notices->subscription=g_dbus_connection_signal_subscribe(notices->bus,"org.freedesktop.Notifications",
    "org.freedesktop.Notifications","ActionInvoked","/org/freedesktop/Notifications",nullptr,
    G_DBUS_SIGNAL_FLAGS_NONE,Notices::clicked,notices.get(),nullptr);
  notices->portalSubscription=g_dbus_connection_signal_subscribe(notices->bus,desktopName,
      "org.freedesktop.portal.Notification","ActionInvoked",desktopPath,nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE,Notices::clicked,notices.get(),nullptr);
  auto names=parts(s,n);
  notices->name=names.empty() || names[0].empty() ? "NativeBit" : names[0];
  return 1;
}


void nb_notify_send(int64_t q,int ticket,int op,const uint16_t *s,int n) {
  auto job=new Notice(q,ticket,op);
  job->fields=parts(s,n);
  // One FIFO consumer owns the replacement IDs across show and withdraw.
  static auto worker=g_thread_pool_new([](void *data,void *) {
    std::unique_ptr<Notice> request(static_cast<Notice *>(data));
    request->done(request->run());
  },nullptr,1,TRUE,nullptr);
  if (worker) g_thread_pool_push(worker,job,nullptr);
  else { job->done(-1); delete job; }
}

int nb_notify_develop(const uint16_t *,int) { return -1; }
int nb_notify_ids(void *,int) { return -1; }

int nb_linux_notification_actions() { return notices ? notices->buttons.load() : -1; }

void nb_notify_close() {
  if (!notices) return;
  g_dbus_connection_signal_unsubscribe(notices->bus,notices->subscription);
  g_dbus_connection_signal_unsubscribe(notices->bus,notices->portalSubscription);
  nb_notify_send(0,0,4,nullptr,0);
  notices.reset();
}
}
