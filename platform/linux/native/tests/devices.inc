#include <cassert>
extern "C" void test_devices(){
  pads::Pad trigger;
  trigger.range[ABS_Z].maximum=255;
  trigger.event(EV_KEY,BTN_TL2,1);
  for(int value:{30,200,0})trigger.event(EV_ABS,ABS_Z,value);
  trigger.event(EV_KEY,BTN_TL2,0);
  assert(trigger.n==2&&trigger.data[21]==7&&trigger.data[22]==-7);
  pads::Pad p;
  p.event(EV_KEY,BTN_SOUTH,1);p.event(EV_KEY,BTN_SOUTH,0);
  assert(p.n==2&&p.data[21]==1&&p.data[22]==-1);
  p.event(EV_ABS,ABS_HAT0Y,-1);p.event(EV_ABS,ABS_HAT0X,1);
  assert(p.data[12]==1&&p.data[15]==1);
  p.range[ABS_RX].minimum=-128;p.range[ABS_RX].maximum=128;
  p.event(EV_ABS,ABS_RX,32);assert(p.data[19]==.25f);
  p.range[ABS_RZ].maximum=255;p.event(EV_ABS,ABS_RZ,255);
  assert(p.data[7]==1);
  for(int i=0;i<100;++i)p.event(EV_KEY,BTN_EAST,i%2);
  assert(p.n==64&&p.data[1]);
  linux_hw::Midi m;
  assert(m.a.ok&&!m.a.snd_midi_event_new(65536,&m.codec));
  m.direction=1;m.selected={88,2};
  auto receive=[&](linux_hw::Data b){
    snd_seq_event e{};
    m.a.snd_midi_event_reset_encode(m.codec);
    assert(m.a.snd_midi_event_encode(m.codec,b.data(),b.size(),&e)==long(b.size()));
    e.source=m.selected;m.receive(e);
  };
  receive({0xb0,123,0});
  assert(m.q.size()==1&&m.q.back().b==linux_hw::Data({0xb0,123,0}));
  receive({0xf0,0x7d,1,0xf7});assert(m.q.size()==1);
  m.sysex=true;receive({0xf0,0x7d,1,0xf7});
  assert(m.q.size()==2&&m.q.back().b==linux_hw::Data({0xf0,0x7d,1,0xf7}));
  assert(!linux_hw::nb_hw_start(0,4));
  puts("LINUX_EVDEV_ALSA_CODEC_PASS");
}

extern "C" void test_camera(int64_t app){
  auto wait=[](auto ready){
    auto until=g_get_monotonic_time()+5000000;
    while(!ready()){
      assert(g_get_monotonic_time()<until);
      g_main_context_iteration(nullptr,FALSE);g_usleep(2000);
    }
  };
  auto c=std::make_shared<camera::Session>(app,0);
  c->fake=true;c->devices={"test","Test"};
  auto h=int64_t(new camera::Handle(c));
  assert(nb_camera_read(h,4)==1&&nb_camera_text(h,0,nullptr,0)==4);
  uint16_t missing='x',empty=0;
  nb_camera_open(h,&missing,1,320,180,30,0);
  assert(nb_camera_read(h,0)==7);
  nb_camera_open(h,&empty,0,320,180,30,1);
  assert(nb_camera_read(h,0)==5);
  nb_camera_open(h,&empty,0,320,180,30,0);
  assert(nb_camera_read(h,0)==2);
  wait([&]{return nb_camera_read(h,-1)&&nb_camera_read(h,0)==3;});
  assert(nb_camera_read(h,1)==320&&nb_camera_read(h,2)==180&&nb_camera_read(h,3)==30);
  auto f=nb_frames_new(app,320,180);assert(f);nb_camera_attach(h,f);
  uint32_t ref[2];assert(nb_host_surface_create(app,320,180,0,ref));
  for(int i=0;i<2;++i){
    wait([&]{return nb_frames_poll(f);});
    assert(nb_frames_place(f,ref[0],ref[1]));
  }
  nb_camera_stop(h);assert(nb_camera_read(h,0)==4);
  nb_frames_close(f);nb_host_surface_destroy(app,ref[0],ref[1]);
  // Claim the portal name on the private test bus before any permission request.
  g_autoptr(GDBusConnection) conn=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  g_autoptr(GVariant) result=g_dbus_connection_call_sync(conn,"org.freedesktop.DBus",
    "/org/freedesktop/DBus","org.freedesktop.DBus","RequestName",g_variant_new("(su)",camera::portal,4u),
    G_VARIANT_TYPE("(u)"),G_DBUS_CALL_FLAGS_NONE,2000,nullptr,nullptr);
  unsigned owner=0;assert(result);g_variant_get(result,"(u)",&owner);assert(owner==1);
  g_autoptr(GDBusNodeInfo) schema=g_dbus_node_info_new_for_xml(
    "<node><interface name='org.freedesktop.portal.Camera'><method name='AccessCamera'>"
    "<arg type='a{sv}' direction='in'/><arg type='o' direction='out'/></method></interface></node>",nullptr);
  GDBusInterfaceVTable vtable{};
  vtable.method_call=[](GDBusConnection *bus,const char *sender,const char*,const char*,const char*,GVariant *params,
      GDBusMethodInvocation *call,void*){
    g_autoptr(GVariant) options=g_variant_get_child_value(params,0);
    const char *token=nullptr;assert(g_variant_lookup(options,"handle_token","&s",&token));
    std::string name=sender+1;std::replace(name.begin(),name.end(),'.','_');
    auto handle=std::string(camera::path)+"/request/"+name+"/"+token;
    g_dbus_method_invocation_return_value(call,g_variant_new("(o)",handle.c_str()));
    g_dbus_connection_emit_signal(bus,sender,handle.c_str(),"org.freedesktop.portal.Request","Response",
      g_variant_new("(ua{sv})",1u,nullptr),nullptr);
  };
  auto object=g_dbus_connection_register_object(conn,camera::path,schema->interfaces[0],&vtable,nullptr,nullptr,nullptr);
  assert(object);
  c->sandbox=true;
  nb_camera_open(h,&empty,0,320,180,30,0);
  assert(nb_camera_read(h,0)==1);
  nb_camera_stop(h);
  nb_camera_open(h,&empty,0,320,180,30,0);
  wait([&]{return nb_camera_read(h,0)==6;});
  assert(!c->pipeline);
  g_dbus_connection_unregister_object(conn,object);
  nb_camera_open(h,&empty,0,320,180,30,0);
  wait([&]{return nb_camera_read(h,0)==9;});
  assert(!c->pipeline);
  nb_camera_close(h);
  puts("LINUX_CAMERA_PASS");
}
