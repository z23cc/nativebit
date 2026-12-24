#include "../../common/nb_double_tap.h"
#define Window XWindow
#include <X11/extensions/XInput2.h>
#undef Window
#pragma weak XOpenDisplay
#pragma weak XCloseDisplay
#pragma weak XQueryExtension
#pragma weak XGetEventData
#pragma weak XFreeEventData
#pragma weak XNextEvent
#pragma weak XPending
#pragma weak XIQueryVersion
#pragma weak XISelectEvents
#pragma weak XGrabKey
#pragma weak XUngrabKey
namespace {
struct Shortcuts {
  struct Grab { unsigned key,mods; bool down=false; };
  std::map<int,Grab> grabs;
  GdkDisplay *display;
  Display *x;
  gulong listener;

  // A private connection keeps XI2 selections independent of GDK's masks.
  Display *raw=nullptr;
  int opcode=0;
  guint source=0;
  NbTap taps{};
  void stopTaps() {
    if (source) g_source_remove(source);
    source=0;
    if (raw) XCloseDisplay(raw);
    raw=nullptr;
  }
  static gboolean input(int,GIOCondition,gpointer data) {
    auto &s=*static_cast<Shortcuts *>(data);
    while (XPending(s.raw)) {
      XEvent e;
      XNextEvent(s.raw,&e);
      auto &c=e.xcookie;
      if (e.type!=GenericEvent || c.extension!=s.opcode || !XGetEventData(s.raw,&c)) continue;
      auto *r=static_cast<XIRawEvent *>(c.data);
      int mod=0;
      guint key=0;
      if (c.evtype!=XI_RawButtonPress &&
          gdk_display_translate_key(s.display,r->detail,GdkModifierType(0),machine->group,&key,nullptr,nullptr,nullptr)) {
        switch (key) {
          case GDK_KEY_Shift_L: case GDK_KEY_Shift_R: mod=1; break;
          case GDK_KEY_Control_L: case GDK_KEY_Control_R: mod=2; break;
          case GDK_KEY_Alt_L: case GDK_KEY_Alt_R: mod=3; break;
          case GDK_KEY_Super_L: case GDK_KEY_Super_R: mod=4; break;
        }
      }
      int limit=0;
      g_object_get(machine->settings,"gtk-double-click-time",&limit,nullptr);
      int ticket=nb_tap_step(&s.taps,mod,c.evtype==XI_RawKeyPress,r->time,limit);
      XFreeEventData(s.raw,&c);
      if (ticket) machine->push(1024+ticket);
    }
    return G_SOURCE_CONTINUE;
  }
  int bindTap(int mod,int ticket) {
    if (taps.tickets[mod]) return 1;
    if (!raw) {
      if (!XIQueryVersion || !XISelectEvents || !XOpenDisplay || !XCloseDisplay || !XQueryExtension ||
          !XGetEventData || !XFreeEventData || !XNextEvent || !XPending) return 3;
      raw=XOpenDisplay(DisplayString(x));
      if (!raw) return 3;
      int first,error,major=2,minor=1;
      unsigned char bits[XIMaskLen(XI_RawButtonPress)]={};
      for (int type : {XI_RawKeyPress,XI_RawKeyRelease,XI_RawButtonPress}) XISetMask(bits,type);
      XIEventMask mask{XIAllMasterDevices,sizeof bits,bits};
      if (!XQueryExtension(raw,"XInputExtension",&opcode,&first,&error) ||
          XIQueryVersion(raw,&major,&minor)!=Success || major<2 ||
          XISelectEvents(raw,DefaultRootWindow(raw),&mask,1)!=Success) {
        stopTaps();
        return 3;
      }
      XFlush(raw);
      source=g_unix_fd_add(ConnectionNumber(raw),G_IO_IN,input,this);
    }
    taps.tickets[mod]=ticket;
    return 0;
  }

  static gboolean event(GdkDisplay *,XEvent *e,Shortcuts *self) {
    if ((e->type!=KeyPress && e->type!=KeyRelease) || e->xkey.window!=DefaultRootWindow(self->x)) return false;
    for (auto &[ticket,g]:self->grabs) {
      if (g.key!=e->xkey.keycode) continue;
      if (e->type==KeyRelease) { if (g.down) machine->push(65536+ticket); g.down=false; continue; }
      if ((e->xkey.state&(ShiftMask|ControlMask|Mod1Mask|Mod4Mask))!=g.mods) continue;
      if (!g.down) machine->push(1024+ticket);
      g.down=true;
      return true;
    }
    return false;
  }

  explicit Shortcuts(GdkDisplay *d):display(d),x(gdk_x11_display_get_xdisplay(d)) {
    listener=g_signal_connect(d,"xevent",G_CALLBACK(event),this);
  }
  ~Shortcuts() {
    stopTaps();
    g_signal_handler_disconnect(display,listener);
    while (!grabs.empty()) remove(grabs.begin()->first);
  }

  int remove(int ticket) {
    if (nb_tap_remove(&taps,ticket)) {
      if (!nb_tap_any(&taps)) stopTaps();
      return 0;
    }
    auto it=grabs.find(ticket);
    if (it==grabs.end()) return -EINVAL;
    auto g=it->second;
    for (int lock:{0,LockMask,Mod2Mask,LockMask|Mod2Mask})
      XUngrabKey(x,g.key,g.mods|lock,DefaultRootWindow(x));
    XFlush(x);
    grabs.erase(it);
    return 0;
  }

