#include <algorithm>
#include <X11/extensions/XTest.h>
#include <X11/keysym.h>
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
int nb_machine_login(int);
int nb_machine_bind(int64_t,int,uint32_t);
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
  gchar *files[]={args[0],const_cast<char *>("--nb-files"),const_cast<char *>("file:///x%20y"),
                  const_cast<char *>("/two 三"),nullptr};
  assert(g_spawn_sync(nullptr,files,nullptr,G_SPAWN_DEFAULT,nullptr,nullptr,nullptr,nullptr,&status,nullptr));
  assert(!status && arrival()==u"f/x y\0/two 三"s);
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
  assert(nb_recent(u"/a b",4));
  g_autoptr(GBookmarkFile) book=g_bookmark_file_new();
  auto recent=std::string(g_get_user_data_dir())+"/recently-used.xbel";
  assert(g_bookmark_file_load_from_file(book,recent.c_str(),nullptr));
  g_autofree char *line=nullptr;
  assert(g_bookmark_file_get_application_info(book,"file:///a%20b","org.notes",&line,nullptr,nullptr,nullptr));
  assert(line && g_spawn_command_line_sync(line,nullptr,nullptr,&status,nullptr) && status==0);
  assert(ends(arrival(),u"\0--nb-file\0/a b"s) && nb_recent(u"",0));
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

static void controls(int64_t h) {
  auto path=std::string(g_get_user_config_dir())+"/autostart/org.notes.desktop";
  assert(!nb_machine_login(0) && !g_file_test(path.c_str(),G_FILE_TEST_EXISTS));
  assert(nb_machine_login(2)==1 && nb_machine_login(0)==1 && nb_machine_login(2)==1);
  g_autoptr(GKeyFile) entry=g_key_file_new();
  assert(g_key_file_load_from_file(entry,path.c_str(),G_KEY_FILE_NONE,nullptr));
  g_autofree char *exe=g_key_file_get_string(entry,"Desktop Entry","Exec",nullptr);
  assert(exe && exe==std::string("\"")+g_get_home_dir()+"/bin/services\"");
  assert(!nb_machine_login(1) && !g_file_test(path.c_str(),G_FILE_TEST_EXISTS));
  std::ofstream(path)<<"[Desktop Entry]\nType=Application\nExec=/bin/false\nX-NativeBit=true\n";
  for (int op:{0,1,2,3}) assert(nb_machine_login(op)==3);
  assert(g_file_test(path.c_str(),G_FILE_TEST_EXISTS));
  puts("LINUX_AUTOSTART_PASS");

  auto x=XOpenDisplay(nullptr);
  assert(x);
  auto root=DefaultRootWindow(x);
  auto key=XKeysymToKeycode(x,XK_F8);
  auto chord=(NB_VK_F8<<8)|32;
  XGrabKey(x,key,Mod2Mask,root,False,GrabModeAsync,GrabModeAsync);
  XSync(x,False);
  assert(nb_machine_bind(h,1,chord)==1);
  XUngrabKey(x,key,Mod2Mask,root);
  XSync(x,False);
  assert(!nb_machine_bind(h,2,chord) && nb_machine_bind(h,3,chord)==1);
  XSetInputFocus(x,root,RevertToParent,CurrentTime);
  auto press=[&](int symbol) {
    XTestFakeKeyEvent(x,XKeysymToKeycode(x,symbol),True,CurrentTime);
    XTestFakeKeyEvent(x,XKeysymToKeycode(x,symbol),False,CurrentTime);
    XSync(x,False);
  };
  press(XK_F8);
  press(XK_F8);
  auto end=g_get_monotonic_time()+2000000;
  uint16_t data[2048];
  for (int i=0;i<4;) {
    assert(g_get_monotonic_time()<end);
    g_main_context_iteration(nullptr,false);
    int code=nb_machine_next(h,data,2048);
    if (code>=1025) { assert(code==(i%2 ? 65538 : 1026)); ++i; }
  }
  assert(!nb_machine_bind(h,2,0));
  assert(!nb_machine_bind(h,5,0xf2));
  press(XK_Control_L);
  press(XK_n);
  press(XK_Control_L);
  press(XK_Control_L);
  end=g_get_monotonic_time()+2000000;
  while (nb_machine_next(h,data,2048)!=1029) {
    assert(g_get_monotonic_time()<end);
    g_main_context_iteration(nullptr,false);
  }
  assert(!nb_machine_bind(h,5,0));
  puts("LINUX_DOUBLE_TAP_PASS");
  XGrabKey(x,key,0,root,False,GrabModeAsync,GrabModeAsync);
  XSync(x,False);
  XCloseDisplay(x);
  assert(!nb_machine_bind(h,4,('n'<<8)|16|NB_MOD_CTRL));
  puts("LINUX_SHORTCUT_PASS");
}

static void machine(int64_t app) {
  auto start=g_get_monotonic_time();
  auto old=nb_machine_start(app);
  nb_machine_stop(old);
  auto h=nb_machine_start(app);
  assert(g_get_monotonic_time()-start<150000);
  assert(h);
  uint16_t buf[2048];
  auto next=[&]{ return nb_machine_next(h,buf,2048); };
  int n=-next();
  assert(n>37 && std::count(buf,buf+n,'\n')==37);
  assert((next()&16)!=0);
  assert(next()>=0x1000000);
  auto memory=g_memory_monitor_dup_default();
  g_signal_emit_by_name(memory,"low-memory-warning",G_MEMORY_MONITOR_WARNING_LEVEL_CRITICAL);
  g_object_unref(memory);
  assert(next()==12);
  assert(!next());
  int battery=0,active=0,accent=0;
  while (!active || !battery || accent!=2) {
    int code=next();
    if (code==0x1ff0080 && accent==0) {
      ++accent;
      g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
      g_dbus_connection_call(bus,"org.freedesktop.portal.Desktop","/org/freedesktop/portal/desktop",
        "org.freedesktop.portal.Settings","ChangeAccent",nullptr,nullptr,G_DBUS_CALL_FLAGS_NONE,1000,nullptr,nullptr,nullptr);
    }
    else if (code==0x10080ff && accent==1) ++accent;
    else if (code==6) ++active;
    else if (code==(256|128|63)) ++battery;
    else {
      if (code) fprintf(stderr,"unexpected machine event %#x after %d accent changes\n",code,accent);
      assert(!code);
      g_main_context_iteration(nullptr,true);
    }
  }
  assert(active==1 && battery==1);
  puts("LINUX_ASYNC_POWER_PASS");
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
  controls(h);
  nb_machine_stop(h);
  auto x=XOpenDisplay(nullptr);
  XGrabKey(x,XKeysymToKeycode(x,XK_n),ControlMask,DefaultRootWindow(x),False,GrabModeAsync,GrabModeAsync);
  XSync(x,False);
  XCloseDisplay(x);
  puts("LINUX_MACHINE_PASS");
}
