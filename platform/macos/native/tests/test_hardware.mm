#include <atomic>
#include <poll.h>
static std::atomic<int> turns{0}, waitMs{0};
static int countPoll(pollfd *fds, nfds_t n, int ms){
  waitMs=ms; ++turns;
  return poll(fds,n,ms);
}
@import Foundation;
@import IOKit.hid;
#include <cassert>
static std::atomic<int> reportsDone{0};
static int fakeWrite(const uint8_t *data, CFIndex size){
  assert(!NSThread.isMainThread && size==3 && data[0]==3 && data[1]==5 && data[2]==6);
  ++reportsDone; return 0;
}
static int fakeRead(uint8_t *data, CFIndex *size){
  assert(!NSThread.isMainThread && *size==3);
  data[1]=1; data[2]=2; ++reportsDone;return 0;
}
#define IOHIDDeviceSetReport(d,t,id,b,n) fakeWrite(b,n)
#define IOHIDDeviceGetReport(d,t,id,b,n) fakeRead(b,n)
#define IOHIDDeviceUnscheduleFromRunLoop(d,r,m) ((void)0)
#define IOHIDDeviceClose(d,f) do {assert(reportsDone==2); ++reportsDone;} while(0)
#define poll countPoll
#include "../nb_hardware.m"
#undef poll
#undef IOHIDDeviceSetReport
#undef IOHIDDeviceGetReport
#undef IOHIDDeviceUnscheduleFromRunLoop
#undef IOHIDDeviceClose
#include "../../../common/tests/hardware.h"
#include "pty.h"
int main(){
  @autoreleasepool {
    queueTest();
    Hid hid;
    assert(!hid.manager);
    assert(!hid.parse({0x75}));
    assert(!hid.parse({0x76,255,255,0x96,255,255,0x91,1}));
    assert(hid.parse({0x85,3,0x75,8,0x95,2,0x91,1,0xb1,1,0x81,1}));
    assert(hid.bits[0x9003]==16 && hid.bits[0xb003]==16);
    uint8_t report[]={3,5,6};
    Hid::receive(&hid,0,nullptr,kIOHIDReportTypeInput,3,report,3);
    Hid::receive(&hid,0,nullptr,kIOHIDReportTypeInput,3,report+1,2);
    assert(hid.q.size()==2 && hid.q[0].b==hid.q[1].b);
    assert(!hid.valid(12,{3,5}) && !hid.valid(13,{5,1,2}));
    assert(hid.valid(12,{3,5,6}) && hid.valid(14,{3}));
    assert(!hid.valid(12,{}) && !hid.valid(14,{3,4}));
    auto worker=std::make_shared<Hid>();
    worker->dev=reinterpret_cast<IOHIDDeviceRef>(worker.get());
    worker->manager=(IOHIDManagerRef)CFDataCreate(nullptr,nullptr,0);
    worker->bits=hid.bits;
    auto queue=worker->reports;
    dispatch_suspend(queue);
    Data payload={3,5,6};
    assert(worker->send(12,payload,0));
    payload.clear();
    assert(worker->send(14,{3},0));
    worker->close(0);
    assert(!reportsDone);
    dispatch_resume(queue);
    dispatch_sync(queue, ^{});
    assert(reportsDone==3 && worker->q.size()==2);
    assert(worker->q[0].code==8 && worker->q[1].code==7 && worker->q[1].b==Data({3,1,2}));
    ptyTest(getenv("NB_LONG_PTY")?1000:10);
    if(getenv("GITHUB_ACTIONS")){
      MIDIClientRef client;
      MIDIEndpointRef source;
      assert(!MIDIClientCreateWithBlock(CFSTR("NB test"),&client,^(const MIDINotification*){}));
      assert(!MIDISourceCreate(client,CFSTR("NB test source"),&source));
      SInt32 uid=0;
      assert(!MIDIObjectGetIntegerProperty(source,kMIDIPropertyUniqueID,&uid));
      auto h=(HwLink*)nb_hw_start(0,1);
      assert(h);
      uint8_t b[65536]; double v[2];
      auto id=std::to_string(uid);
      assert(nb_hw_take(h,b,v)==1);
      assert(std::string((char*)b,size_t(v[1])).find("I"+id+"\t")!=std::string::npos);
      assert(nb_hw_send(h,1,(const uint8_t*)id.data(),int(id.size()),0));
      MIDIPacketList list{};
      uint8_t clockByte=248;
      assert(MIDIPacketListAdd(&list,sizeof list,MIDIPacketListInit(&list),0,1,&clockByte));
      assert(!MIDIReceived(source,&list));
      bool arrived=false;
      for(int i=0;i<200 && !arrived;i++){
        if(nb_hw_take(h,b,v)==3) arrived=b[0]==clockByte;
        else CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.005,true);
      }
      assert(arrived);
      nb_hw_close(h,0);
      MIDIClientDispose(client);
      puts("MAC_MIDI_LOOPBACK_PASS");
    }
  }
}
