namespace media {
struct Gst:Library {
  Gst():Library("libgstreamer-1.0.so.0"){ok=ok&&gst_init_check(nullptr,nullptr,nullptr);}
  NB_FN(gst_init_check,int,int*,char***,GError**);
  NB_FN(gst_element_factory_make,void*,const char*,const char*);
  NB_FN(gst_element_get_bus,void*,void*);
  NB_FN(gst_bus_add_signal_watch,void,void*);
  NB_FN(gst_bus_remove_signal_watch,void,void*);
  NB_FN(gst_message_parse_error,void,void*,GError**,char**);
  NB_FN(gst_message_parse_buffering,void,void*,int*);
  NB_FN(gst_element_set_state,int,void*,int);
  NB_FN(gst_element_query_position,int,void*,int,int64_t*);
  NB_FN(gst_element_query_duration,int,void*,int,int64_t*);
  NB_FN(gst_element_seek,int,void*,double,int,int,int,int64_t,int,int64_t);
};
static Gst &gst(){static Gst api;return api;}
// GstVideoMeta's public ABI through the plane strides. BGRA uses plane zero.
struct PlaneInfo {
  unsigned flags;
  const void *info;
  void *buffer;
  int frameFlags,format,id;
  unsigned width,height,planes;
  size_t offset[4];
  int stride[4];
};
struct VideoLib:Library {
  VideoLib():Library("libgstvideo-1.0.so.0"){}
  NB_FN(gst_buffer_get_video_meta,PlaneInfo*,void*);
};
struct AppSink:Library {
  VideoLib video;
  AppSink():Library("libgstapp-1.0.so.0"){}
  NB_FN(gst_app_sink_try_pull_preroll,void*,void*,uint64_t);
  NB_FN(gst_app_sink_try_pull_sample,void*,void*,uint64_t);
  NB_FN(gst_caps_from_string,void*,const char*);
  NB_FN(gst_caps_unref,void,void*);
  NB_FN(gst_sample_unref,void,void*);
  NB_FN(gst_sample_get_buffer,void*,void*);
  NB_FN(gst_sample_get_caps,void*,void*);
  NB_FN(gst_caps_get_structure,void*,void*,unsigned);
  NB_FN(gst_structure_get_int,int,void*,const char*,int*);
  NB_FN(gst_buffer_extract,size_t,void*,size_t,void*,size_t);
};
static AppSink &frames(){static AppSink api;return api;}
struct Picture {
  void *sink=nullptr,*sample=nullptr;
  int w=0,h=0;
  bool shown=false;
  std::vector<uint8_t> pixels;
  void drop(){if(sample)frames().gst_sample_unref(sample);sample=nullptr;}
  ~Picture(){drop();if(sink)g_object_unref(sink);}
  bool attach(void *player,GCallback notify,void *ctx,int side){
    auto &a=frames();
    if(!a.ok||!a.video.ok)return false;
    sink=gst().gst_element_factory_make("appsink",nullptr);
    if(!sink)return false;
    g_object_ref_sink(sink);
    std::string want="video/x-raw,format=BGRA,pixel-aspect-ratio=1/1";
    if(side){
      auto range="=[1,"+std::to_string(side)+"]";
      want+=",width"+range+",height"+range;
      if(auto turn=gst().gst_element_factory_make("videoflip",nullptr)){
        g_object_set(turn,"video-direction",8,nullptr);
        g_object_set(player,"video-filter",turn,nullptr);
      }
    }
    auto caps=a.gst_caps_from_string(want.c_str());
    if(!caps)return false;
    g_object_set(sink,"caps",caps,"max-buffers",1u,"drop",TRUE,"emit-signals",TRUE,
                 "enable-last-sample",FALSE,"wait-on-eos",FALSE,nullptr);
    a.gst_caps_unref(caps);
    g_signal_connect(sink,"new-sample",notify,ctx);
    g_signal_connect(sink,"new-preroll",notify,ctx);
    g_object_set(player,"video-sink",sink,nullptr);
    return true;
  }
  bool pull(){
    auto &a=frames();
    // Pulling the playing queue first also clears the only paused preroll.
    auto next=a.gst_app_sink_try_pull_preroll(sink,0);
    if(auto latest=a.gst_app_sink_try_pull_sample(sink,0)){
      if(next)a.gst_sample_unref(next);
      next=latest;
    }
    if(!next)return true;
    drop();sample=next;
    auto caps=a.gst_sample_get_caps(sample);
    auto s=caps?a.gst_caps_get_structure(caps,0):nullptr;
    return s&&a.gst_structure_get_int(s,"width",&w)&&a.gst_structure_get_int(s,"height",&h)&&good_dimensions(w,h);
  }
  // The sample's bytes from its first row on.
  bool rows(int &stride){
    if(!sample||!good_dimensions(w,h))return false;
    auto &a=frames();
    auto b=a.gst_sample_get_buffer(sample);
    if(!b)return false;
    auto meta=a.video.gst_buffer_get_video_meta(b);
    stride=meta?meta->stride[0]:w*4;
    size_t offset=meta?meta->offset[0]:0;
    if(stride<w*4||stride>INT_MAX/h)return false;
    size_t size=size_t(h-1)*stride+w*4;
    if(offset>SIZE_MAX-size)return false;
    try {pixels.resize(size);}catch(const std::bad_alloc &){return false;}
    return a.gst_buffer_extract(b,offset,pixels.data(),size)==size;
  }
  bool place(int64_t app,uint32_t id,uint32_t gen){
    int stride=0;
    if(!rows(stride)||
       !nb_host_surface_upload_bgra8(app,id,gen,pixels.data(),pixels.size(),w,h,stride))return false;
    shown=true;drop();return true;
  }
};
struct Player {
  Picture picture;
  std::atomic<bool> dirty{true};
  explicit Player(int64_t h):app(h){}
  int64_t app;
  void *player=nullptr,*bus=nullptr;
  unsigned timer=0;
  int failure=0,completed=0,seeking=0,next=0,flags=3;
  double pos=0,duration=0,rate=1,target=-1;
  bool prepared=false,ended=false,waiting=false,playing=false,network=false;
  void wake(){dirty=true;if(app)nb_services_wake(app);}
  void apply(){
    if(!player||failure)return;
    gst().gst_element_set_state(player,playing&&!waiting?4:3);
    if(prepared && !seeking && target>=0){
      auto ns=int64_t(std::min(9e9,target)*1e9);
      picture.drop();
      seeking=next?next:-1; next=0;target=-1;ended=false;
      if(!gst().gst_element_seek(player,rate,3,flags,1,ns,0,-1)){failure=5;wake();}
    }
  }
  // With a longest side the pictures are upright and no sound is decoded.
  void open(const std::string &src,bool video=false,int side=0){
    gchar *scheme=g_uri_parse_scheme(src.c_str());
    network=scheme&&(!g_ascii_strcasecmp(scheme,"https")||!g_ascii_strcasecmp(scheme,"http"));
    g_free(scheme);
    gchar *uri=network?g_strdup(src.c_str()):g_filename_to_uri(src.c_str(),nullptr,nullptr);
    if(!uri){failure=5;return;}
    auto &g=gst();
    if(g.ok)player=g.gst_element_factory_make("playbin",nullptr);
    if(!player){failure=3;g_free(uri);return;}
    g_object_set(player,"uri",uri,"flags",side?1:video?19:18,nullptr);
    g_free(uri);
    bus=g.gst_element_get_bus(player);
    g.gst_bus_add_signal_watch(bus);
    g_signal_connect(bus,"message::async-done",G_CALLBACK(+[](void*,void*,Player *p){
      if(p->seeking>0)p->completed=p->seeking;
      p->prepared=true;p->seeking=0;
      if(p->target>=0)p->apply();
      p->wake();
    }),this);
    g_signal_connect(bus,"message::buffering",G_CALLBACK(+[](void*,void *msg,Player *p){
      int percent=0;gst().gst_message_parse_buffering(msg,&percent);
      p->waiting=percent<100;p->apply();p->wake();
    }),this);
    g_signal_connect(bus,"message::eos",G_CALLBACK(+[](void*,void*,Player *p){
      if(!p->seeking)p->ended=true;
      p->wake();
    }),this);
    g_signal_connect(bus,"message::error",G_CALLBACK(+[](void*,void *msg,Player *p){
      GError *e=nullptr;gst().gst_message_parse_error(msg,&e,nullptr);
      if(!p->failure){
        bool plugin=g_error_matches(e,g_quark_from_static_string("gst-core-error-quark"),12)||
                    g_error_matches(e,g_quark_from_static_string("gst-stream-error-quark"),6);
        p->failure=plugin?3:p->network&&e->domain==g_quark_from_static_string("gst-resource-error-quark")?2:5;
        p->wake();
      }
      g_error_free(e);
    }),this);
    // Streaming threads only publish readiness. Pull and upload on the UI thread.
    if(video&&!picture.attach(player,G_CALLBACK(+[](void*,Player *p)->int{
      p->wake();return 0;
    }),this,side)){failure=3;return;}
    apply();
  }
  ~Player(){
    if(timer)g_source_remove(timer);
    if(!player)return;
    g_signal_handlers_disconnect_by_data(bus,this);
    gst().gst_bus_remove_signal_watch(bus);
    gst().gst_element_set_state(player,1);
    if(picture.sink)g_signal_handlers_disconnect_by_data(picture.sink,this);
    g_object_unref(bus);g_object_unref(player);
  }
};
static Player *get(int64_t h){return reinterpret_cast<Player*>(h);}
}
extern "C" int64_t nb_track_open(int64_t app,const uint16_t *s,int n){
  auto p=new media::Player{app};p->open(utf8(s,n));return int64_t(p);
}
extern "C" void nb_video_control(int64_t h,int play,double volume,double rate){
  auto p=media::get(h);if(!p->player)return;
  g_object_set(p->player,"volume",volume,nullptr);
  p->playing=play;
  if(rate!=p->rate){p->rate=rate;if(p->target<0)p->target=p->pos;}
  p->apply();
}
extern "C" void nb_video_seek(int64_t h,int n,double t){
  auto p=media::get(h);p->target=t;p->next=n;p->apply();
}
extern "C" int nb_video_changed(int64_t h,int delay){
  auto p=media::get(h);
  if(delay>0&&!p->timer)p->timer=g_timeout_add(delay,[](void *ctx)->int{
    auto player=static_cast<media::Player*>(ctx);
    player->timer=0;player->wake();return G_SOURCE_REMOVE;
  },p);
  return p->dirty;
}
extern "C" int nb_video_sample(int64_t h,double *out){
  auto p=media::get(h);p->dirty=false;
  int64_t ns=0;
  if(p->player&&p->prepared){
    if(media::gst().gst_element_query_position(p->player,3,&ns)&&ns>=0)p->pos=ns/1e9;
    if(media::gst().gst_element_query_duration(p->player,3,&ns)&&ns>=0)p->duration=ns/1e9;
  }
  auto &frame=p->picture;
  if(frame.sink&&!p->failure&&p->prepared&&!p->seeking&&!frame.pull())p->failure=5;
  out[0]=frame.w;out[1]=frame.h;out[5]=frame.sample?1:frame.shown?2:0;
  out[2]=p->pos;out[3]=p->duration;out[4]=p->completed;
  out[6]=p->waiting?2:!p->prepared;out[7]=p->ended;return p->failure;
}
extern "C" void nb_video_close(int64_t h){delete media::get(h);}
extern "C" int nb_video_place(int64_t h,uint32_t id,uint32_t gen){
  auto p=media::get(h);
  return !p->failure&&!p->seeking&&p->picture.place(p->app,id,gen);
}
extern "C" int64_t nb_video_open(int64_t app,const uint16_t *s,int n){
  auto p=new media::Player{app};p->open(utf8(s,n),true);return int64_t(p);
}

