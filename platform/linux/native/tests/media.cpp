#include "../nb_linux.h"
#include "../../../common/nb_services.h"
#include <gtk/gtk.h>
#include <cassert>
#include <cmath>
#include <vector>
#include <fstream>
#include <algorithm>
#include <sys/stat.h>
#include <filesystem>
#include <cstring>
#include <unistd.h>
extern "C" {
int64_t nb_sound_new();
int nb_sound_cmd(int64_t,int,int);
int nb_sound_upload(int64_t,int,const uint8_t*,int,int,int,int);
int nb_sound_play(int64_t,int,int,double,double,double,int);
int64_t nb_stream_open(int,int,int,double);
int nb_stream_cmd(int64_t,int,int);
void nb_stream_gain(int64_t,double);
void nb_stream_write(int64_t,const float*,int);
int64_t nb_mic_open(int);
int nb_mic_cmd(int64_t,int);
int nb_mic_pull(int64_t,uint8_t*,int);
int64_t nb_video_open(int64_t,const uint16_t*,int);
int nb_video_changed(int64_t,int);
int nb_video_place(int64_t,uint32_t,uint32_t);
int64_t nb_track_open(int64_t,const uint16_t*,int);
void nb_video_close(int64_t);
void nb_video_seek(int64_t,int,double);
void nb_video_control(int64_t,int,double,double);
int nb_video_sample(int64_t,double*);
int nb_panel_send(int64_t,int,const uint16_t*,int,const uint16_t*,int,const uint8_t*,int,int,double,double,double);
double nb_panel_poll();
}
template<class F> static void wait(F check) {
  auto until=g_get_monotonic_time()+12000000;
  while(!check()){
    assert(g_get_monotonic_time()<until);
    g_main_context_iteration(nullptr,false);g_usleep(2000);
  }
}
static void monitor(){
  auto h=nb_sound_new();
  auto m=nb_mic_open(0);
  nb_sound_cmd(h,1,0);
  wait([&]{return nb_sound_cmd(h,0,0)==2 && nb_mic_cmd(m,0)==2;});
  for(bool longFile:{true,false}){
    std::ifstream f(longFile?"tests/sound/clip.long.flac":"tests/sound/clip.flac",std::ios::binary);
    std::vector<uint8_t> v{std::istreambuf_iterator<char>(f),{}};
    assert(nb_sound_upload(h,1,v.data(),-1,v.size(),0,0));
    wait([&]{return nb_sound_cmd(h,0,0)==2;});
    assert(nb_sound_cmd(h,8,0)==(longFile?-2:4800));
    nb_sound_cmd(h,4,1);
  }
  // A repeating calibration pulse, entirely within the private null monitor.
  int16_t data[120]={16000};
  assert(nb_sound_upload(h,2,(const uint8_t*)data,0,120,1,48000));
  auto sample=[&](int expect,int period){
    std::vector<int16_t> v;
    wait([&]{
      int n=nb_mic_pull(m,nullptr,0);
      if(n){auto k=v.size();v.resize(k+n);nb_mic_pull(m,(uint8_t*)&v[k],n);}
      return v.size()>=24000;
    });
    auto start=v.end()-4800;
    int peak=*std::max_element(start,v.end());
    int count=std::count_if(start,v.end(),[&](int x){return x>expect/2;});
    fprintf(stderr,"peak=%d pulses=%d\n",peak,count);
    assert(abs(peak-expect)<50);
    if(period)assert(abs(count-4800/period)<=1);
  };
  assert(nb_sound_play(h,0,2,1,1,0,1));sample(16000,120);
  assert(nb_sound_play(h,0,2,0.5,2,-1,1));sample(4000,60);
  nb_sound_cmd(h,3,0);sample(0,0);
  nb_sound_cmd(h,99,4);
  wait([&]{return nb_sound_cmd(h,0,0)==3;});
  assert(nb_sound_play(h,0,2,.5,1,-1,1));
  assert(nb_sound_play(h,1,2,.5,1,1,1));
  sample(8000,120);
  nb_sound_cmd(h,3,0);nb_sound_cmd(h,3,1);
  // The same pulse from a stream, a muted second of it, then its end.
  auto s=nb_stream_open(48000,1,48000,.5);
  std::vector<float> pulses(48000);
  for(int i=0;i<48000;i+=120)pulses[i]=.5f;
  auto fill=[&]{int n=nb_stream_cmd(s,0,0)/120*120;nb_stream_write(s,pulses.data(),n);};
  fill();nb_sound_cmd(s,5,1);nb_sound_cmd(s,1,0);
  sample(8192,120);fill();
  nb_stream_gain(s,0);sample(0,0);
  assert(nb_stream_cmd(s,1,0)==0);
  nb_stream_cmd(s,2,0);
  wait([&]{return nb_stream_cmd(s,3,0)==1;});
  assert(nb_stream_cmd(s,0,0)==48000&&nb_sound_cmd(s,0,0)==2);
  nb_sound_cmd(s,6,0);
  nb_mic_cmd(m,2);assert(nb_mic_cmd(m,0)==3);
  nb_mic_cmd(m,3);nb_sound_cmd(h,6,0);
}
extern "C" {
int nb_sound_devices(uint8_t*,int);
void nb_sound_watch(int64_t,int32_t);
void nb_sound_choose(const uint16_t*,int);
}
// A second null sink comes, is chosen and goes. The microphone hears the first.
static void outputs(){
  auto list=[]{
    std::vector<uint8_t> v(65536);
    v.resize(nb_sound_devices(v.data(),v.size()));
    return std::string(v.begin(),v.end());
  };
  const std::string end(1,'\0'),first="O"+end+"nb_null"+end,second="o"+end+"nb_second"+end;
  auto has=[&](const std::string &row){return list().find(row)!=std::string::npos;};
  wait([&]{return has(first);});
  assert(!has(".monitor"));
  auto bus=nb_services_new(0);
  int32_t code=0;
  nb_sound_watch(bus,7);
  assert(!nb_services_take(bus,&code));
  auto pipe=popen("pactl load-module module-null-sink sink_name=nb_second rate=48000 channels=2","r");
  int module=0;
  assert(fscanf(pipe,"%d",&module)==1&&!pclose(pipe));
  wait([&]{return nb_services_take(bus,&code)==7;});
  wait([&]{return has(second);});
  auto choose=[](const char16_t *id){nb_sound_choose((const uint16_t*)id,std::char_traits<char16_t>::length(id));};
  auto h=nb_sound_new();auto m=nb_mic_open(0);
  int16_t data[120]={16000};
  assert(nb_sound_upload(h,2,(const uint8_t*)data,0,120,1,48000));
  nb_sound_cmd(h,1,0);
  wait([&]{return nb_sound_cmd(h,0,0)==2&&nb_mic_cmd(m,0)==2;});
  auto loud=[&](bool want){
    int same=0;
    wait([&]{
      int16_t v[480];
      int n=nb_mic_pull(m,(uint8_t*)v,480);
      if(n)same=(*std::max_element(v,v+n)>8000)==want?same+n:0;
      return same>=9600;
    });
    assert(nb_sound_cmd(h,2,0)&&nb_sound_cmd(h,0,0)==2);
  };
  assert(nb_sound_play(h,0,2,1,1,0,1));loud(true);
  choose(u"nb_second");loud(false);
  choose(u"");loud(true);
  choose(u"nobody");loud(true);
  // PulseAudio takes what plays on the old default along to the new one, also what chose it.
  choose(u"nb_null");loud(true);
  auto s=nb_stream_open(48000,1,48000,.5);
  nb_sound_cmd(s,1,0);
  auto both=[](const char *sink){
    return !system(("test 2 = \"$(pactl list short sink-inputs | awk -v s=\"$(pactl list short sinks | awk '$2==\""+
      std::string(sink)+"\"{print $1}')\" '$2==s' | wc -l)\"").c_str());
  };
  wait([&]{return both("nb_null");});
  auto system_is=[&](const char *sink){assert(!system(("pactl set-default-sink "+std::string(sink)).c_str()));};
  system_is("nb_second");
  wait([&]{return has("O"+end+"nb_second"+end);});
  g_usleep(300000);
  // The microphone went along to the second.
  wait([&]{return both("nb_null");});
  system_is("nb_null");wait([&]{return has(first);});loud(true);
  nb_sound_cmd(s,6,0);
  choose(u"nb_second");loud(false);
  assert(!system(("pactl unload-module "+std::to_string(module)).c_str()));
  wait([&]{return !has(second);});loud(true);
  choose(u"");
  nb_mic_cmd(m,3);nb_sound_cmd(h,6,0);nb_services_close(bus);
}
extern "C" void test_camera(int64_t);
extern "C" {
int64_t nb_stills_open(int64_t,const uint16_t*,int,int,int);
void nb_stills_ask(int64_t,double);
int nb_stills_poll(int64_t,double*);
void nb_stills_copy(int64_t,uint8_t*);
void nb_stills_close(int64_t);
}
static void stills(){
  auto open=[](const char *s,int side,int exact){
    auto path=std::filesystem::absolute(s).u16string();
    return nb_stills_open(0,(const uint16_t*)path.data(),path.size(),side,exact);
  };
  double a[4]{};
  auto take=[&](int64_t h,double t){
    int error=-1;
    nb_stills_ask(h,t);
    wait([&]{return (error=nb_stills_poll(h,a))>=0;});
    return error;
  };
  auto h=open("apps/catalog/sunrise.mp4",8192,1);
  assert(!take(h,3.25)&&fabs(a[2]-3.25)<.05);
  assert(!take(h,1)&&a[0]==320&&a[1]==180&&fabs(a[2]-1)<.05&&fabs(a[3]-4)<.05);
  std::vector<uint8_t> bgra(320*180*4);
  nb_stills_copy(h,bgra.data());
  auto sun=&bgra[(94*320+130)*4];
  assert(sun[0]>180&&sun[1]>230&&sun[2]>240&&sun[3]==255);
  assert(!take(h,99)&&a[2]>3.9);
  nb_stills_ask(h,0);nb_stills_close(h);
  h=open("apps/catalog/sunrise.mp4",100,0);
  assert(!take(h,2)&&a[0]==100&&a[1]==56);
  nb_stills_close(h);
  // The clip is on its side, has pixels twice as wide as high and only its last
  // picture is red. Its sound is a second longer.
  uint8_t dot[16];
  auto color=[&](int red,int blue){
    nb_stills_copy(h,dot);
    fprintf(stderr,"still %gx%g at %g: %d %d %d %d\n",a[0],a[1],a[2],dot[0],dot[1],dot[2],dot[3]);
    assert(abs(dot[2]-red)<60&&abs(dot[0]-blue)<60&&dot[3]==255);
  };
  for(int exact:{0,1})for(int side:{1,2}){
    h=open("tests/video/end.mp4",side,exact);
    for(double t:{1.,1.5,99.,0.}){
      assert(!take(h,t)&&a[0]==1&&a[1]==side&&fabs(a[3]-2)<.1);
      color(t?255:0,t?0:255);
    }
    nb_stills_close(h);
    h=open("tests/video/end.mp4",8192,exact);
    assert(!take(h,1.5));
    // GStreamer keeps the height when it makes the pixels square.
    assert(a[0]==18&&a[1]==64&&a[2]>.9&&a[2]<=1);
    nb_stills_close(h);
    h=open("apps/catalog/sunrise.mp4",side,exact);
    assert(!take(h,99)&&a[0]==side&&a[1]==1&&a[2]>3.9);
    nb_stills_close(h);
  }
  // Half of a red on black.
  h=open("tests/video/clear.mov",2,1);
  assert(!take(h,0));color(127,0);
  nb_stills_close(h);
  h=open("scripts/test_linux_media.sh",100,0);
  assert(take(h,0)==5);
  nb_stills_close(h);
}
static void video(){
  int64_t app=nb_host_app_create();
  assert(app);
  auto open=[&](const char *s){
    auto path=std::filesystem::absolute(s).u16string();
    return nb_video_open(app,(const uint16_t*)path.data(),path.size());
  };
  double a[8]{};
  auto h=open("scripts/test_linux_media.sh");
  wait([&]{return nb_video_sample(h,a)==5;});
  nb_video_close(h);
  h=open("apps/catalog/sunrise.mp4");
  auto ready=[&]{
    if(!nb_video_changed(h,0))return false;
    int error=nb_video_sample(h,a);
    if(error)fprintf(stderr,"video error=%d\n",error);
    assert(!error);
    return a[5]==1;
  };
  wait(ready);
  assert(a[0]==320&&a[1]==180&&a[3]>3.9);
  uint32_t ref[2];
  assert(nb_host_surface_create(app,320,180,NB_SURFACE_STORAGE_SHARED,ref));
  auto place=[&]{
    auto before=nb_host_surface_revision(app,ref[0],ref[1]);
    assert(!nb_video_place(h,ref[0],ref[1]+1));
    assert(nb_video_place(h,ref[0],ref[1]));
    assert(nb_host_surface_revision(app,ref[0],ref[1])==before+1);
    assert(!nb_video_place(h,ref[0],ref[1]));
  };
  place();
  assert(!nb_video_sample(h,a)&&a[5]==2);
  nb_video_seek(h,1,1);nb_video_seek(h,2,3.25);
  wait([&]{return ready()&&a[4]==2;});
  assert(fabs(a[2]-3.25)<.1);
  place();
  nb_video_control(h,1,0,1.5);
  int count=0;
  wait([&]{if(ready()){place();++count;}return a[7]!=0;});
  assert(count>1);
  nb_video_seek(h,3,0);
  wait([&]{return ready()&&a[4]==3;});
  assert(a[7]==0);place();
  nb_video_close(h);
  nb_host_surface_destroy(app,ref[0],ref[1]);
  test_camera(app);
  nb_host_app_destroy(app);
  puts("LINUX_VIDEO_PASS");
}
static void track(){
  auto open=[](std::string s){std::vector<uint16_t> u(s.begin(),s.end());return nb_track_open(0,u.data(),u.size());};
  double a[8]={};
  auto h=open("ftp://localhost/file");
  assert(nb_video_sample(h,a)==5);nb_video_close(h);
  h=open(std::filesystem::absolute("tests/sound/clip.long.flac").string());
  wait([&]{int e=nb_video_sample(h,a);assert(!e);return a[3]>5;});
  nb_video_seek(h,7,4.8);
  wait([&]{assert(!nb_video_sample(h,a));return a[4]==7;});
  assert(fabs(a[2]-4.8)<0.1);
  nb_video_control(h,1,0,1);
  wait([&]{assert(!nb_video_sample(h,a));return a[7]!=0;});
  nb_video_close(h);
}
static void panel(){
  auto image=[](){
    for(auto &f:std::filesystem::directory_iterator(getenv("XDG_RUNTIME_DIR")))
      if(f.path().filename().string().find("nativebit-cover-")==0)return f.path().string();
    return std::string();
  };
  auto publish=[](int mode,double at=0){
    uint16_t title[]={'t'};uint8_t bytes[]={1,2};
    return nb_panel_send(0,mode,title,1,title,1,bytes,2,1,at,5,0);
  };
  assert(publish(2)&128);
  auto first=image();struct stat st{};
  assert(!stat(first.c_str(),&st)&&(st.st_mode&0777)==0600);
  publish(2);
  assert(!image().empty()&&image()!=first&&access(first.c_str(),F_OK));
  auto *bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  auto call=[&](const char *iface,const char *method){
    bool done=false;
    g_dbus_connection_call(bus,g_dbus_connection_get_unique_name(bus),"/org/mpris/MediaPlayer2",
      iface,method,nullptr,nullptr,G_DBUS_CALL_FLAGS_NONE,3000,nullptr,
      [](GObject *o,GAsyncResult *r,void *d){
        auto v=g_dbus_connection_call_finish(G_DBUS_CONNECTION(o),r,nullptr);
        assert(v);g_variant_unref(v);*static_cast<bool*>(d)=true;
      },&done);
    wait([&]{return done;});
  };
  call("org.mpris.MediaPlayer2.Player","Play");assert(nb_panel_poll()==-1);
  // A player has to have these, and here they do nothing.
  call("org.mpris.MediaPlayer2","Raise");call("org.mpris.MediaPlayer2","Quit");assert(nb_panel_poll()==-64);
  std::vector<gint64> jumps;
  auto heard=g_dbus_connection_signal_subscribe(bus,nullptr,"org.mpris.MediaPlayer2.Player","Seeked",
    "/org/mpris/MediaPlayer2",nullptr,G_DBUS_SIGNAL_FLAGS_NONE,
    [](GDBusConnection*,const char*,const char*,const char*,const char*,GVariant *v,void *d){
      gint64 at;g_variant_get(v,"(x)",&at);static_cast<std::vector<gint64>*>(d)->push_back(at);
    },&jumps,nullptr);
  publish(1,0.5);publish(1,3);publish(1,3);publish(1,1);
  wait([&]{return jumps.size()>=2;});
  assert((jumps==std::vector<gint64>{3000000,1000000}));
  g_dbus_connection_signal_unsubscribe(bus,heard);
  publish(0);assert(image().empty());g_object_unref(bus);
}
extern "C" void test_devices();
#include "../../../../tests/sound/samples_test.h"
#include "../../../../tests/sound/stream_test.h"
int main(){
  test_samples(); test_stream_ring(); if(getenv("NB_PCM_ONLY"))return 0;
  assert(getenv("NB_PRIVATE_AUDIO")&&!strcmp(getenv("PULSE_SINK"),"nb_null"));
  if(getenv("NB_NO_MEDIA_SERVER")){
    auto mix=nb_sound_new();
    nb_sound_cmd(mix,1,0);
    wait([&]{return nb_sound_cmd(mix,0,0)==4;});
    nb_sound_cmd(mix,6,0);
    auto path=std::filesystem::absolute("apps/catalog/sunrise.mp4").u16string();
    auto h=nb_video_open(0,(const uint16_t*)path.data(),path.size());
    double a[8]{};
    wait([&]{return nb_video_sample(h,a)==3;});
    nb_video_close(h);
    puts("LINUX_MISSING_MEDIA_PASS");return 0;
  }
  test_devices();outputs();monitor();track();panel();video();stills();puts("LINUX_MEDIA_PASS");
}
