@import CoreMIDI;
@import CoreAudio;
@import Foundation;
#include "../../common/nb_hardware.h"
namespace {
struct Midi : Device {
  MIDIClientRef client=0; MIDIPortRef port=0; MIDIEndpointRef endpoint=0;
  std::weak_ptr<Midi> weak;
  std::map<std::string,MIDIEndpointRef> endpoints;
  std::string list() override {
    std::string s; endpoints.clear();
    for(bool in:{true,false}) for(ItemCount i=0;i<(in?MIDIGetNumberOfSources():MIDIGetNumberOfDestinations());i++){
      auto e=in?MIDIGetSource(i):MIDIGetDestination(i); SInt32 uid=0; CFStringRef name=nullptr;
      if(MIDIObjectGetIntegerProperty(e,kMIDIPropertyUniqueID,&uid)) continue;
      MIDIObjectGetStringProperty(e,kMIDIPropertyDisplayName,&name);
      auto id=(in?"I":"O")+std::to_string(uid); endpoints[id]=e;
      s+=id+"\t"+([CFBridgingRelease(name) UTF8String]?:"")+"\n";
    }
    if(endpoint && std::none_of(endpoints.begin(),endpoints.end(),[this](auto &a){return a.second==endpoint;})) push(-1);
    return s;
  }
  bool send(int op,const Data &b,double ms) override {
    if(op){
      bool input=op==1; auto w=weak;
      endpoint=endpoints[(input?"I":"O")+std::string(b.begin(),b.end())];
      if(port || !endpoint || (input ? MIDIInputPortCreateWithBlock(client,CFSTR("In"),&port,^(const MIDIPacketList *packets,void *){
        if(auto d=w.lock()){
          auto p=packets->packet;
          for(UInt32 i=0;i<packets->numPackets;i++,p=MIDIPacketNext(p)){
            auto now=AudioGetCurrentHostTime();
            auto age=p->timeStamp && p->timeStamp<now?AudioConvertHostTimeToNanos(now-p->timeStamp):0;
            d->push(3,Data(p->data,p->data+p->length),Clock::now()-std::chrono::nanoseconds(age));
          }
        }
      }) || MIDIPortConnectSource(port,endpoint,nullptr) : MIDIOutputPortCreate(client,CFSTR("Out"),&port))) return false;
      push(2); return true;
    }
    if(!port||b.empty()) return false;
    std::vector<uint8_t> buf(b.size()+sizeof(MIDIPacketList)+64);
    auto l=(MIDIPacketList*)buf.data(); auto p=MIDIPacketListInit(l);
    auto at=ms?AudioGetCurrentHostTime()+AudioConvertNanosToHostTime(UInt64(ms*1e6)):0;
    for(size_t i=0;i<b.size();i+=32768)
      if(!(p=MIDIPacketListAdd(l,buf.size(),p,at,std::min(size_t(32768),b.size()-i),b.data()+i))) return false;
    return !MIDISend(port,endpoint,l);
  }
  void close(int mask) override {
    if(mask) MIDIFlushOutput(endpoint);
    for(int i=0;i<16;i++) if(mask&(1<<i)) send(0,{uint8_t(176+i),123,0},0);
    MIDIClientDispose(client);
  }
};
HwLink hardware(int k,const std::u16string&,int){
  if(k>2) return {};
  auto d=std::make_shared<Midi>(); auto w=d->weak=d;
  if(MIDIClientCreateWithBlock(CFSTR("NativeBit"),&d->client,^(const MIDINotification *){
    if(auto m=w.lock()) m->push(1);
  })) return {};
  d->push(1); return d;
}
}
