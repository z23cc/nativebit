#include "../nb_hardware.m"
#include "../../../common/tests/hardware.h"
int main(){
  @autoreleasepool {
    queueTest();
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
