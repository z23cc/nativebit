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
