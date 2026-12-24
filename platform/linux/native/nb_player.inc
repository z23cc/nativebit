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
struct Player {
  int64_t app;
  void *player=nullptr,*bus=nullptr;
  unsigned timer=0;
  int failure=0,completed=0,seeking=0,next=0;
  double pos=0,duration=0,rate=1,target=-1;
  bool prepared=false,dirty=true,ended=false,waiting=false,playing=false,network=false;
  void wake(){dirty=true;if(app)nb_services_wake(app);}
  void apply(){
    if(!player||failure)return;
    gst().gst_element_set_state(player,playing&&!waiting?4:3);
    if(prepared && !seeking && target>=0){
      auto ns=int64_t(std::min(9e9,target)*1e9);
      seeking=next?next:-1; next=0;target=-1;ended=false;
      if(!gst().gst_element_seek(player,rate,3,3,1,ns,0,-1)){failure=5;wake();}
    }
  }
  void open(const std::string &src){
    gchar *scheme=g_uri_parse_scheme(src.c_str());
    network=scheme&&(!g_ascii_strcasecmp(scheme,"https")||!g_ascii_strcasecmp(scheme,"http"));
    g_free(scheme);
    gchar *uri=network?g_strdup(src.c_str()):g_filename_to_uri(src.c_str(),nullptr,nullptr);
    if(!uri){failure=5;return;}
    auto &g=gst();
    if(g.ok)player=g.gst_element_factory_make("playbin",nullptr);
    if(!player){failure=3;g_free(uri);return;}
    g_object_set(player,"uri",uri,"flags",2|16,nullptr);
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
    apply();
  }
  ~Player(){
    if(timer)g_source_remove(timer);
    if(!player)return;
    g_signal_handlers_disconnect_by_data(bus,this);
    gst().gst_bus_remove_signal_watch(bus);
    gst().gst_element_set_state(player,1);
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
  out[0]=out[1]=out[5]=0;out[2]=p->pos;out[3]=p->duration;out[4]=p->completed;
  out[6]=p->waiting?2:!p->prepared;out[7]=p->ended;return p->failure;
}
extern "C" void nb_video_close(int64_t h){delete media::get(h);}
extern "C" int nb_video_place(int64_t,uint32_t,uint32_t){return 0;}
extern "C" int64_t nb_video_open(int64_t,const uint16_t*,int){return 0;}
