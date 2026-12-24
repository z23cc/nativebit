#include <algorithm>
#include <fstream>
extern "C" {
int nb_launch_start(const char16_t *,int);
int nb_launch_take(void *);
void nb_launch_close();
int nb_launch_attach(int64_t);
int nb_app_info(void *);
int nb_indicate(int64_t,uint32_t,int,int);
int nb_recent(const char16_t *,int);
int nb_tasks(int64_t,const uint8_t *,int);
int64_t nb_machine_start(int64_t);
int nb_machine_next(int64_t,uint16_t *,int);
void nb_machine_stop(int64_t);
int64_t nb_machine_hold(int,const char16_t *,int);
void nb_machine_release(int64_t);
}

static std::u16string arrival() {
  static char16_t buffer[524288];
  int n=nb_launch_take(buffer);
  return {buffer,buffer+n/2};
}

static void launch(const char *exe,int64_t app) {
  using namespace std::string_literals;
  auto ends=[](std::u16string s,std::u16string suffix) {
    return s.size()>=suffix.size() && s.compare(s.size()-suffix.size(),suffix.size(),suffix)==0;
  };
  assert(nb_launch_start(std::u16string(80,u'x').c_str(),80)==0 && nb_launch_attach(app));
  assert(arrival().empty());
  gchar *args[]={const_cast<char *>(exe),const_cast<char *>("--nb-file"),const_cast<char *>("/a b"),nullptr};
  int status;
  assert(g_spawn_sync(nullptr,args,nullptr,G_SPAWN_DEFAULT,nullptr,nullptr,nullptr,nullptr,&status,nullptr));
  assert(status==0 && ends(arrival(),u"\0--nb-file\0/a b"s));
  args[1]=nullptr;
  g_auto(GStrv) env=g_environ_setenv(g_get_environ(),"NB_TEST_SECOND","1",true);
  assert(g_spawn_sync(nullptr,args,env,G_SPAWN_DEFAULT,nullptr,nullptr,nullptr,nullptr,&status,nullptr));
  assert(status==0 && arrival().at(0)=='a' && arrival()==u"v");
  char16_t meta[36864];
  int n=nb_app_info(meta);
  assert(n>0 && ends(std::u16string(meta,meta+n/2),u"\0Notes\0" u"1.0\0" u"42\0org.notes"s));
  auto path=std::string(g_get_user_data_dir())+"/applications/org.notes.desktop";
  std::ofstream(path)<<"[Desktop Entry]\nType=Application\nName=Notes\nX-NativeBit=true\nExec=\"/opt/My App/services\"\n";
  uint32_t menu[]={0x4E424D4E,1,0,0,0,1,42,0,0x100,4,0x6e65704f};
  assert(nb_tasks(app,reinterpret_cast<uint8_t *>(menu),sizeof menu));
  std::ifstream file(path);
  std::string content{std::istreambuf_iterator<char>(file),{}};
  assert(content.find("\"/opt/My App/services\" --nb-task 42")!=content.npos);
  menu[5]=0;
  assert(nb_tasks(app,reinterpret_cast<uint8_t *>(menu),24));
  assert(nb_recent(u"/a b",4) && nb_recent(u"",0));
  g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  int updates=0;
  auto watch=g_dbus_connection_signal_subscribe(bus,nullptr,"com.canonical.Unity.LauncherEntry","Update",
    nullptr,nullptr,G_DBUS_SIGNAL_FLAGS_NONE,
    [](GDBusConnection *,const char *,const char *,const char *,const char *,GVariant *v,void *seen) {
      const char *uri;
      g_variant_get_child(v,0,"&s",&uri);
      assert(!strcmp(uri,"application://org.notes.desktop"));
      ++*static_cast<int *>(seen);
    },&updates,nullptr);
  for (int op:{0,1,2,3}) assert(!nb_indicate(app,0,op,op==3 ? 0 : 1));
  while (updates<4) g_main_context_iteration(nullptr,true);
  g_dbus_connection_signal_unsubscribe(bus,watch);
  puts("LINUX_LAUNCH_ACTIONS_RECENTS_PASS");
}

static void machine(int64_t app) {
  auto h=nb_machine_start(app);
  assert(h);
  uint16_t buf[2048];
  auto next=[&]{ return nb_machine_next(h,buf,2048); };
  int n=-next();
  assert(n>37 && std::count(buf,buf+n,'\n')==37);
  assert((next()&16)!=0);
  assert(next()==(256|128|63) && next()==6);
  auto system=nb_machine_hold(0,u"test",4);
  auto screen=nb_machine_hold(1,u"test",4);
  assert(system && screen);
  int seen=0;
  while (seen!=30) {
    int code=next();
    if (code>=1 && code<=4) seen|=1<<code;
    if (!code) g_main_context_iteration(nullptr,true);
  }
  nb_machine_release(system);
  nb_machine_release(screen);
  nb_machine_stop(h);
  puts("LINUX_MACHINE_PASS");
}