  int add(int ticket,unsigned chord) {
    auto key=chord>>8;
    unsigned mods=(chord&NB_MOD_SHIFT ? ShiftMask : 0)|(chord&NB_MOD_CTRL ? ControlMask : 0)|
                  (chord&NB_MOD_ALT ? Mod1Mask : 0)|(chord&NB_MOD_META ? Mod4Mask : 0);
    unsigned scan=8;
    for (;scan<=255;++scan) {
      guint symbol;
      if (!gdk_display_translate_key(display,scan,GdkModifierType(0),machine->group,&symbol,nullptr,nullptr,nullptr))
        continue;
      if (((chord&240)==16 ? gdk_keyval_to_unicode(symbol) : virtualKey(symbol))==key) break;
    }
    if (scan>255 || grabs.count(ticket)) return -EINVAL;
    for (auto &[_,other]:grabs) if (other.key==scan && other.mods==mods) return 1;
    grabs.emplace(ticket,Grab{scan,mods});
    gdk_x11_display_error_trap_push(display);
    for (int lock:{0,LockMask,Mod2Mask,LockMask|Mod2Mask})
      XGrabKey(x,scan,mods|lock,DefaultRootWindow(x),False,GrabModeAsync,GrabModeAsync);
    int error=gdk_x11_display_error_trap_pop(display);
    if (!error) return 0;
    remove(ticket);
    return error==BadAccess ? 1 : -EIO;
  }
};
}

extern "C" int nb_machine_bind(int64_t h,int ticket,uint32_t chord) {
  if (!machine || h!=reinterpret_cast<int64_t>(machine) || ticket<1 || ticket>0xbfff) return -EINVAL;
  auto &keys=machine->keys;
  if (!chord) return keys ? keys->remove(ticket) : -EINVAL;
  auto display=gdk_display_get_default();
  if (!GDK_IS_X11_DISPLAY(display) || !XGrabKey || !XUngrabKey) return nb_tap_modifier(chord) ? 3 : -ENOTSUP;
  if (!keys) keys=std::make_shared<Shortcuts>(display);
  if (int mod=nb_tap_modifier(chord)) return keys->bindTap(mod,ticket);
  return keys->add(ticket,chord);
}

extern "C" int nb_machine_login(int op) {
  if (op<0 || op>2) return 3;
  auto id=linux_launch::application_id();
  g_autofree char *path=g_file_read_link("/proc/self/exe",nullptr);
  if (id.empty() || !path || !g_path_is_absolute(path) || !g_utf8_validate(path,-1,nullptr) ||
      !g_file_test(path,G_FILE_TEST_IS_EXECUTABLE) || strpbrk(path,"\r\n")) return 3;
  std::string exe="\"";
  for (auto p=path;*p;++p) {
    if (strchr("\\\"`$",*p)) exe+='\\';
    if (*p=='%') exe+='%';
    exe+=*p;
  }
  exe+='"';
  auto dir=std::string(g_get_user_config_dir())+"/autostart";
  auto file=dir+"/"+id+".desktop";
  constexpr auto group="Desktop Entry";
  g_autoptr(GKeyFile) entry=g_key_file_new();
  struct stat st;
  if (!lstat(file.c_str(),&st)) {
    if (!S_ISREG(st.st_mode) || !g_key_file_load_from_file(entry,file.c_str(),G_KEY_FILE_NONE,nullptr) ||
        !g_key_file_get_boolean(entry,group,"X-NativeBit",nullptr)) return 3;
    g_autofree char *existing=g_key_file_get_string(entry,group,"Exec",nullptr);
    if (!existing || exe!=existing) return 3;
    if (op==1) return unlink(file.c_str()) ? -errno : 0;
    if (g_key_file_get_boolean(entry,group,"Hidden",nullptr) ||
        (g_key_file_has_key(entry,group,"X-GNOME-Autostart-enabled",nullptr) &&
        !g_key_file_get_boolean(entry,group,"X-GNOME-Autostart-enabled",nullptr))) return op==2 ? 3 : 0;
    return 1;
  }
  if (errno!=ENOENT) return -errno;
  if (op!=2) return 0;
  g_key_file_set_string(entry,group,"Type","Application");
  g_key_file_set_string(entry,group,"Name",id.c_str());
  g_key_file_set_string(entry,group,"Exec",exe.c_str());
  g_key_file_set_boolean(entry,group,"X-NativeBit",true);
  gsize size;
  g_autofree char *data=g_key_file_to_data(entry,&size,nullptr);
  if (g_mkdir_with_parents(dir.c_str(),0700)) return -errno;
  g_autoptr(GFile) target=g_file_new_for_path(file.c_str());
  g_autoptr(GFileOutputStream) out=g_file_create(target,G_FILE_CREATE_PRIVATE,nullptr,nullptr);
  if (!out) return 3;
  if (g_output_stream_write_all(G_OUTPUT_STREAM(out),data,size,nullptr,nullptr,nullptr) &&
      g_output_stream_close(G_OUTPUT_STREAM(out),nullptr,nullptr)) return 1;
  unlink(file.c_str());
  return -EIO;
}
