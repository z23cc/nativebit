static bool nb_services_prepare(int64_t h) { return h!=0; }
static void nb_services_wake(int64_t h) {
  application(h)->ledger.services.store(true);
  g_main_context_wakeup(nullptr);
}
#define NB_SERVICES_IMPLEMENTATION
#include "../../common/nb_services.h"

extern "C" int64_t nb_hw_start(int64_t,int){return 0;}
extern "C" int nb_hw_take(int64_t,uint8_t*,double*){return 0;}
extern "C" int nb_hw_send(int64_t,int,const uint8_t*,int,double){return 0;}
extern "C" int64_t nb_hw_close(int64_t,int){return 0;}
namespace {
struct Service {
  int64_t queue;
  int ticket,op;
  Service(int64_t q,int t,int action) : queue(q),ticket(t),op(action) { nb_services_hold(q); }
  void done(int code) { nb_services_done(queue,ticket,code); }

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
};
thread_local std::shared_ptr<Notices> notices;

struct Notice : Service {
  std::shared_ptr<Notices> state=notices;
  std::vector<std::string> fields;
  using Service::Service;

  int run() {
    if (!state || fields.empty()) return -1;
    auto bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
    if (!bus) return -1;
    auto call=[&](const char *method,GVariant *args,const char *type) {
      return g_dbus_connection_call_sync(bus,"org.freedesktop.Notifications",
        "/org/freedesktop/Notifications","org.freedesktop.Notifications",method,args,
        G_VARIANT_TYPE(type),G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
    };
    auto &live=state->live;
    auto &id=fields[0];
    int code=1;
    if (op<2) {
      auto v=call("GetCapabilities",nullptr,"(as)");
      if (v) g_variant_unref(v); else code=-1;
    } else if (op==2 && fields.size()==3) {
      CString body(g_markup_escape_text(fields[2].c_str(),-1),g_free);
      auto args=g_variant_new("(susssasa{sv}i)",state->name.c_str(),live.count(id) ? live[id] : 0u,
        "",fields[1].c_str(),body.get(),nullptr,nullptr,-1);
      auto v=call("Notify",args,"(u)");
      if (v) {
        g_variant_get(v,"(u)",&live[id]);
        g_variant_unref(v);
      } else code=-1;
    } else if (op==3 || op==4) {
      for (auto it=live.begin();it!=live.end();) {
        if (op==3 && it->first!=id) { ++it; continue; }
        auto v=call("CloseNotification",g_variant_new("(u)",it->second),"()");
        if (!v) { code=-1; break; }
        g_variant_unref(v);
        it=live.erase(it);
      }
    } else code=-2147024809;
    g_object_unref(bus);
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
  notices=std::make_shared<Notices>();
  auto names=parts(s,n);
  notices->name=names.empty() || names[0].empty() ? "NativeBit" : names[0];
  return 1;
}
void nb_notify_close() { notices.reset(); }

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
}
