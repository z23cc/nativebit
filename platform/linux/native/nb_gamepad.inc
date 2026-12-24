#include <linux/input.h>
#include <glib-unix.h>
#include <fcntl.h>
#include <sys/ioctl.h>
namespace pads {
static int64_t owner;
static bool dirty;
static GFileMonitor *monitor;
static void changed(){dirty=true;if(owner)nb_services_wake(owner);}
constexpr int keys[]={BTN_SOUTH,BTN_EAST,BTN_WEST,BTN_NORTH,BTN_TL,BTN_TR,BTN_TL2,BTN_TR2,
  BTN_SELECT,BTN_START,BTN_THUMBL,BTN_THUMBR,BTN_DPAD_UP,BTN_DPAD_DOWN,BTN_DPAD_LEFT,BTN_DPAD_RIGHT,BTN_MODE};
constexpr int axes[]={ABS_X,ABS_Y,ABS_RX,ABS_RY,ABS_Z,ABS_RZ,ABS_HAT0X,ABS_HAT0Y};
struct Pad {
  int fd=-1,effect=-1,n=0;
  unsigned source=0;
  std::string path;
  std::u16string name;
  input_absinfo range[ABS_CNT]{};
  float data[85]{};
  bool lost=false;
  void button(int i,float v){
    if((data[i]>=.5f)!=(v>=.5f)&&n<64)data[21+n++]=v>=.5f?i+1:-i-1;
    data[i]=v;
  }
  void event(int type,int code,int v){
    if(type==EV_KEY){
      if(code==BTN_TL2||code==BTN_TR2){
        auto &a=range[code==BTN_TL2?ABS_Z:ABS_RZ];
        if(a.maximum>a.minimum)return;
      }
      for(int i=0;i<17;++i)if(keys[i]==code)button(i,v!=0);
    }else if(type==EV_ABS&&code<ABS_CNT){
      if(code==ABS_HAT0X||code==ABS_HAT0Y){
        int i=code==ABS_HAT0X?14:12;button(i,v<0);button(i+1,v>0);return;
      }
      auto &a=range[code];
      if(a.maximum<=a.minimum)return;
      float f=std::clamp((double(v)-a.minimum)/(double(a.maximum)-a.minimum),0.,1.);
      for(int i=0;i<4;++i)if(code==axes[i])data[17+i]=2*f-1;
      if(code==ABS_Z||code==ABS_RZ)button(code==ABS_Z?6:7,f);
    }
  }
  void snapshot(){
    unsigned char down[KEY_CNT/8]{};
    ioctl(fd,EVIOCGKEY(sizeof down),down);
    for(int k:keys)event(EV_KEY,k,down[k/8]&(1<<(k%8)));
    for(int a:axes)if(!ioctl(fd,EVIOCGABS(a),&range[a]))event(EV_ABS,a,range[a].value);
    lost=false;n=0;
  }
  void clear(){
    if(source)g_source_remove(source);
    if(fd>=0)close(fd);
    *this=Pad{};
  }
  static int receive(int fd,GIOCondition cond,void *ctx){
    auto &p=*static_cast<Pad*>(ctx);
    input_event events[64];
    auto count=read(fd,events,sizeof events);
    if((cond&(G_IO_HUP|G_IO_ERR))||count==0||(count<0&&errno!=EAGAIN&&errno!=EINTR)){
      p.source=0;p.clear();changed();return G_SOURCE_REMOVE;
    }
    for(int i=0;i<count/int(sizeof(input_event));++i){
      auto e=events[i];
      if(e.type==EV_SYN&&e.code==SYN_DROPPED)p.lost=true;
      else if(!p.lost)p.event(e.type,e.code,e.value);
    }
    if(p.lost)p.snapshot();
    changed();return G_SOURCE_CONTINUE;
  }
  void attach(const std::string &file){
    int f=open(file.c_str(),O_NONBLOCK|O_CLOEXEC|O_RDWR);
    if(f<0)f=open(file.c_str(),O_NONBLOCK|O_CLOEXEC|O_RDONLY);
    if(f<0)return;
    unsigned char bits[KEY_CNT/8]{};
    if(ioctl(f,EVIOCGBIT(EV_KEY,sizeof bits),bits)<0||!(bits[BTN_GAMEPAD/8]&(1<<(BTN_GAMEPAD%8)))){close(f);return;}
    char buf[256]{};
    ioctl(f,EVIOCGNAME(255),buf);
    auto label=g_utf8_to_utf16(buf,-1,nullptr,nullptr,nullptr);
    if(label&&*label)name.assign(label,label+std::min<size_t>(255,std::char_traits<gunichar2>::length(label)));
    else name=u"Gamepad";
    g_free(label);path=file;fd=f;snapshot();
    source=g_unix_fd_add(fd,GIOCondition(G_IO_IN|G_IO_HUP|G_IO_ERR),receive,this);
    changed();
  }
} slots[4];
static void scan(){
  auto dir=g_dir_open("/dev/input",0,nullptr);
  if(!dir)return;
  while(auto file=g_dir_read_name(dir)){
    if(!g_str_has_prefix(file,"event"))continue;
    std::string path=std::string("/dev/input/")+file;
    Pad *freeSlot=nullptr;
    for(auto &p:slots){
      if(p.path==path){freeSlot=nullptr;break;}
      if(p.fd<0&&!freeSlot)freeSlot=&p;
    }
    if(freeSlot)freeSlot->attach(path);
  }
  g_dir_close(dir);
}
}
extern "C" void nb_pad_active(int64_t app,int on){
  using namespace pads;
  if(!on&&owner!=app)return;
  g_clear_object(&monitor);
  for(auto &p:slots)p.clear();
  owner=on?app:0;dirty=on;
  if(!on)return;
  auto dir=g_file_new_for_path("/dev/input");
  monitor=g_file_monitor_directory(dir,G_FILE_MONITOR_NONE,nullptr,nullptr);g_object_unref(dir);
  if(monitor)g_signal_connect(monitor,"changed",G_CALLBACK(+[](GFileMonitor*,GFile*,GFile*,GFileMonitorEvent,void*){scan();}),nullptr);
  scan();
}
extern "C" int nb_pad_ready(){return pads::dirty;}
extern "C" int nb_pad_read(int slot,float *out,uint16_t *name){
  pads::dirty=false;
  auto &p=pads::slots[slot];
  if(p.fd<0)return 0;
  std::copy_n(p.data,21+p.n,out);
  std::copy(p.name.begin(),p.name.end(),name);
  int n=p.n;p.n=0;return p.name.size()|(n<<8);
}
extern "C" int nb_pad_motors(int slot,float low,float high){
  auto &p=pads::slots[slot];
  ff_effect e{};e.type=FF_RUMBLE;e.id=p.effect;e.replay.length=200;
  e.u.rumble.strong_magnitude=low*65535;e.u.rumble.weak_magnitude=high*65535;
  if(p.fd<0||ioctl(p.fd,EVIOCSFF,&e)<0)return 0;
  p.effect=e.id;
  input_event cmd{};cmd.type=EV_FF;cmd.code=e.id;cmd.value=low||high;
  return write(p.fd,&cmd,sizeof cmd)==sizeof cmd;
}
