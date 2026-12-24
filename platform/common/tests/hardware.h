#include <cassert>
#include <atomic>
static std::atomic<int> wakes{0};
extern "C" void nb_panel_wake(int64_t app) { assert(app==42); ++wakes; }

static void queueTest() {
  struct Fake : Device {bool send(int,const Data&,double) override{return false;} void close(int) override{}};
  auto d=std::make_shared<Fake>();
  HwLink h=d;
  d->app=42;
  std::thread producer([d]{
    d->push(3,{128,2,1});
    for(int i=0;i<260;i++) d->push(3,{176,1,uint8_t(i&127)});
    d->push(3,{144,5,0});
  });
  producer.join();
  assert(wakes==1);
  uint8_t b[65536]; double info[2];
  assert(nb_hw_take(&h,b,info)==4 && info[0]==6);
  assert(nb_hw_take(&h,b,info)==3 && b[0]==128 && info[1]==3);
  for(int i=6;i<260;i++) assert(nb_hw_take(&h,b,info)==3 && b[2]==(i&127));
  assert(nb_hw_take(&h,b,info)==3 && b[0]==144 && b[2]==0);
  assert(!nb_hw_take(&h,b,info));
  assert(deviceName("A\nB\tC")=="A B C");
  for(int i=0;i<300;i++){
    d->push(1);
    if(i<3)d->push(3,{248});
  }
  assert(nb_hw_take(&h,b,info)==1);
  for(int i=0;i<3;i++)assert(nb_hw_take(&h,b,info)==3 && b[0]==248);
  assert(!nb_hw_take(&h,b,info));
}
