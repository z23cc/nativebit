namespace camera {
struct Api:media::Library {
  Api():Library("libgstreamer-1.0.so.0"){}
  NB_FN(gst_device_monitor_new,void*,void);
  NB_FN(gst_device_monitor_add_filter,unsigned,void*,const char*,void*);
  NB_FN(gst_device_monitor_start,int,void*);
  NB_FN(gst_device_monitor_stop,void,void*);
  NB_FN(gst_device_monitor_get_bus,void*,void*);
  NB_FN(gst_device_monitor_get_devices,GList*,void*);
  NB_FN(gst_device_get_properties,void*,void*);
  NB_FN(gst_device_get_display_name,char*,void*);
  NB_FN(gst_structure_get_string,const char*,void*,const char*);
  NB_FN(gst_structure_get_fraction,int,void*,const char*,int*,int*);
  NB_FN(gst_structure_free,void,void*);
  NB_FN(gst_parse_launch,void*,const char*,GError**);
  NB_FN(gst_bin_get_by_name,void*,void*,const char*);
};
static Api &api(){static Api a;return a;}
constexpr auto portal="org.freedesktop.portal.Desktop",path="/org/freedesktop/portal/desktop",
  iface="org.freedesktop.portal.Camera",cast="org.freedesktop.portal.ScreenCast";
struct Session;
using Handle=std::shared_ptr<Session>;
struct Session:std::enable_shared_from_this<Session>{
  int64_t app,writer=0;
  unsigned window,timer=0,subscription=0;
  uint64_t seq=0;
  int state=0,w=0,h=0,fps=0,fd=-1;
  bool changed=true,hide=false,sandbox=false,fake=false;
  gint64 deadline=0,next=0;
  bool screen=false,cursor=false;
  unsigned closed=0,node=0;
  guint64 serial=0;
  int side=0;
  std::string session;
  std::vector<std::string> devices;
  std::string selected,request;
  void *monitor=nullptr,*events=nullptr,*pipeline=nullptr,*bus=nullptr;
  GDBusConnection *connection=nullptr;
  media::Picture frame;
  std::shared_ptr<int> turn;
  Session(int64_t a,unsigned win):app(a),window(win){}
  void report(int n){changed=true;state=n;nb_services_wake(app);}
  void detach(){if(writer)nb_frames_release(writer);writer=0;}
  void end(int status){
    turn.reset();detach();selected.clear();
    if(timer){g_source_remove(timer);timer=0;}
    if(subscription){
      g_dbus_connection_signal_unsubscribe(connection,subscription);subscription=0;
      g_dbus_connection_call(connection,portal,request.c_str(),"org.freedesktop.portal.Request","Close",
        nullptr,nullptr,G_DBUS_CALL_FLAGS_NONE,-1,nullptr,nullptr,nullptr);
    }
    if(closed){g_dbus_connection_signal_unsubscribe(connection,closed);closed=0;}
    if(!session.empty()){
      g_dbus_connection_call(connection,portal,session.c_str(),"org.freedesktop.portal.Session","Close",
        nullptr,nullptr,G_DBUS_CALL_FLAGS_NONE,-1,nullptr,nullptr,nullptr);
      session.clear();
    }
    serial=0;
    g_clear_object(&connection);
    if(bus){
      g_signal_handlers_disconnect_by_data(bus,this);
      media::gst().gst_bus_remove_signal_watch(bus);g_clear_object(&bus);
    }
    if(pipeline){media::gst().gst_element_set_state(pipeline,1);g_clear_object(&pipeline);}
    frame.drop();g_clear_object(&frame.sink);
    if(fd>=0){close(fd);fd=-1;}
    report(status);
  }
  void refresh(){
    auto &a=api();devices.clear();
    auto list=a.gst_device_monitor_get_devices(monitor);
    bool found=selected.empty();
    for(auto i=list;i;i=i->next){
      auto props=a.gst_device_get_properties(i->data);
      if(!props)continue;
      auto id=a.gst_structure_get_string(props,"device.path");
      if(id&&g_str_has_prefix(id,"/dev/video")){
        g_autofree auto label=a.gst_device_get_display_name(i->data);
        devices.emplace_back(id);devices.emplace_back(label?label:id);
        if(selected==id)found=true;
      }
      a.gst_structure_free(props);
    }
    g_list_free_full(list,g_object_unref);
    if(found)report(state);else end(7);
  }
  void watch(){
    sandbox=g_file_test("/.flatpak-info",G_FILE_TEST_EXISTS)||g_getenv("SNAP");
    if(sandbox){devices={"portal","Camera"};return;}
    auto &a=api();monitor=a.gst_device_monitor_new();
    if(!monitor||!a.gst_device_monitor_add_filter(monitor,"Video/Source",nullptr)||
       !a.gst_device_monitor_start(monitor)){report(9);return;}
    events=a.gst_device_monitor_get_bus(monitor);media::gst().gst_bus_add_signal_watch(events);
    for(auto msg:{"message::device-added","message::device-removed","message::device-changed"})
      g_signal_connect(events,msg,G_CALLBACK(+[](void*,void*,Session *s){s->refresh();}),this);
    refresh();
  }
  ~Session(){
    if(events){media::gst().gst_bus_remove_signal_watch(events);g_signal_handlers_disconnect_by_data(events,this);g_object_unref(events);}
    if(monitor){api().gst_device_monitor_stop(monitor);g_object_unref(monitor);}
  }
  bool hidden(){
    if(!hide)return false;
    auto &windows=application(app)->windows;auto i=windows.find(window);
    return i==windows.end()||!gtk_widget_get_mapped(GTK_WIDGET(i->second->shell));
  }
  void tick(){
    if(hidden()){end(5);return;}
    if(state==2&&g_get_monotonic_time()>deadline){end(11);return;}
    // appsink replaces a queued sample on every change, including the last
    // one before a desktop goes idle. Throttle consumption, not production.
    gint64 now=g_get_monotonic_time();
    if(!frame.sink||(screen&&now<next))return;
    if(!frame.pull()){end(9);return;}
    if(!frame.sample)return;
    if(state!=3||w!=frame.w||h!=frame.h){
      detach();w=frame.w;h=frame.h;
      auto caps=media::frames().gst_sample_get_caps(frame.sample);
      int n=0,d=1;api().gst_structure_get_fraction(media::frames().gst_caps_get_structure(caps,0),"framerate",&n,&d);
      if(!screen)fps=d?int(double(n)/d+.5):0;
      report(3);
    }
    if(!writer){if(!screen)frame.drop();return;}
    struct Lease {int64_t app;uint32_t ref[2];};
    auto done=+[](void *ctx,int){
      auto l=static_cast<Lease*>(ctx);
      nb_host_surface_destroy(l->app,l->ref[0],l->ref[1]);delete l;
    };
    auto l=new Lease{app,{}};
    if(!nb_host_surface_create(app,w,h,0,l->ref)){delete l;end(9);return;}
    auto id=l->ref[0],gen=l->ref[1];
    if(!frame.place(app,id,gen)){done(l,0);end(9);return;}
    auto texture=reinterpret_cast<void*>(uintptr_t(surface(app,id,gen)->texture));
    int result=nb_frames_offer(writer,++seq,NB_FRAME_GL,texture,done,l);
    if(!result&&screen){
      gint64 step=1000000/fps;
      if(now>=next+step)next=now;
      next+=step;
    }
    if(result)done(l,result);
    if(result==NB_FRAME_FORMAT||result==NB_FRAME_SIZE)end(9);
  }
  void start(){
    next=0;report(2);deadline=g_get_monotonic_time()+10000000;
    std::string src=sandbox?"pipewiresrc":"v4l2src";
#ifdef NB_LINUX_TEST
    if(fake)src=screen?"appsrc is-live=true format=time do-timestamp=true "
      "caps=video/x-raw,format=BGRA,width=640,height=360,framerate=30/1":"videotestsrc is-live=true";
#endif
    std::string desc=src+" name=source ! videoconvert ! videoscale ! videorate ! video/x-raw,format=BGRA,pixel-aspect-ratio=1/1,width="+
      std::to_string(w)+",height="+std::to_string(h)+",framerate="+std::to_string(fps)+
      "/1 ! appsink name=preview max-buffers=1 drop=true sync=false enable-last-sample=false";
    if(screen){
      auto max=std::to_string(side);
      desc=src+" name=source ! videoconvert ! videoscale"
        " ! video/x-raw,format=BGRA,pixel-aspect-ratio=1/1,width=(int)[1,"+max+"],height=(int)[1,"+max+
        "] ! appsink name=preview max-buffers=1 drop=true sync=false enable-last-sample=false";
    }
    GError *error=nullptr;
    pipeline=api().gst_parse_launch(desc.c_str(),&error);
    if(error||!pipeline){g_clear_error(&error);end(9);return;}
    auto source=api().gst_bin_get_by_name(pipeline,"source");
    if(sandbox&&!fake){
      g_object_set(source,"fd",fd,nullptr);
      if(screen){
        if(serial&&g_object_class_find_property(G_OBJECT_GET_CLASS(source),"target-object"))
          g_object_set(source,"target-object",std::to_string(serial).c_str(),nullptr);
        else g_object_set(source,"path",std::to_string(node).c_str(),nullptr);
      }
    }
    else if(!fake)g_object_set(source,"device",selected.c_str(),nullptr);
    g_object_unref(source);
    frame.sink=api().gst_bin_get_by_name(pipeline,"preview");
    auto &g=media::gst();bus=g.gst_element_get_bus(pipeline);g.gst_bus_add_signal_watch(bus);
    g_signal_connect(bus,"message::error",G_CALLBACK(+[](void*,void *m,Session *s){
      GError *e=nullptr;media::gst().gst_message_parse_error(m,&e,nullptr);
      int code=e->domain==g_quark_from_static_string("gst-resource-error-quark")?e->code:0;
      g_error_free(e);s->end(code==4?8:code==3?7:code==15?6:s->state==3?10:12);
    }),this);
    g_signal_connect(bus,"message::eos",G_CALLBACK(+[](void*,void*,Session *s){s->end(10);}),this);
    g.gst_element_set_state(pipeline,4);
  }
  // A response may arrive after stop, close or a second request.
  struct Ticket {
    std::weak_ptr<Session> session;
    std::weak_ptr<int> generation;
    std::string path;
  };
  Ticket *ticket(){return new Ticket{shared_from_this(),turn,request};}
  static Handle take(void *ptr){
    std::unique_ptr<Ticket> t(static_cast<Ticket*>(ptr));
    auto s=t->session.lock();
    return !s||t->generation.expired()||t->path!=s->request?nullptr:s;
  }
  void remote(){
    auto params=screen?g_variant_new("(oa{sv})",session.c_str(),nullptr):g_variant_new("(a{sv})",nullptr);
    g_dbus_connection_call_with_unix_fd_list(connection,portal,path,screen?cast:iface,"OpenPipeWireRemote",
      params,G_VARIANT_TYPE("(h)"),G_DBUS_CALL_FLAGS_NONE,-1,nullptr,nullptr,
      [](GObject *obj,GAsyncResult *r,void *ctx){
        auto s=take(ctx);g_autoptr(GUnixFDList) fds=nullptr;
        g_autoptr(GVariant) reply=g_dbus_connection_call_with_unix_fd_list_finish(G_DBUS_CONNECTION(obj),&fds,r,nullptr);
        if(!s)return;
        if(!reply||!fds){s->end(6);return;}
        int index;g_variant_get(reply,"(h)",&index);
        if(index<0||index>=g_unix_fd_list_get_length(fds)||(s->fd=g_unix_fd_list_get(fds,index,nullptr))<0)s->end(12);
        else s->start();
      },ticket());
  }
  enum Step { Camera,Create,Select,Start } step=Camera;
  void response(GVariant *reply){
    g_dbus_connection_signal_unsubscribe(connection,subscription);subscription=0;
    unsigned code;g_variant_get_child(reply,0,"u",&code);
    if(code){end(6);return;}
    g_autoptr(GVariant) result=g_variant_get_child_value(reply,1);
    if(step==Create){
      const char *name=nullptr;
      if(!g_variant_lookup(result,"session_handle","&s",&name)||session!=name){end(12);return;}
      ask(Select);
    }else if(step==Select)ask(Start);
    else{
      if(step==Start){
        g_autoptr(GVariant) streams=g_variant_lookup_value(result,"streams",G_VARIANT_TYPE("a(ua{sv})"));
        if(!streams||g_variant_n_children(streams)!=1){end(7);return;}
        g_autoptr(GVariant) stream=g_variant_get_child_value(streams,0);
        g_variant_get_child(stream,0,"u",&node);
        g_autoptr(GVariant) props=g_variant_get_child_value(stream,1);
        g_variant_lookup(props,"pipewire-serial","t",&serial);
      }
      remote();
    }
  }
  void ask(Step next){
    step=next;
    std::string sender=g_dbus_connection_get_unique_name(connection)+1;
    std::replace(sender.begin(),sender.end(),'.','_');
    auto token="nb"+std::to_string(g_random_int());
    request=std::string(path)+"/request/"+sender+"/"+token;
    auto release=[](void *p){delete static_cast<Ticket*>(p);};
    subscription=g_dbus_connection_signal_subscribe(connection,portal,"org.freedesktop.portal.Request","Response",
      request.c_str(),nullptr,G_DBUS_SIGNAL_FLAGS_NONE,
      [](GDBusConnection*,const char*,const char*,const char*,const char*,GVariant *reply,void *data){
        auto t=static_cast<Ticket*>(data);auto s=t->session.lock();
        if(s&&!t->generation.expired()&&s->request==t->path)s->response(reply);
      },ticket(),release);
    GVariantBuilder options;g_variant_builder_init(&options,G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&options,"{sv}","handle_token",g_variant_new_string(token.c_str()));
    if(step==Create){
      session=std::string(path)+"/session/"+sender+"/"+token;
      g_variant_builder_add(&options,"{sv}","session_handle_token",g_variant_new_string(token.c_str()));
      closed=g_dbus_connection_signal_subscribe(connection,portal,"org.freedesktop.portal.Session","Closed",
        session.c_str(),nullptr,G_DBUS_SIGNAL_FLAGS_NONE,
        [](GDBusConnection*,const char*,const char*,const char*,const char*,GVariant*,void *data){
          auto t=static_cast<Ticket*>(data);auto s=t->session.lock();
          if(s&&!t->generation.expired()){s->session.clear();s->end(4);}
        },ticket(),release);
    }else if(step==Select){
      g_variant_builder_add(&options,"{sv}","types",g_variant_new_uint32(3));
      g_variant_builder_add(&options,"{sv}","cursor_mode",g_variant_new_uint32(cursor?2:1));
    }
    const char *methods[]={"AccessCamera","CreateSession","SelectSources","Start"};
    auto params=step==Select?g_variant_new("(oa{sv})",session.c_str(),&options):
      step==Start?g_variant_new("(osa{sv})",session.c_str(),"",&options):g_variant_new("(a{sv})",&options);
    g_dbus_connection_call(connection,portal,path,screen?cast:iface,methods[step],params,
      G_VARIANT_TYPE("(o)"),G_DBUS_CALL_FLAGS_NONE,-1,nullptr,[](GObject *obj,GAsyncResult *r,void *ctx){
        auto s=take(ctx);
        g_autoptr(GVariant) reply=g_dbus_connection_call_finish(G_DBUS_CONNECTION(obj),r,nullptr);
        if(!s||!s->subscription)return;
        const char *handle=nullptr;if(reply)g_variant_get(reply,"(&o)",&handle);
        if(!handle||s->request!=handle)s->end(9);
      },ticket());
  }
  void authorize(){
    turn=std::make_shared<int>();
    g_bus_get(G_BUS_TYPE_SESSION,nullptr,[](GObject*,GAsyncResult *r,void *ctx){
      auto s=take(ctx);
      g_autoptr(GDBusConnection) conn=g_bus_get_finish(r,nullptr);
      if(!s)return;
      if(!conn){s->end(9);return;}
      s->connection=G_DBUS_CONNECTION(g_object_ref(conn));
      s->ask(s->screen?Create:Camera);
    },ticket());
  }
  void poll(){
    timer=g_timeout_add(16,[](void *p)->int{static_cast<Session*>(p)->tick();return G_SOURCE_CONTINUE;},this);
  }
  void open(std::string id,int width,int height,int rate,bool stopHidden){
    end(1);hide=stopHidden;
    if(hidden()){end(5);return;}
    if(id.empty()&&!devices.empty())id=devices[0];
    bool found=false;
    for(size_t i=0;i<devices.size();i+=2)if(devices[i]==id)found=true;
    if(!found){end(7);return;}
    selected=id;w=width;h=height;fps=rate;
    poll();
    if(sandbox)authorize();
    else if(!fake&&access(selected.c_str(),R_OK|W_OK)<0)end(errno==EACCES?6:7);
    else start();
  }
};
static Session *get(int64_t h){return reinterpret_cast<Handle*>(h)->get();}
}
extern "C" {
int64_t nb_camera_watch(int64_t app,uint32_t window){
  if(!media::gst().ok||!media::frames().ok||!media::frames().video.ok||!camera::api().ok)return 0;
  auto c=std::make_shared<camera::Session>(app,window);
  c->watch();return int64_t(new camera::Handle(c));
}
void nb_camera_open(int64_t h,const uint16_t *id,int len,int w,int height,int rate,int hide){
  camera::get(h)->open(utf8(id,len),w,height,rate,hide);
}
void nb_camera_stop(int64_t h){camera::get(h)->end(4);}
void nb_camera_close(int64_t h){nb_camera_stop(h);delete reinterpret_cast<camera::Handle*>(h);}
int nb_camera_read(int64_t h,int i){
  auto c=camera::get(h);
  if(i<0)return c->changed;
  if(!i)c->changed=false;
  int fields[]={c->state,c->w,c->h,c->fps,int(c->devices.size()/2)};
  return fields[i];
}
int nb_camera_text(int64_t h,int i,void *buf,int cap){
  auto &v=camera::get(h)->devices;
  if(i<0||size_t(i)>=v.size())return 0;
  auto &t=v[i];if(buf&&cap>=int(t.size()))memcpy(buf,t.data(),t.size());
  return t.size();
}
void nb_camera_attach(int64_t h,int64_t writer){
  auto c=camera::get(h);c->detach();nb_frames_retain(writer);c->writer=writer;
}
int64_t nb_screen_watch(int64_t app,uint32_t window){
  if(!media::gst().ok||!media::frames().ok||!media::frames().video.ok||!camera::api().ok)return 0;
  auto c=std::make_shared<camera::Session>(app,window);
  c->screen=c->sandbox=true;
  return int64_t(new camera::Handle(c));
}
void nb_screen_pick(int64_t h,int side,int rate,int cursor){
  auto c=camera::get(h);c->end(1);
  c->side=side;c->fps=rate;c->cursor=cursor!=0;
  c->poll();c->authorize();
}
int nb_screen_read(int64_t h,int i){return nb_camera_read(h,i);}
void nb_screen_attach(int64_t h,int64_t f){nb_camera_attach(h,f);}
void nb_screen_stop(int64_t h){nb_camera_stop(h);}
void nb_screen_close(int64_t h){nb_camera_close(h);}
}
