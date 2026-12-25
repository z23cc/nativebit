// Optional libraries use their stable C ABI. Resolve a whole family before its first call.
#include <dlfcn.h>
#include <thread>
#include <condition_variable>
#include <algorithm>
#include <mutex>
#include "../../common/nb_samples.h"
#include "../../common/nb_stream.h"
namespace media {
struct Library {
  void *lib;
  bool ok;
  explicit Library(const char *name):lib(dlopen(name,RTLD_NOW|RTLD_LOCAL)),ok(lib!=nullptr){}
  void *get(const char *name) {
    auto p=lib?dlsym(lib,name):nullptr;
    if(!p) ok=false;
    return p;
  }
};
#define NB_FN(name,r,...) r (*name)(__VA_ARGS__)=reinterpret_cast<decltype(name)>(get(#name))
struct Pulse:Library {
  Pulse():Library("libpulse-simple.so.0"){}
  NB_FN(pa_simple_new,void*,const char*,const char*,int,const char*,const char*,const void*,const void*,const void*,int*);
  NB_FN(pa_simple_read,int,void*,void*,size_t,int*);
  NB_FN(pa_simple_write,int,void*,const void*,size_t,int*);
  NB_FN(pa_simple_free,void,void*);
  void *open(bool input,StreamRing *r=nullptr) {
    struct {int format; uint32_t rate; uint8_t channels;} spec{3,48000,uint8_t(input?1:2)};
    uint32_t attr[]={UINT32_MAX,7680,0,1920,960};
    if(r){
      spec={5,uint32_t(r->rate),uint8_t(r->channels)};
      attr[1]=r->rate/25*r->channels*4; attr[3]=attr[1]/4;
    }
    auto start=[&](const char *device){
      return pa_simple_new(nullptr,"NativeBit",input?2:1,device,input?"Record":r?"Stream":"Clips",&spec,nullptr,attr,nullptr);
    };
    if(!ok)return nullptr;
    auto name=input?std::string():output();
    void *chosen=name.empty()?nullptr:start(name.c_str());
    return chosen?chosen:start(nullptr);
  }
  static std::string output();
};
static Pulse &pulse(){static Pulse p; return p;}
// A thread of its own keeps the list of devices. It stays until the process ends.
struct Devices:Library {
  Devices():Library("libpulse.so.0"){}
  NB_FN(pa_mainloop_new,void*,void);
  NB_FN(pa_mainloop_get_api,void*,void*);
  NB_FN(pa_mainloop_iterate,int,void*,int,int*);
  NB_FN(pa_mainloop_free,void,void*);
  NB_FN(pa_context_new,void*,void*,const char*);
  NB_FN(pa_context_connect,int,void*,const char*,int,const void*);
  NB_FN(pa_context_get_state,int,const void*);
  NB_FN(pa_context_unref,void,void*);
  NB_FN(pa_context_set_subscribe_callback,void,void*,void(*)(void*,int,uint32_t,void*),void*);
  NB_FN(pa_context_subscribe,void*,void*,int,void*,void*);
  struct Info {const char *name; uint32_t index; const char *label;};
  struct Server {const char *user,*host,*version,*name; int format; uint32_t rate; uint8_t channels; const char *sink,*source;};
  NB_FN(pa_context_get_server_info,void*,void*,void(*)(void*,const Server*,void*),void*);
  NB_FN(pa_context_get_sink_info_list,void*,void*,void(*)(void*,const Info*,int,void*),void*);
  NB_FN(pa_context_get_source_info_list,void*,void*,void(*)(void*,const Info*,int,void*),void*);
  NB_FN(pa_operation_unref,void,void*);
  std::mutex mutex;
  std::string text,chosen,output; // The output is empty for that of the system.
  std::vector<std::pair<int64_t,int>> waiting;
  std::atomic<int> turn{0}; // Counts the changes of the output.
  bool started=false;
  // Only the thread uses these.
  std::string next,sink,source,system;
  bool stale=false,busy=false;
  void follow(){
    const std::string end(1,'\0');
    auto listed=[&](char kind){return (end+text).find(end+kind+end+chosen+end)!=std::string::npos;};
    auto now=listed('o')||listed('O')?chosen:"";
    if(now!=output){output=now;++turn;}
  }
  void publish(){
    decltype(waiting) all;
    {
      std::lock_guard<std::mutex> lock(mutex);
      busy=false;
      if(next==text)return;
      text=next;follow();all.swap(waiting);
      // PulseAudio takes what plays on the old default along, also what was opened there by name.
      if(system!=sink){system=sink;if(!output.empty())++turn;}
    }
    for(auto &w:all)nb_services_done(w.first,w.second,0);
  }
  void add(const Info *i,char kind,const std::string &system){
    if(system==i->name)kind-=32;
    for(auto part:{std::string(1,kind),std::string(i->name),std::string(i->label?i->label:"")})(next+=part)+='\0';
  }
  void ask(void *context){
    stale=false;busy=true;next.clear();
    auto drop=[&](void *op){if(op)pa_operation_unref(op);};
    drop(pa_context_get_server_info(context,[](void*,const Server *i,void *p){
      auto d=static_cast<Devices*>(p);
      d->sink=i&&i->sink?i->sink:"";d->source=i&&i->source?i->source:"";
    },this));
    drop(pa_context_get_sink_info_list(context,[](void*,const Info *i,int end,void *p){
      auto d=static_cast<Devices*>(p);if(!end)d->add(i,'o',d->sink);
    },this));
    drop(pa_context_get_source_info_list(context,[](void*,const Info *i,int end,void *p){
      auto d=static_cast<Devices*>(p);
      if(end)d->publish();
      else if(!g_str_has_suffix(i->name,".monitor"))d->add(i,'i',d->source);
    },this));
  }
  void run(){
    for(;;){
      auto loop=pa_mainloop_new();
      auto context=pa_context_new(pa_mainloop_get_api(loop),"NativeBit");
      pa_context_set_subscribe_callback(context,[](void*,int,uint32_t,void *p){static_cast<Devices*>(p)->stale=true;},this);
      bool ready=false;
      // Starts no server, but waits for one.
      int state=pa_context_connect(context,nullptr,1|2,nullptr)<0?5:1;
      while(state<5&&pa_mainloop_iterate(loop,1,nullptr)>=0){
        state=pa_context_get_state(context);
        if(state!=4)continue;
        if(!ready){
          ready=stale=true;busy=false;
          if(auto op=pa_context_subscribe(context,1|2|128,nullptr,nullptr))pa_operation_unref(op);
        }
        if(stale&&!busy)ask(context);
      }
      pa_context_unref(context);pa_mainloop_free(loop);
      next.clear();publish();
      std::this_thread::sleep_for(std::chrono::seconds(5));
    }
  }
};
static Devices &devices(){static auto d=new Devices; return *d;}
std::string Pulse::output(){auto &d=devices();std::lock_guard<std::mutex> lock(d.mutex);return d.output;}
struct Source {
  std::vector<uint8_t> b;
  int64_t at=0;
  NBReader *input=nullptr;
  static int64_t length(void *p){auto s=static_cast<Source*>(p); return s->input?s->input->size:int64_t(s->b.size());}
  static int64_t tell(void *p){return static_cast<Source*>(p)->at;}
  static int64_t seek(int64_t off,int whence,void *p) {
    auto base=whence==SEEK_END?length(p):whence==SEEK_CUR?tell(p):0;
    if(off < -base || off>length(p)-base)return -1;
    return static_cast<Source*>(p)->at=base+off;
  }
  static int64_t read(void *d,int64_t n,void *p) {
    auto &s=*static_cast<Source*>(p);
    n=std::clamp<int64_t>(n,0,length(p)-s.at);
    memcpy(d,(s.input?s.input->bytes:s.b.data())+s.at,n); s.at+=n; return n;
  }
};
struct Snd:Library {
  Snd():Library("libsndfile.so.1"){}
  NB_FN(sf_open_virtual,void*,const void*,int,void*,void*);
  NB_FN(sf_readf_short,int64_t,void*,int16_t*,int64_t);
  NB_FN(sf_error,int,void*);
  NB_FN(sf_close,int,void*);
  NB_FN(sf_readf_float,int64_t,void*,float*,int64_t);
};
struct Clip {
  int channels=0,hz=0,frames=0;
  std::vector<float> data;
  int decode(Source &src) {
    static Snd api;
    if(!api.ok)return -1;
    struct {decltype(&Source::length) len; decltype(&Source::seek) seek; decltype(&Source::read) read,write; decltype(&Source::tell) tell;}
      io{Source::length,Source::seek,Source::read,nullptr,Source::tell};
    struct {int64_t frames; int rate,ch,format,sections,seekable;} info{};
    auto file=api.sf_open_virtual(&io,0x10,&info,&src);
    if(!file)return -1;
    channels=info.ch; hz=info.rate;
    if(auto r=src.input){
      int result=-1;
      if(hz>0 && channels>0 && channels<=8){
        r->hz=hz;r->channels=channels;r->total=info.frames;
        int16_t block[NB_PCM_BLOCK*8];
        result=-3;
        while(auto n=api.sf_readf_short(file,block,NB_PCM_BLOCK)){
          if(n<0 || !pcm_offer(r,block,int(n))) break;
          result=-4;
        }
        if(api.sf_error(file))result=-3;
      }
      api.sf_close(file);
      return result;
    }
    if(hz>=8000 && hz<=48000 && (channels==1 || channels==2)){
      data.resize((5*hz+1)*channels);
      frames=api.sf_readf_float(file,data.data(),5*hz+1);
      if(frames<0)frames=0;
      data.resize(frames*channels);
      data.shrink_to_fit();
    } else frames=-1;
    api.sf_close(file);
    return frames<=0?-1:frames>5*hz?-2:frames;
  }
};
struct Voice {
  int key=0;
  double cursor=0,gain=0,rate=1,pan=0;
  bool loop=false;
};
struct Mixer {
  std::mutex mutex;
  std::condition_variable cv;
  std::map<int,Clip> bank;
  Voice voices[16];
  int state=0,frames=0,format=0,loading=0;
  bool track=false,quit=false,reopen=false;
  int rest=3000;
  StreamRing *ring=nullptr; // Plays in place of the voices.
  ~Mixer(){stream_free(ring);}
  void run() {
    void *sink=nullptr;
    std::unique_lock<std::mutex> lock(mutex);
    int idle=0,turn=0;
    while(!quit){
      if(!sink){
        auto go=[&]{return quit||state==1||reopen;};
        // A stream looks for a server again, clips are played again.
        if(ring&&state==4)cv.wait_for(lock,std::chrono::seconds(1),go);
        else cv.wait(lock,go);
        if(quit)break;
        turn=devices().turn;
        lock.unlock(); sink=pulse().open(false,ring); lock.lock();
        reopen=false;
        if(!sink)for(auto &v:voices)v.key=0;
        state=sink?2:4; idle=0; continue;
      }
      float mix[960]={};
      bool busy=track;
      for(auto &v:voices)if(v.key){
        busy=true;
        auto &c=bank.at(v.key);
        for(int i=0;i<960;i+=2){
          int j=int(v.cursor)*c.channels;
          mix[i]+=c.data[j]*v.gain*std::min(1.,1-v.pan);
          mix[i+1]+=c.data[j+c.channels-1]*v.gain*std::min(1.,1+v.pan);
          v.cursor+=v.rate*c.hz/48000;
          if(v.cursor>=c.frames){
            if(!v.loop){v.key=0;break;}
            v.cursor=fmod(v.cursor,c.frames);
          }
        }
      }
      idle=busy?0:idle+1;
      if(idle>=rest){
        state=3;lock.unlock();pulse().pa_simple_free(sink);sink=nullptr;lock.lock();continue;
      }
      lock.unlock();
      int16_t pcm[960];
      float block[1920];
      const void *data=pcm;
      size_t size=sizeof pcm;
      if(ring){
        int c=ring->channels,n=ring->rate/100;
        stream_pull(ring,block,c>1?block+1:nullptr,c,n);
        data=block;size=n*c*sizeof(float);
      }else for(int i=0;i<960;++i)pcm[i]=int16_t(std::clamp(mix[i],-1.f,1.f)*32767);
      bool failed=pulse().pa_simple_write(sink,data,size,nullptr)<0;
      lock.lock();
      // The voices go on at another output, also when the chosen one is gone.
      bool moved=turn!=devices().turn||(failed&&!Pulse::output().empty());
      if(failed||moved){
        state=moved?1:4;if(!moved)for(auto &v:voices)v.key=0;
        lock.unlock();pulse().pa_simple_free(sink);sink=nullptr;lock.lock();
      }
    }
    lock.unlock();if(sink)pulse().pa_simple_free(sink);
  }
  void enable(){if(state!=2){if(state==3)reopen=true;else state=1;cv.notify_one();}}
};
using MixHandle=std::shared_ptr<Mixer>;
struct Capture {
  std::mutex mutex;
  std::deque<int16_t> queue;
  int state=1;
  void run(int limit){
    auto *src=pulse().open(true);
    std::unique_lock<std::mutex> lock(mutex);
    if(state==1)state=src?2:6;
    while(state==2){
      int16_t data[480];
      int n=limit>0?std::min(limit,480):480;
      lock.unlock();
      int r=pulse().pa_simple_read(src,data,n*2,nullptr);
      lock.lock();
      if(state!=2)break;
      if(r<0){state=6;break;}
      if(queue.size()+n>480000){state=5;break;}
      queue.insert(queue.end(),data,data+n);
      if(limit>0 && !(limit-=n))state=3;
    }
    lock.unlock();if(src)pulse().pa_simple_free(src);
  }
};
using MicHandle=std::shared_ptr<Capture>;
}
extern "C" int nb_sound_devices(uint8_t *out,int cap){
  auto &d=media::devices();
  std::lock_guard<std::mutex> lock(d.mutex);
  if(d.ok&&!d.started){d.started=true;std::thread([&d]{d.run();}).detach();}
  int n=std::min(int(d.text.size()),cap);
  memcpy(out,d.text.data(),n);return n;
}
extern "C" void nb_sound_watch(int64_t bus,int32_t ticket){
  auto &d=media::devices();
  nb_services_hold(bus);
  std::lock_guard<std::mutex> lock(d.mutex);d.waiting.emplace_back(bus,ticket);
}
extern "C" void nb_sound_choose(const uint16_t *id,int n){
  auto &d=media::devices();
  g_autofree char *name=g_utf16_to_utf8(id,n,nullptr,nullptr,nullptr);
  std::lock_guard<std::mutex> lock(d.mutex);d.chosen=name?name:"";d.follow();
}
static int64_t new_mixer(StreamRing *ring){
  auto h=new media::MixHandle(std::make_shared<media::Mixer>());
  (*h)->ring=ring;
  std::thread([m=*h]{m->run();}).detach();return int64_t(h);
}
static StreamRing *stream_of(int64_t h){return (*reinterpret_cast<media::MixHandle*>(h))->ring;}
extern "C" int64_t nb_sound_new(){return new_mixer(nullptr);}
extern "C" int64_t nb_stream_open(int rate,int channels,int frames,double gain){
  auto *r=stream_new(rate,channels,frames,gain);
  return r?new_mixer(r):0;
}
extern "C" int nb_stream_cmd(int64_t h,int op,int arg){return stream_cmd(stream_of(h),op,arg);}
extern "C" void nb_stream_gain(int64_t h,double gain){stream_of(h)->gain=float(gain);}
extern "C" void nb_stream_write(int64_t h,const float *samples,int frames){stream_write(stream_of(h),samples,frames);}
extern "C" int nb_sound_cmd(int64_t h,int op,int arg){
  auto p=reinterpret_cast<media::MixHandle*>(h);
  auto m=*p; std::lock_guard<std::mutex> lock(m->mutex);
  switch(op){
    case 0:return m->loading?1:m->state;
    case 1:m->enable();break;
    case 2:return m->voices[arg].key!=0;
    case 3:m->voices[arg].key=0;break;
    case 4:
      for(auto &v:m->voices)if(v.key==arg)v.key=0;
      m->bank.erase(arg);if(m->loading==arg)m->loading=0;break;
    case 5:m->track=arg;break;
    case 6:m->quit=true;m->cv.notify_one();delete p;break;
#ifdef NB_LINUX_TEST
    case 99:m->rest=arg;break;
#endif
    case 8:return m->frames;
    case 9:return m->format;
  }
  return 0;
}
extern "C" int nb_sound_upload(int64_t h,int key,const uint8_t *b,int off,int n,int ch,int hz){
  auto m=*reinterpret_cast<media::MixHandle*>(h);
  std::lock_guard<std::mutex> l(m->mutex);
  if(m->loading||n<=0)return 0;
  if(off<0){
    m->loading=key;
    std::thread([m,key,src=media::Source{{b,b+n}}]()mutable{
      media::Clip c; int frames=c.decode(src);
      std::lock_guard<std::mutex> l(m->mutex);
      if(m->loading!=key||m->quit)return;
      m->loading=0;m->frames=frames;m->format=c.hz*2+c.channels-1;
      if(frames>0)m->bank[key]=std::move(c);
    }).detach();
  }else{
    media::Clip c{ch,hz,n,{}};
    for(int i=0;i<n*ch;++i){int16_t x; memcpy(&x,b+off+i*2,2);c.data.push_back(x/32768.f);}
    m->bank[key]=std::move(c);
  }
  return 1;
}
extern "C" int nb_sound_play(int64_t h,int i,int key,double gain,double rate,double pan,int loop){
  auto m=*reinterpret_cast<media::MixHandle*>(h);
  std::lock_guard<std::mutex> l(m->mutex);
  if(!key){m->voices[i].gain=gain;return 1;}
  if(!m->bank.count(key)||m->state<2||m->state>3)return 0;
  m->voices[i]={key,0,gain,rate,pan,bool(loop)};m->enable();return 1;
}
extern "C" int nb_mic_permission(){return media::pulse().ok?0:3;}
extern "C" int64_t nb_mic_open(int limit){
  auto h=new media::MicHandle(std::make_shared<media::Capture>());
  std::thread([m=*h,limit]{m->run(limit);}).detach();return int64_t(h);
}
extern "C" int nb_mic_cmd(int64_t h,int op){
  auto p=reinterpret_cast<media::MicHandle*>(h);
  auto m=*p;std::lock_guard<std::mutex> l(m->mutex);
  if(!op)return m->state;
  if(op==1)return 48000;
  if(m->state<=2)m->state=3;
  if(op==3)delete p;
  return 0;
}
extern "C" int nb_mic_pull(int64_t h,uint8_t *out,int n){
  auto m=*reinterpret_cast<media::MicHandle*>(h);
  std::lock_guard<std::mutex> l(m->mutex);
  if(!n)return std::min<size_t>(m->queue.size(),4096);
  int i=0;
  while(i<n&&!m->queue.empty()){memcpy(out+2*i++,&m->queue.front(),2);m->queue.pop_front();}
  return i;
}

static int pcm_decode(NBReader *r) {
  media::Source src{};
  src.input=r;
  return media::Clip{}.decode(src);
}
