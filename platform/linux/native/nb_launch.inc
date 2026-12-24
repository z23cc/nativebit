namespace linux_launch {
// Only inspect GTK windows on the UI thread as the message is delivered.
static bool launch_visible(int64_t app) {
  if (app) for (auto &[_,w]:application(app)->windows)
    if (gtk_widget_get_visible(GTK_WIDGET(w->shell))) return true;
  return false;
}
static bool linux_args(const uint16_t *,unsigned);
#include "../../common/nb_launch.h"
#undef ENTRY
static void signal_launch(int64_t app) { nb_services_wake(app); }
// %U may supply absolute paths or file URIs. Preserve one batch in the
// native Files wire format on cold launch and on a forwarded launch alike.
static bool linux_args(const uint16_t *s,unsigned bytes) {
  auto end=s+bytes/2;
  auto flag=std::find(s,end,0);
  if (flag==end || end-flag<13 || memcmp(flag+1,u"--nb-files",22)) return enqueue('a',s,bytes);
  Units files;
  for (auto path=flag+12;path<end;) {
    auto next=std::find(path,end,0);
    auto text=utf8(path,next-path);
    if (text.empty()) return false;
    g_autoptr(GFile) file=g_file_new_for_commandline_arg(text.c_str());
    g_autofree char *local=g_file_get_path(file);
    if (!local || (!g_path_is_absolute(text.c_str()) && !g_str_has_prefix(text.c_str(),"file:"))) return false;
    auto name=utf16(local);
    if (name.empty() || files.size()+name.size()>=LIMIT/2) return false;
    if (!files.empty()) files.push_back(0);
    files.insert(files.end(),name.begin(),name.end());
    if (next==end) break;
    path=next+1;
  }
  return enqueue('f',files.data(),2*files.size());
}
static constexpr char iface[]="org.nativebit.Arrivals";
static constexpr char path[]="/org/nativebit/Arrivals";
static GDBusConnection *bus=nullptr;
static GMainContext *context=nullptr;
static GThread *thread=nullptr;
static std::atomic<bool> stopping;
static void stop_server() {
  if (thread) {
    stopping=true;
    g_main_context_wakeup(context);
    g_thread_join(thread);
    thread=nullptr;
  }
  if (bus) g_dbus_connection_close_sync(bus,nullptr,nullptr);
  g_clear_object(&bus);
  g_clear_pointer(&context,g_main_context_unref);
}
static void arrive(GDBusConnection *,const char *,const char *,const char *,const char *,
                   GVariant *params,GDBusMethodInvocation *call,void *) {
  g_autoptr(GVariant) body=g_variant_get_child_value(params,0);
  gsize n;
  auto text=static_cast<const uint16_t *>(g_variant_get_fixed_array(body,&n,2));
  bool ok=n<LIMIT/2 && accept_args(text,2*n);
  if (ok && std::find(text,text+n,0)==text+n) enqueue('r',nullptr,0);
  g_dbus_method_invocation_return_value(call,g_variant_new("(b)",ok));
}
static int elect(const std::string &id,const Units &args) {
  g_autofree char *addr=g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  if (!addr) return ENOTCONN;
  bus=g_dbus_connection_new_for_address_sync(addr,GDBusConnectionFlags(
    G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
    nullptr,nullptr,nullptr);
  if (!bus) return ENOTCONN;
  g_autofree char *hash=g_compute_checksum_for_string(G_CHECKSUM_SHA256,id.c_str(),-1);
  std::string name=std::string("org.nativebit.App_")+hash;
  static auto spec=g_dbus_node_info_new_for_xml(
    "<node><interface name='org.nativebit.Arrivals'><method name='Forward'>"
    "<arg type='aq'/><arg direction='out' type='b'/></method></interface></node>",nullptr);
  static const GDBusInterfaceVTable callbacks={arrive,nullptr,nullptr,{}};
  context=g_main_context_new();
  g_main_context_push_thread_default(context);
  auto object=g_dbus_connection_register_object(bus,path,spec->interfaces[0],&callbacks,nullptr,nullptr,nullptr);
  g_main_context_pop_thread_default(context);
  if (!object) return EIO;
  g_autoptr(GVariant) result=g_dbus_connection_call_sync(bus,"org.freedesktop.DBus","/org/freedesktop/DBus",
    "org.freedesktop.DBus","RequestName",g_variant_new("(su)",name.c_str(),4u),G_VARIANT_TYPE("(u)"),
    G_DBUS_CALL_FLAGS_NONE,1000,nullptr,nullptr);
  if (!result) return EIO;
  guint code;
  g_variant_get(result,"(u)",&code);
  if (code==1) {
    // Forwarding is acknowledged even before GTK starts or while no windows are open.
    stopping=false;
    thread=g_thread_new("nb-arrivals",[](void *)->void * {
      while (!stopping) g_main_context_iteration(context,true);
      return nullptr;
    },nullptr);
    return 0;
  }
  auto body=g_variant_new_fixed_array(G_VARIANT_TYPE_UINT16,args.data(),args.size(),2);
  g_autoptr(GVariant) ack=g_dbus_connection_call_sync(bus,name.c_str(),path,iface,"Forward",
    g_variant_new("(@aq)",body),G_VARIANT_TYPE("(b)"),G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr);
  gboolean accepted=false;
  if (ack) g_variant_get(ack,"(b)",&accepted);
  return accepted ? -1 : EIO;
}
extern "C" int nb_launch_start(const uint16_t *key,int n) {
  if (inbox.active) return EBUSY;
  g_autofree char *cwd=g_get_current_dir();
  g_autofree char *cmd=nullptr;
  gsize len;
  if (!g_file_get_contents("/proc/self/cmdline",&cmd,&len,nullptr)) return EIO;
  auto args=utf16(cwd);
  if (args.empty()) return EINVAL;
  for (size_t i=strlen(cmd)+1;i<len;) {
    auto field=utf16(cmd+i);
    if (field.empty() && cmd[i]) return EINVAL;
    args.push_back(0);
    args.insert(args.end(),field.begin(),field.end());
    i+=strlen(cmd+i)+1;
  }
  inbox.active=true;
  if (args.size()>=LIMIT/2) { enqueue('!',nullptr,0); return 0; }
  if (std::find(args.begin(),args.end(),0)!=args.end()) accept_args(args.data(),args.size()*2);
  return n ? election_result(elect(utf8(key,n),args)) : 0;
}
extern "C" int nb_launch_attach(int64_t app) {
  ENTER();
  inbox.app=app;
  LEAVE();
  return app!=0;
}
#undef ENTER
#undef LEAVE
extern "C" int nb_app_info(void *out) {
  g_autofree char *exe=g_file_read_link("/proc/self/exe",nullptr);
  if (!exe) return 0;
  g_autofree char *dir=g_path_get_dirname(exe);
  auto path=utf16(dir);
  if (path.size()>32767) return 0;
  path.push_back(0);
  std::ifstream f(std::string(dir)+"/nativebit.info",std::ios::binary|std::ios::ate);
  auto size=f.tellg();
  if (size<=0 || size>8192 || int(size)%2) return 0;
  f.seekg(0);
  if (!f.read(static_cast<char *>(out)+path.size()*2,size)) return 0;
  memcpy(out,path.data(),path.size()*2);
  return path.size()*2+size;
}
static std::string identifier() {
  uint16_t meta[36864];
  auto n=nb_app_info(meta)/2;
  for (int i=0,field=0;i<n;++field) {
    int end=int(std::find(meta+i,meta+n,0)-meta);
    if (field==4) return utf8(meta+i,end-i);
    i=end+1;
  }
  return {};
}
}
