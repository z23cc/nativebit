#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <mmddk.h>
#include <cfgmgr32.h>
#include "../../common/nb_hardware.h"
#pragma comment(lib,"winmm.lib")
#pragma comment(lib,"cfgmgr32.lib")
namespace { std::string utf8(const wchar_t*); }
#include <setupapi.h>
extern "C" {
#include <hidsdi.h>
}
#pragma comment(lib,"hid.lib")
#pragma comment(lib,"setupapi.lib")
namespace {
struct Peripheral : Device {
  bool hid;
  HANDLE file=INVALID_HANDLE_VALUE, cancel=CreateEventW(nullptr,TRUE,FALSE,nullptr);
  std::vector<std::wstring> paths;
  std::thread reader,writer;
  DCB saved{}; COMMTIMEOUTS old{};
  HIDP_CAPS caps{};
  explicit Peripheral(bool isHid):hid(isHid){}
  bool descriptor(HANDLE h,HIDP_CAPS &info){
    PHIDP_PREPARSED_DATA data=nullptr;
    if(!HidD_GetPreparsedData(h,&data)) return false;
    auto result=HidP_GetCaps(data,&info);
    HidD_FreePreparsedData(data);return result==HIDP_STATUS_SUCCESS;
  }
  std::string list() override {
    std::string text;
    if(!hid){
      wchar_t target[1024];
      for(int i=1;i<=256;i++){
        auto name=L"COM"+std::to_wstring(i);
        if(QueryDosDeviceW(name.c_str(),target,1024)){
          paths.push_back(L"\\\\.\\"+name); text+=utf8(name.c_str())+"\t0\t0\t0\t0\n";
        }
      }
      return text;
    }
    GUID guid; HidD_GetHidGuid(&guid);
    auto devs=SetupDiGetClassDevsW(&guid,nullptr,nullptr,DIGCF_PRESENT|DIGCF_DEVICEINTERFACE);
    SP_DEVICE_INTERFACE_DATA iface{}; iface.cbSize=sizeof iface;
    for(DWORD i=0;SetupDiEnumDeviceInterfaces(devs,nullptr,&guid,i,&iface);i++){
      DWORD n=0;
      SetupDiGetDeviceInterfaceDetailW(devs,&iface,nullptr,0,&n,nullptr);
      if(n<sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W)) continue;
      Data buf(n); auto info=(PSP_DEVICE_INTERFACE_DETAIL_DATA_W)buf.data(); info->cbSize=sizeof *info;
      if(!SetupDiGetDeviceInterfaceDetailW(devs,&iface,info,n,nullptr,nullptr)) continue;
      auto h=CreateFileW(info->DevicePath,0,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,0,nullptr);
      if(h==INVALID_HANDLE_VALUE) continue;
      HIDD_ATTRIBUTES attr{}; attr.Size=sizeof attr;
      HIDP_CAPS c{};
      if(HidD_GetAttributes(h,&attr)&&descriptor(h,c)){
        text+=std::to_string(paths.size())+"\t"+std::to_string(attr.VendorID)+"\t"+std::to_string(attr.ProductID)+"\t"+std::to_string(c.UsagePage)+"\t"+std::to_string(c.Usage)+"\n";
        paths.emplace_back(info->DevicePath);
      }
      CloseHandle(h);
    }
    SetupDiDestroyDeviceInfoList(devs);
    return text;
  }
  int transfer(bool read, Data &buf){
    OVERLAPPED ov{}; ov.hEvent=CreateEventW(nullptr,TRUE,FALSE,nullptr); DWORD n=0;
    auto size=DWORD(buf.size());
    BOOL ok=read?ReadFile(file,buf.data(),size,&n,&ov):WriteFile(file,buf.data(),size,&n,&ov);
    if(!ok && GetLastError()==ERROR_IO_PENDING){
      HANDLE events[]={cancel,ov.hEvent};
      if(WaitForMultipleObjects(2,events,FALSE,INFINITE)!=WAIT_OBJECT_0+1) CancelIoEx(file,&ov);
      ok=GetOverlappedResult(file,&ov,&n,TRUE);
    }
    CloseHandle(ov.hEvent);return ok?int(n):-1;
  }
  static constexpr COMMTIMEOUTS serialWait{MAXDWORD,MAXDWORD,MAXDWORD-1,0,0};
  bool connect(int f,const Data &id,double baud){
    if(file!=INVALID_HANDLE_VALUE || !cancel) return false;
    auto key=std::string(id.begin(),id.end());
    for(size_t i=0;i<paths.size();i++) if((hid?std::to_string(i):utf8(paths[i].c_str()+4))==key){
      file=CreateFileW(paths[i].c_str(),GENERIC_READ|GENERIC_WRITE,hid?FILE_SHARE_READ|FILE_SHARE_WRITE:0,nullptr,OPEN_EXISTING,FILE_FLAG_OVERLAPPED,nullptr);
      break;
    }
    if(file==INVALID_HANDLE_VALUE) {push(-2);return true;}
    if(hid){
      if(!descriptor(file,caps))return false;
      if(caps.UsagePage==7 || (caps.UsagePage==1 && (caps.Usage==1||caps.Usage==2||caps.Usage==6||caps.Usage==7))){push(-2);return true;}
    }else{
      saved.DCBlength=sizeof saved;
      if(!GetCommState(file,&saved)||!GetCommTimeouts(file,&old))return false;
      auto d=saved;
      d.BaudRate=DWORD(baud);d.ByteSize=BYTE(7+(f&1));d.StopBits=BYTE(f&2?TWOSTOPBITS:ONESTOPBIT);
      d.Parity=BYTE(f&4?EVENPARITY:f&8?ODDPARITY:NOPARITY);d.fParity=d.Parity!=0;
      d.fBinary=1; d.fOutX=d.fInX=d.fOutxDsrFlow=d.fNull=d.fAbortOnError=0;
      d.fOutxCtsFlow=(f&16)!=0;
      if(f&96) d.fDtrControl=f&64?DTR_CONTROL_ENABLE:DTR_CONTROL_DISABLE;
      d.fRtsControl=f&16?RTS_CONTROL_HANDSHAKE:f&256?RTS_CONTROL_ENABLE:RTS_CONTROL_DISABLE;
      auto timeouts=serialWait;
      if(!SetCommState(file,&d)||!SetCommTimeouts(file,&timeouts))return false;
    }
    push(2);
    if(!hid || caps.InputReportByteLength) reader=std::thread([this]{
      Data buf(hid?caps.InputReportByteLength:16384);
      while(WaitForSingleObject(cancel,0)==WAIT_TIMEOUT){
        int n=transfer(true,buf);
        if(n<0 || (hid && n!=int(buf.size()))) return push(-1);
        if(n) push(hid?6:3,Data(buf.begin(),buf.begin()+n));
      }
    });
    return true;
  }
  bool valid(int op,size_t n) const {
    if(op==11) return !hid && n>0;
    if(!hid || !n) return false;
    if(op==14) return caps.FeatureReportByteLength && n==1;
    return op==12?n==caps.OutputReportByteLength:op==13 && n==caps.FeatureReportByteLength;
  }
  bool send(int op,const Data &b,double t) override {
    if(op>=1024) return connect(op,b,t);
    if(file==INVALID_HANDLE_VALUE || !valid(op,b.size())) return false;
    size_t n=op==14?caps.FeatureReportByteLength:b.size();
    if(writer.joinable()) writer.join();
    writer=std::thread([this,op,n,buf=b]() mutable {
      buf.resize(n);
      bool ok=op==14?HidD_GetFeature(file,buf.data(),ULONG(n))!=0:op==13?
        HidD_SetFeature(file,buf.data(),ULONG(n))!=0:transfer(false,buf)==int(n);
      if(ok && op==14) push(7,std::move(buf)); else push(ok?8:-1);
    });
    return true;
  }
  void close(int) override {
    SetEvent(cancel);
    if(reader.joinable())reader.join();
    if(writer.joinable()){CancelSynchronousIo(writer.native_handle());writer.join();}
    if(file!=INVALID_HANDLE_VALUE){
      if(!hid && saved.BaudRate){SetCommState(file,&saved);SetCommTimeouts(file,&old);}
      CloseHandle(file);
    }
    CloseHandle(cancel);
  }
};
}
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
      auto name=deviceName(utf8(input?a.szPname:b.szPname));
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
    }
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
  if(k==3 || k==4){auto d=std::make_shared<Peripheral>(k==4);d->push(1);return d;}
  if(k>2) return {};
  auto d=std::make_shared<Midi>(); CM_NOTIFY_FILTER f{};
  f.cbSize=sizeof f; f.FilterType=CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE; f.Flags=CM_NOTIFY_FILTER_FLAG_ALL_INTERFACE_CLASSES;
  if(CM_Register_Notification(&f,d.get(),[](HCMNOTIFICATION,void *p,CM_NOTIFY_ACTION,PCM_NOTIFY_EVENT_DATA,DWORD)->DWORD{
    ((Midi*)p)->push(1);return 0;
  },&d->watch)) return {};
  d->push(1);return d;
}
}
