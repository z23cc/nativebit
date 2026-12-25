#include <fcntl.h>
namespace mpris {
constexpr auto path="/org/mpris/MediaPlayer2",iface="org.mpris.MediaPlayer2.Player";
static GDBusConnection *bus;
static unsigned owner,objects[2],serial;
static int64_t app;
static int mask;
static double pos,duration,rate;
static gint64 stamp;
static std::string title,artist,file,track;
static std::deque<double> pending;
static double now(){return std::clamp(pos+rate*(g_get_monotonic_time()-stamp)/1e6,0.,duration);}
static GVariant *property(const char *key){
  std::string k=key;
  if(k=="Metadata"){
    GVariantBuilder b;g_variant_builder_init(&b,G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&b,"{sv}","mpris:trackid",g_variant_new_object_path(track.c_str()));
    g_variant_builder_add(&b,"{sv}","mpris:length",g_variant_new_int64(duration*1e6));
    g_variant_builder_add(&b,"{sv}","xesam:title",g_variant_new_string(title.c_str()));
    const char *names[]={artist.c_str()};
    g_variant_builder_add(&b,"{sv}","xesam:artist",g_variant_new_strv(names,1));
    if(!file.empty()){
      g_autofree char *uri=g_filename_to_uri(file.c_str(),nullptr,nullptr);
      if(uri)g_variant_builder_add(&b,"{sv}","mpris:artUrl",g_variant_new_string(uri));
    }
    return g_variant_builder_end(&b);
  }
  if(k=="PlaybackStatus")return g_variant_new_string(rate?"Playing":"Paused");
  if(k=="Rate")return g_variant_new_double(rate?rate:1);
  if(k=="Identity")return g_variant_new_string(g_get_application_name()?g_get_application_name():"NativeBit");
  if(k=="Position")return g_variant_new_int64(now()*1e6);
  if(k=="MinimumRate"||k=="MaximumRate"||k=="Volume")return g_variant_new_double(1);
  if(k=="SupportedUriSchemes"||k=="SupportedMimeTypes")return g_variant_new_strv(nullptr,0);
  return g_variant_new_boolean(k=="CanControl"||(mask&(k=="CanPlay"?1:k=="CanPause"?2:k=="CanGoPrevious"?8:k=="CanGoNext"?16:k=="CanSeek"?32:0)));
}
static bool start(){
  if(bus)return true;
  bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  if(!bus)return false;
  auto id=linux_launch::identifier();
  for(char &c:id)if(!g_ascii_isalnum(c))c='_';
  if(id.empty()||g_ascii_isdigit(id[0]))id.insert(0,"_");
  auto name="org.mpris.MediaPlayer2."+id.substr(0,200)+".instance"+std::to_string(getpid());
  static auto node=g_dbus_node_info_new_for_xml(R"(<node>
    <interface name="org.mpris.MediaPlayer2"><method name="Raise"/><method name="Quit"/>
    <property name="Identity" type="s" access="read"/><property name="HasTrackList" type="b" access="read"/>
    <property name="SupportedUriSchemes" type="as" access="read"/>
    <property name="SupportedMimeTypes" type="as" access="read"/>
    <property name="CanQuit" type="b" access="read"/><property name="CanRaise" type="b" access="read"/></interface>
    <interface name="org.mpris.MediaPlayer2.Player">
    <method name="Play"/><method name="Pause"/><method name="PlayPause"/><method name="Stop"/>
    <method name="Next"/><method name="Previous"/><method name="Seek"><arg type="x"/></method>
    <method name="SetPosition"><arg type="o"/><arg type="x"/></method>
    <method name="OpenUri"><arg type="s"/></method><signal name="Seeked"><arg type="x"/></signal>
    <property name="MinimumRate" type="d" access="read"/><property name="MaximumRate" type="d" access="read"/>
    <property name="Volume" type="d" access="read"/>
    <property name="PlaybackStatus" type="s" access="read"/><property name="Rate" type="d" access="read"/>
    <property name="Metadata" type="a{sv}" access="read"/><property name="Position" type="x" access="read"/>
    <property name="CanControl" type="b" access="read"/><property name="CanSeek" type="b" access="read"/>
    <property name="CanPlay" type="b" access="read"/><property name="CanPause" type="b" access="read"/>
    <property name="CanGoNext" type="b" access="read"/><property name="CanGoPrevious" type="b" access="read"/>
    </interface></node>)",nullptr);
  static GDBusInterfaceVTable table{};
  table.get_property=[](GDBusConnection*,const char*,const char*,const char*,const char*k,GError**,void*){return property(k);};
  table.method_call=[](GDBusConnection*,const char*,const char*,const char*,const char *key,GVariant *args,GDBusMethodInvocation *call,void*){
    std::string k=key;
    // The specification wants these to exist. They have no effect while CanRaise and CanQuit are false.
    if(k=="Raise"||k=="Quit"||k=="OpenUri"){g_dbus_method_invocation_return_value(call,nullptr);return;}
    int bit=k=="Play"?1:k=="Pause"?2:k=="PlayPause"?(rate?2:1):k=="Stop"?4:k=="Previous"?8:k=="Next"?16:32;
    double value=-bit;
    if(bit==32){
      gint64 us;
      if(k=="Seek"){g_variant_get(args,"(x)",&us);value=now()+us/1e6;}
      else{const char *id;g_variant_get(args,"(&ox)",&id,&us);if(track!=id)bit=0;value=us/1e6;}
      value=std::clamp(value,0.,duration);
    }
    if((mask&bit)&&pending.size()<64){pending.push_back(value);if(app)nb_services_wake(app);}
    g_dbus_method_invocation_return_value(call,nullptr);
  };
  for(int i=0;i<2;++i)objects[i]=g_dbus_connection_register_object(bus,path,node->interfaces[i],&table,nullptr,nullptr,nullptr);
  owner=g_bus_own_name_on_connection(bus,name.c_str(),G_BUS_NAME_OWNER_FLAGS_NONE,nullptr,nullptr,nullptr,nullptr);
  return true;
}
static void cover(const uint8_t *png,int n){
  if(!file.empty()){unlink(file.c_str());file.clear();}
  const char *dir=g_getenv("XDG_RUNTIME_DIR");
  if(!n||!dir||!g_path_is_absolute(dir))return;
  std::string tmp=std::string(dir)+"/nativebit-cover-XXXXXX";
  int fd=g_mkstemp_full(tmp.data(),O_WRONLY|O_CLOEXEC,0600);
  if(fd<0)return;
  bool ok=write(fd,png,n)==n;
  if(!close(fd)&&ok)file=tmp;else unlink(tmp.c_str());
}
}
extern "C" int nb_panel_send(int64_t h,int mode,const uint16_t *t,int n,const uint16_t *a,int m,
  const uint8_t *png,int bytes,int bits,double at,double length,double speed){
  using namespace mpris;
  if(mode!=1){pending.clear();cover(nullptr,0);}
  if(!mode){
    if(bus){
      g_bus_unown_name(owner);
      for(auto id:objects)g_dbus_connection_unregister_object(bus,id);
      g_clear_object(&bus);
    }
    app=0;return 0;
  }
  if(!start())return 0;
  if(mode!=1){
    track="/nativebit/item"+std::to_string(++serial);
    title=utf8(t,n);artist=utf8(a,m);cover(png,bytes);
  }
  // Position has no change signal of its own. A jump is announced, playing on is not.
  const bool jump=mode==1&&fabs(now()-at)>1;
  app=h;mask=bits;pos=at;stamp=g_get_monotonic_time();duration=length;rate=speed;
  GVariantBuilder b;g_variant_builder_init(&b,G_VARIANT_TYPE_VARDICT);
  for(auto k:{"Metadata","PlaybackStatus","Rate","CanPlay","CanPause","CanSeek","CanGoNext","CanGoPrevious"})
    g_variant_builder_add(&b,"{sv}",k,property(k));
  g_dbus_connection_emit_signal(bus,nullptr,mpris::path,"org.freedesktop.DBus.Properties","PropertiesChanged",
    g_variant_new("(sa{sv}as)",mpris::iface,&b,nullptr),nullptr);
  if(jump)g_dbus_connection_emit_signal(bus,nullptr,mpris::path,mpris::iface,"Seeked",
    g_variant_new("(x)",gint64(at*1e6)),nullptr);
  return bits|64|256|(file.empty()?0:128);
}
extern "C" double nb_panel_poll(){
  if(mpris::pending.empty())return -64;
  auto v=mpris::pending.front();mpris::pending.pop_front();
  if(!mpris::pending.empty()&&mpris::app)nb_services_wake(mpris::app);
  return v;
}
