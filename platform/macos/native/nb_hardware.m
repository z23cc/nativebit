@import CoreMIDI;
@import CoreAudio;
@import Foundation;
#include "../../common/nb_hardware.h"
@import IOKit.hid;
#include "../../common/nb_serial.h"
namespace {
struct Hid : Device, std::enable_shared_from_this<Hid> {
  dispatch_queue_t reports=dispatch_queue_create("nativebit.hid", DISPATCH_QUEUE_SERIAL);
  IOHIDManagerRef manager=nullptr;
  NSArray *devices;
  IOHIDDeviceRef dev=nullptr;
  Data input=Data(65536);
  std::map<int,int> bits;
  bool parse(const Data &b) {
    int width=0,count=0,id=0;
    for(size_t i=0;i<b.size();){
      int tag=b[i++],n=tag&3; if(n==3)n=4;
      if(i+n>b.size() || tag==254) return false;
      uint32_t v=0; for(int j=0;j<n;j++) v|=uint32_t(b[i++])<<(8*j);
      switch(tag&252){
        case 0x74:if(v>65536)return false; width=int(v);break;
        case 0x94:if(v>65536)return false; count=int(v);break;
        case 0x84:if(v>255)return false;id=int(v);break;
        case 0xa4:case 0xb4:return false;
        case 0x80:case 0x90:case 0xb0:{
          int &total=bits[(tag&252)*256+id];
          if(int64_t(count)*width+total>65535*8) return false;
          total+=count*width;
        }
      }
    }
    return !bits.empty();
  }
  std::string list() override {
    IOHIDManagerSetDeviceMatching(manager,nullptr);
    devices=[CFBridgingRelease(IOHIDManagerCopyDevices(manager)) allObjects];
    std::string s; size_t index=0;
    for(id obj in devices){
      auto d=(__bridge IOHIDDeviceRef)obj;
      auto prop=[d](CFStringRef key){return [(__bridge NSNumber*)IOHIDDeviceGetProperty(d,key) intValue];};
      s+=std::to_string(index++);
      for(auto key:{CFSTR("VendorID"),CFSTR("ProductID"),CFSTR("PrimaryUsagePage"),CFSTR("PrimaryUsage")})
        s+="\t"+std::to_string(prop(key));
      s+="\n";
    }
    return s;
  }
  static void receive(void *ctx,IOReturn err,void*,IOHIDReportType,uint32_t id,uint8_t *b,CFIndex n) {
    auto d=(Hid*)ctx; if(err || n<0 || n>65535 || id>255) return d->push(-1);
    size_t size=size_t(d->bits[0x8000+int(id)]+7)/8;
    Data data(b,b+n);
    if(data.size()==size) data.insert(data.begin(),uint8_t(id));
    if(data.size()!=size+1 || data[0]!=id) return d->push(-1);
    d->push(6,std::move(data));
  }
  CFIndex valid(int op,const Data &b) const {
    if(b.empty()) return 0;
    auto it=bits.find((op==12?0x9000:0xb000)+b[0]);
    if(it==bits.end()) return 0;
    int n=(it->second+7)/8;
    return b.size()==(op==14?1:size_t(n+1))?n:0;
  }
  bool send(int op,const Data &b,double) override {
    if(op>=1024){
      if(dev) return false;
      for(NSUInteger i=0;i<devices.count;i++) if(std::string(b.begin(),b.end())==std::to_string(i)){
        auto d=(__bridge IOHIDDeviceRef)devices[i];
        for(int u:{1,2,6,7}) if(IOHIDDeviceConformsTo(d,1,u)){push(-2);return true;}
        if(IOHIDDeviceConformsTo(d,7,0)){push(-2);return true;}
        NSData *raw=(__bridge NSData*)IOHIDDeviceGetProperty(d,CFSTR("ReportDescriptor"));
        auto src=(const uint8_t*)raw.bytes;
        if(!src || raw.length>65536 || !parse(Data(src,src+raw.length)))return false;
        if(IOHIDDeviceOpen(d,0)){push(-2);return true;}
        dev=d;
        IOHIDDeviceRegisterRemovalCallback(d,[](void *ctx,IOReturn,void*){((Hid*)ctx)->push(-1);},this);
        IOHIDDeviceRegisterInputReportCallback(d,input.data(),input.size(),receive,this);
        IOHIDDeviceScheduleWithRunLoop(d,CFRunLoopGetMain(),kCFRunLoopCommonModes);
        push(2);return true;
      }
      return false;
    }
    if(!dev||b.empty()) return false;
    CFIndex n=valid(op,b); if(!n)return false;
    auto self=shared_from_this(); Data copy=b;
    dispatch_async(reports, ^{self->transfer(op,copy,n);});
    return true;
  }
  void transfer(int op,const Data &b,CFIndex n){
    int id=b[0], skip=id?0:1;
    if(op==14){
      Data value(size_t(n+1));value[0]=uint8_t(id);n+=1-skip;
      if(IOHIDDeviceGetReport(dev,kIOHIDReportTypeFeature,id,value.data()+skip,&n)) push(-1);
      else {value.resize(size_t(n+skip));push(7,std::move(value));}
    } else push(IOHIDDeviceSetReport(dev,op==12?kIOHIDReportTypeOutput:kIOHIDReportTypeFeature,id,b.data()+skip,n+1-skip)?-1:8);
  }
  void close(int) override {
    if(!dev){if(manager) CFRelease(manager);return;}
    IOHIDDeviceUnscheduleFromRunLoop(dev,CFRunLoopGetMain(),kCFRunLoopCommonModes);
    auto self=shared_from_this();
    dispatch_async(reports, ^{IOHIDDeviceClose(self->dev,0);CFRelease(self->manager);});
  }
};
}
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
      s+=id+"\t"+deviceName([CFBridgingRelease(name) UTF8String]?:"")+"\n";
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
  if(k==3)return serialPorts();
  if(k==4){auto h=std::make_shared<Hid>(); h->manager=IOHIDManagerCreate(nullptr,0); if(!h->manager)return {};h->push(1);return h;}
  if(k>2) return {};
  auto d=std::make_shared<Midi>(); auto w=d->weak=d;
  if(MIDIClientCreateWithBlock(CFSTR("NativeBit"),&d->client,^(const MIDINotification *){
    if(auto m=w.lock()) m->push(1);
  })) return {};
  d->push(1); return d;
}
}