namespace media {
// Pictures without a player: a paused pipeline and one seek for each time.
struct Stills {
  Player p{0};
  double at=0,back=0,duration=0;
  int n=0;
  void seek(double t){at=t;p.target=t;p.next=++n;p.apply();}
  int poll(){
    if(p.failure)return p.failure;
    if(!p.prepared||p.completed!=n)return -1;
    int64_t ns=0;
    if(!back){
      if(gst().gst_element_query_duration(p.player,3,&ns)&&ns>0)duration=ns/1e9;
      back=.05;
      seek(duration>0?std::min(at,duration):at);
      return -1;
    }
    if(!p.picture.pull())return 5;
    if(p.picture.sample)return 0;
    // The end has no picture of its own, nor has sound that goes on alone.
    if(at<=0)return 1;
    seek(std::max(0.,at-back));back*=2;
    return -1;
  }
};
static Stills *stills(int64_t h){return reinterpret_cast<Stills*>(h);}
}
extern "C" int64_t nb_stills_open(int64_t,const uint16_t *s,int n,int side,int exact){
  auto v=new media::Stills;
  // Flush, then the key unit nearest to the time.
  if(!exact)v->p.flags=1|4|32|64;
  v->p.open(utf8(s,n),true,side);
  return int64_t(v);
}
extern "C" void nb_stills_ask(int64_t h,double t){
  auto v=media::stills(h);v->at=t;v->back=0;
}
extern "C" int nb_stills_poll(int64_t h,double *out){
  auto v=media::stills(h);
  int error=v->poll(),stride=0;
  if(error)return error;
  if(!v->p.picture.rows(stride))return 5;
  int64_t ns=0;
  media::gst().gst_element_query_position(v->p.player,3,&ns);
  out[0]=v->p.picture.w;out[1]=v->p.picture.h;out[2]=ns/1e9;out[3]=v->duration;
  return 0;
}
extern "C" void nb_stills_copy(int64_t h,uint8_t *out){
  auto &f=media::stills(h)->p.picture;
  size_t stride=f.h>1?(f.pixels.size()-f.w*4)/(f.h-1):0;
  for(int y=0;y<f.h;++y)memcpy(out+size_t(y)*f.w*4,f.pixels.data()+y*stride,f.w*4);
}
extern "C" void nb_stills_close(int64_t h){delete media::stills(h);}
