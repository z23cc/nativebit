namespace media {
using Callback=void(*)(size_t,size_t,int);
struct SPD { Callback begin,end,cancel; };
struct Speaker { char *name,*language,*variant; };
struct Dispatcher:Library {
  Dispatcher():Library("libspeechd.so.2"){}
  NB_FN(spd_open2,SPD*,const char*,const char*,const char*,int,void*,int,char**);
  NB_FN(spd_close,void,SPD*);
  NB_FN(spd_say,int,SPD*,int,const char*);
  NB_FN(spd_pause,int,SPD*);
  NB_FN(spd_resume,int,SPD*);
  NB_FN(spd_cancel,int,SPD*);
  NB_FN(spd_set_voice_rate,int,SPD*,int);
  NB_FN(spd_set_voice_pitch,int,SPD*,int);
  NB_FN(spd_set_volume,int,SPD*,int);
  NB_FN(spd_set_notification_on,int,SPD*,int);
  NB_FN(spd_set_synthesis_voice,int,SPD*,const char*);
  NB_FN(spd_list_synthesis_voices,Speaker**,SPD*);
  NB_FN(free_spd_voices,void,Speaker**);
  std::mutex mutex,single;
  std::atomic<bool> finished{false},reading{false};
  std::vector<std::vector<uint16_t>> voices;
};
static Dispatcher &speech(){static auto d=new Dispatcher;return *d;}
struct Utterance {
  std::atomic<int> state{0},cmd{0};
  void run(std::string text,std::string voice,double r,double p,double v){
    auto &d=speech();
    // libspeechd callbacks have no user data. Only one live connection owns them.
    std::lock_guard<std::mutex> serial(d.single);
    if(cmd==3)return;
    auto c=d.spd_open2("NativeBit","speech",nullptr,1,nullptr,1,nullptr);
    if(!c){state=-2;return;}
    d.finished=false;
    c->end=c->cancel=[](size_t,size_t,int){speech().finished=true;};
    auto scale=[](double x){return int((x-1)*(x<1?200:100));};
    if(d.spd_set_notification_on(c,2)<0||d.spd_set_notification_on(c,8)<0||
       (!voice.empty()&&d.spd_set_synthesis_voice(c,voice.c_str())<0)||
       d.spd_set_voice_rate(c,scale(r))<0||d.spd_set_voice_pitch(c,scale(p))<0||
       d.spd_set_volume(c,int(200*v-100))<0||cmd==3||d.spd_say(c,3,text.c_str())<0)state=-2;
    bool paused=false;
    while(!state&&!d.finished){
      int want=cmd;
      if(want==3){d.spd_cancel(c);break;}
      if((want==1)!=paused){
        paused=want==1;
        if((paused?d.spd_pause:d.spd_resume)(c)<0)state=-2;
      }
      g_usleep(10000);
    }
    d.spd_close(c);if(!state)state=-1;
  }
};
using SpeechHandle=std::shared_ptr<Utterance>;
}
extern "C" int nb_speaker(int i,uint16_t *b){
  auto &d=media::speech();
  if(!d.ok)return 0;
  std::lock_guard<std::mutex> lock(d.mutex);
  if(!i&&d.voices.empty()&&!d.reading.exchange(true))std::thread([&d]{
    auto c=d.spd_open2("NativeBit","voices",nullptr,1,nullptr,1,nullptr);
    if(c){
      if(auto list=d.spd_list_synthesis_voices(c)){
        std::lock_guard<std::mutex> l(d.mutex);
        for(auto it=list;*it;++it){
          std::string name=(*it)->name;
          auto s=utf16((name+"\t"+name+"\t"+((*it)->language?(*it)->language:"")).c_str());
          if(s.size()<=2048)d.voices.push_back(s);
        }
        d.free_spd_voices(list);
      }
      d.spd_close(c);
    }
    d.reading=false;
  }).detach();
  if(size_t(i)>=d.voices.size())return 0;
  auto &s=d.voices[i];memcpy(b,s.data(),2*s.size());return s.size();
}
extern "C" int64_t nb_say(const uint16_t *t,int n,const uint16_t *id,int m,double r,double p,double v){
  if(!media::speech().ok)return 0;
  auto h=new media::SpeechHandle(std::make_shared<media::Utterance>());
  std::thread(&media::Utterance::run,*h,utf8(t,n),utf8(id,m),r,p,v).detach();return int64_t(h);
}
extern "C" int nb_speech_cmd(int64_t h,int op){
  if(!h)return media::speech().ok?3:0;
  auto p=reinterpret_cast<media::SpeechHandle*>(h);
  if(!op)return (*p)->state;
  (*p)->cmd=op;if(op==3)delete p;return 1;
}
