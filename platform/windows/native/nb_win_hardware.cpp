#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <mmddk.h>
#include <cfgmgr32.h>
#include "../../common/nb_hardware.h"
#pragma comment(lib,"winmm.lib")
#pragma comment(lib,"cfgmgr32.lib")
namespace {
std::string utf8(const wchar_t *s){
  char b[4096]={}; WideCharToMultiByte(CP_UTF8,0,s,-1,b,sizeof b,nullptr,nullptr); return b;
}
struct Midi : Device {
  HMIDIIN in{}; HMIDIOUT out{}; HCMNOTIFICATION watch{};
  MIDIHDR rx[4]={}; char buffers[4][16384]={};
  Clock::time_point base;
  std::map<std::string,UINT> ports; std::string selected;
  std::thread worker; std::condition_variable changed;
  std::multimap<Clock::time_point,Data> planned;
  bool stop=false; std::deque<MIDIHDR*> returned;
  std::string list() override {
    std::string text; ports.clear();
    for(bool input:{true,false}) for(UINT i=0;i<(input?midiInGetNumDevs():midiOutGetNumDevs());i++){
      MIDIINCAPSW a{}; MIDIOUTCAPSW b{}; wchar_t path[1024]={};
      if(input?midiInGetDevCapsW(i,&a,sizeof a):midiOutGetDevCapsW(i,&b,sizeof b)) continue;
      if(input) midiInMessage((HMIDIIN)(UINT_PTR)i,DRV_QUERYDEVICEINTERFACE,(DWORD_PTR)path,sizeof path);
      else midiOutMessage((HMIDIOUT)(UINT_PTR)i,DRV_QUERYDEVICEINTERFACE,(DWORD_PTR)path,sizeof path);
      auto name=utf8(input?a.szPname:b.szPname);
      auto key=(input?"I":"O")+(*path?utf8(path):"session:"+name+":"+std::to_string(i));
      ports[key]=i; text+=key+"\t"+name+"\n";
    }
    if(!selected.empty()&&!ports.count(selected)) push(-1);
    return text;
  }
  static void CALLBACK receive(HMIDIIN,UINT type,DWORD_PTR context,DWORD_PTR v,DWORD_PTR ms){
    auto m=(Midi*)context; auto at=m->base+std::chrono::milliseconds(DWORD(ms));
    if(type==MIM_DATA || type==MIM_MOREDATA){
      auto b=(uint8_t*)&v; auto s=b[0];
      int n=s>=248||s==246?1:((s>>4)==12||(s>>4)==13||s==241||s==243)?2:3;
      m->push(3,Data(b,b+n),at);
    } else if(type==MIM_LONGDATA || type==MIM_LONGERROR){
      auto p=(MIDIHDR*)v;
      if(p->dwBytesRecorded) m->push(3,Data(p->lpData,p->lpData+p->dwBytesRecorded),at);
      std::lock_guard guard(m->lock); m->returned.push_back(p); m->changed.notify_one();
    } else if(type==MIM_ERROR) m->push(-1);
  }
  bool send(int op,const Data &b,double ms) override {
    if(!op){
      std::lock_guard guard(lock);
      if(!out||b.empty()||(b[0]!=240 && b.size()>3)||planned.size()>=256) return false;
      planned.emplace(Clock::now()+std::chrono::milliseconds((int)ms),b); changed.notify_one(); return true;
    }
    auto key=(op==1?"I":"O")+std::string(b.begin(),b.end());
    list(); if(in || out || !ports.count(key)) return false;
    UINT i=ports[key];
    if(op==1){
      if(midiInOpen(&in,i,(DWORD_PTR)receive,(DWORD_PTR)this,CALLBACK_FUNCTION)) return false;
      for(int j=0;j<4;j++){
        rx[j].lpData=buffers[j]; rx[j].dwBufferLength=sizeof buffers[j];
        if(midiInPrepareHeader(in,rx+j,sizeof *rx)||midiInAddBuffer(in,rx+j,sizeof *rx)) return false;
      }
      base=Clock::now(); if(midiInStart(in)) return false;
    } else if(midiOutOpen(&out,i,0,0,0)) return false;
    selected=key; push(2);
    worker=std::thread([this]{
      std::unique_lock guard(lock);
      while(!stop){
        if(!returned.empty()){
          auto r=returned.front(); returned.pop_front(); guard.unlock();
          if(midiInAddBuffer(in,r,sizeof *r)) push(-1);
          guard.lock(); continue;
        }
        if(planned.empty()){changed.wait(guard);continue;}
        auto it=planned.begin(); auto when=it->first;
        if(Clock::now()<when){changed.wait_until(guard,when);continue;}
        auto msg=std::move(it->second); planned.erase(it); guard.unlock();
        if(msg[0]==240){
          MIDIHDR h{}; h.lpData=(char*)msg.data(); h.dwBufferLength=DWORD(msg.size());
          if(midiOutPrepareHeader(out,&h,sizeof h)||midiOutLongMsg(out,&h,sizeof h)) push(-1);
          while(midiOutUnprepareHeader(out,&h,sizeof h)==MIDIERR_STILLPLAYING) Sleep(1);
        } else { DWORD v=0; memcpy(&v,msg.data(),msg.size()); if(midiOutShortMsg(out,v)) push(-1); }
        guard.lock();
      }
    });
    return true;
  }
  void close(int mask) override {
    CM_Unregister_Notification(watch);
    {std::lock_guard guard(lock);stop=true;changed.notify_one();}
    if(out) midiOutReset(out);
    if(worker.joinable()) worker.join();
    if(in){ midiInReset(in); for(auto &r:rx) midiInUnprepareHeader(in,&r,sizeof r); midiInClose(in); }
    if(out){for(int c=0;c<16;c++) if(mask&(1<<c)) midiOutShortMsg(out,DWORD(0x7bb0+c)); midiOutClose(out);}
  }
};
HwLink hardware(int k,const std::u16string&,int){
  if(k>2) return {};
  auto d=std::make_shared<Midi>(); CM_NOTIFY_FILTER f{};
  f.cbSize=sizeof f; f.FilterType=CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE; f.Flags=CM_NOTIFY_FILTER_FLAG_ALL_INTERFACE_CLASSES;
  if(CM_Register_Notification(&f,d.get(),[](HCMNOTIFICATION,void *p,CM_NOTIFY_ACTION,PCM_NOTIFY_EVENT_DATA,DWORD)->DWORD{
    ((Midi*)p)->push(1);return 0;
  },&d->watch)) return {};
  d->push(1);return d;
}
}
