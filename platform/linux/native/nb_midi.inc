#include <chrono>
#include <cstring>
#include <vector>
#include <sound/asequencer.h>
#include <poll.h>
#include <sys/eventfd.h>
#include <sys/file.h>
#include <termios.h>
#include <dirent.h>
extern "C" void nb_panel_wake(int64_t app){nb_services_wake(app);}
namespace linux_hw {
#include "../../common/nb_hardware.h"
#if __has_include("../../common/nb_serial.h")
#include "../../common/nb_serial.h"
#endif
namespace {
struct Alsa:media::Library {
  Alsa():Library("libasound.so.2"){}
  NB_FN(snd_seq_open,int,void**,const char*,int,int);
  NB_FN(snd_seq_close,int,void*);
  NB_FN(snd_seq_client_id,int,void*);
  NB_FN(snd_seq_set_client_name,int,void*,const char*);
  NB_FN(snd_seq_create_simple_port,int,void*,const char*,unsigned,unsigned);
  NB_FN(snd_seq_connect_from,int,void*,int,int,int);
  NB_FN(snd_seq_poll_descriptors,int,void*,pollfd*,unsigned,short);
  NB_FN(snd_seq_event_input,int,void*,snd_seq_event**);
  NB_FN(snd_seq_event_output_direct,int,void*,snd_seq_event*);
  NB_FN(snd_seq_client_info_malloc,int,void**);
  NB_FN(snd_seq_client_info_free,void,void*);
  NB_FN(snd_seq_client_info_set_client,void,void*,int);
  NB_FN(snd_seq_client_info_get_client,int,void*);
  NB_FN(snd_seq_query_next_client,int,void*,void*);
  NB_FN(snd_seq_port_info_malloc,int,void**);
  NB_FN(snd_seq_port_info_free,void,void*);
  NB_FN(snd_seq_port_info_set_client,void,void*,int);
  NB_FN(snd_seq_port_info_set_port,void,void*,int);
  NB_FN(snd_seq_port_info_get_addr,const snd_seq_addr*,void*);
  NB_FN(snd_seq_port_info_get_name,const char*,void*);
  NB_FN(snd_seq_port_info_get_capability,unsigned,void*);
  NB_FN(snd_seq_query_next_port,int,void*,void*);
  NB_FN(snd_midi_event_new,int,size_t,void**);
  NB_FN(snd_midi_event_free,void,void*);
  NB_FN(snd_midi_event_no_status,void,void*,int);
  NB_FN(snd_midi_event_reset_encode,void,void*);
  NB_FN(snd_midi_event_encode,long,void*,const uint8_t*,long,snd_seq_event*);
  NB_FN(snd_midi_event_decode,long,void*,uint8_t*,long,const snd_seq_event*);
};
static Alsa &alsa(){static Alsa api;return api;}
static bool same(snd_seq_addr a,snd_seq_addr b){return a.client==b.client&&a.port==b.port;}
struct Midi:Device {
  Alsa &a=alsa();
  void *seq=nullptr,*codec=nullptr,*ci=nullptr,*pi=nullptr;
  int local=-1,signal=-1,direction=0;
  bool sysex=false,stop=false;
  snd_seq_addr selected{};
  pollfd fds[2]{};
  std::thread thread;
  std::mutex mutex;
  std::multimap<Clock::time_point,Data> pending;
  std::map<std::string,snd_seq_addr> ports;
  std::string names;
  ~Midi(){
    if(codec)a.snd_midi_event_free(codec);
    if(ci)a.snd_seq_client_info_free(ci);
    if(pi)a.snd_seq_port_info_free(pi);
    if(seq)a.snd_seq_close(seq);
    if(signal>=0)::close(signal);
  }
  void refresh(){
    names.clear();ports.clear();
    a.snd_seq_client_info_set_client(ci,-1);
    while(!a.snd_seq_query_next_client(seq,ci)){
      int id=a.snd_seq_client_info_get_client(ci);
      if(!id||id==a.snd_seq_client_id(seq))continue;
      a.snd_seq_port_info_set_client(pi,id);a.snd_seq_port_info_set_port(pi,-1);
      while(!a.snd_seq_query_next_port(seq,pi)){
        auto addr=*a.snd_seq_port_info_get_addr(pi);
        auto caps=a.snd_seq_port_info_get_capability(pi);
        if(caps&SNDRV_SEQ_PORT_CAP_NO_EXPORT)continue;
        char *s=g_utf8_make_valid(a.snd_seq_port_info_get_name(pi),-1);
        g_strdelimit(s,"\t\r\n",' ');
        for(int i=0;i<2;++i){
          auto required=(SNDRV_SEQ_PORT_CAP_READ|SNDRV_SEQ_PORT_CAP_SUBS_READ)<<i;
          if((caps&required)!=unsigned(required))continue;
          auto key=(i?"O":"I")+std::to_string(id)+":"+std::to_string(addr.port);
          ports[key]=addr;names+=key+"\t"+s+"\n";
        }
        g_free(s);
      }
    }
    push(1);
  }
  std::string list() override {std::lock_guard g(mutex);return names;}
  bool start(bool allow){
    sysex=allow;
    if(!a.ok)return false;
    int result=a.snd_seq_open(&seq,"default",3,1);
    if(result==-EACCES){push(-2);stop=true;return true;}
    if(result<0)return false;
    a.snd_seq_set_client_name(seq,"NativeBit");
    local=a.snd_seq_create_simple_port(seq,"MIDI",99,SNDRV_SEQ_PORT_TYPE_MIDI_GENERIC|SNDRV_SEQ_PORT_TYPE_APPLICATION);
    if(local<0||a.snd_seq_connect_from(seq,local,0,1)<0||a.snd_seq_poll_descriptors(seq,fds,1,POLLIN)!=1||
       a.snd_seq_client_info_malloc(&ci)||a.snd_seq_port_info_malloc(&pi)||
       a.snd_midi_event_new(65536,&codec)||(signal=eventfd(0,EFD_NONBLOCK|EFD_CLOEXEC))<0)return false;
    a.snd_midi_event_no_status(codec,1);
    fds[1]={signal,POLLIN,0};refresh();
    thread=std::thread([this]{run();});return true;
  }
  bool send(int op,const Data &b,double ms) override {
    std::lock_guard g(mutex);
    if(stop||b.empty())return false;
    if(op==1||op==2){
      auto i=ports.find((op==1?"I":"O")+std::string(b.begin(),b.end()));
      if(direction||i==ports.end())return false;
      selected=i->second;
      if(op==1&&a.snd_seq_connect_from(seq,local,selected.client,selected.port)<0){push(-2);return true;}
      direction=op;push(2);return true;
    }
    if(op||direction!=2||(!sysex&&b[0]==0xf0)||pending.size()>=256)return false;
    pending.emplace(Clock::now()+std::chrono::microseconds(int64_t(ms*1000)),b);
    eventfd_write(signal,1);return true;
  }
  bool output(const Data &b){
    snd_seq_event e{};a.snd_midi_event_reset_encode(codec);
    if(a.snd_midi_event_encode(codec,b.data(),b.size(),&e)!=long(b.size())||e.type==SNDRV_SEQ_EVENT_NONE)return false;
    e.source.port=local;e.dest=selected;e.queue=SNDRV_SEQ_QUEUE_DIRECT;
    return a.snd_seq_event_output_direct(seq,&e)>=0;
  }
  void receive(snd_seq_event &e){
    if(!e.source.client){
      if(e.type>=SNDRV_SEQ_EVENT_CLIENT_START&&e.type<=SNDRV_SEQ_EVENT_PORT_CHANGE){
        if(direction&&((e.type==SNDRV_SEQ_EVENT_PORT_EXIT&&same(e.data.addr,selected))||
          (e.type==SNDRV_SEQ_EVENT_CLIENT_EXIT&&e.data.addr.client==selected.client))){
          direction=0;pending.clear();push(-1);
        }
        refresh();
      }
    }else if(direction==1&&same(e.source,selected)&&(sysex||e.type!=SNDRV_SEQ_EVENT_SYSEX)){
      auto t=Clock::now();uint8_t b[65536];
      auto n=a.snd_midi_event_decode(codec,b,sizeof b,&e);
      if(n>0)push(3,Data(b,b+n),t);
    }
  }
  void run(){
    for(;;){
      int timeout=-1;
      {
        std::lock_guard g(mutex);
        if(stop)return;
        while(!pending.empty()){
          auto i=pending.begin();auto wait=i->first-Clock::now();
          if(wait>Clock::duration::zero()){timeout=std::chrono::ceil<std::chrono::milliseconds>(wait).count();break;}
          if(!output(i->second)){direction=0;pending.clear();push(-1);break;}
          pending.erase(i);
        }
      }
      int r=poll(fds,2,timeout);
      if(r<0&&errno==EINTR)continue;
      if(r<0||(fds[0].revents&(POLLERR|POLLHUP|POLLNVAL))){push(-1);return;}
      if(fds[1].revents){eventfd_t v;eventfd_read(signal,&v);}
      if(fds[0].revents&POLLIN){
        std::lock_guard g(mutex);
        snd_seq_event *e;
        while((r=a.snd_seq_event_input(seq,&e))>=0){receive(*e);if(!r)break;}
        if(r==-ENOSPC){std::lock_guard guard(lock);++lost;if(app)nb_panel_wake(app);}
      }
    }
  }
  void close(int mask) override {
    {std::lock_guard g(mutex);stop=true;pending.clear();}
    if(!thread.joinable())return;
    eventfd_write(signal,1);thread.join();
    if(direction==2)for(int i=0;i<16;++i)if(mask&(1<<i))output({uint8_t(0xb0+i),123,0});
  }
};
HwLink hardware(int k,const std::u16string&,int){
#if __has_include("../../common/nb_serial.h")
  if(k==3)return serialPorts();
#endif
  if(k!=1&&k!=2)return {};
  auto m=std::make_shared<Midi>();
  if(m->start(k==2))return m;
  return {};
}
}
}
