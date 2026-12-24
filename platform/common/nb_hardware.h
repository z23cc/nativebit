#pragma once
#include <chrono>
#include <algorithm>
#include <map>
#include <thread>
#include <condition_variable>
#include <deque>
#include <vector>
#include <string>
#include <memory>
#include <cstring>
extern "C" void nb_panel_wake(int64_t);
namespace {
using Data = std::vector<uint8_t>; using Clock = std::chrono::steady_clock;
std::string deviceName(std::string s){
  for(auto &c:s) if(c=='\n'||c=='\t'||c=='\r') c=' ';
  return s;
}
struct Packet {
  int code; Data b; Clock::time_point at;
  bool off() const { return b.size()>=3 && (b[0]>>4==8 || (b[0]>>4==9 && !b[2])); }
};
struct Device {
  std::mutex lock; int64_t app=0;
  std::deque<Packet> q; unsigned lost=0;
  void push(int code,Data b={}, Clock::time_point at=Clock::now()) {
    std::lock_guard guard(lock);
    if(code==1 && std::any_of(q.begin(),q.end(),[](auto &p){return p.code==1;}))return;
    Packet e{code,std::move(b),at};
    if (q.size()==256) {
      ++lost;
      auto i=std::find_if(q.begin(),q.end(),[](auto &p){return p.code==6 || (p.code==3 && !p.off());});
      if(i==q.end() && code==3 && !e.off()) return;
      q.erase(i==q.end()?q.begin():i);
    }
    q.push_back(std::move(e));
    if (app && q.size()==1) nb_panel_wake(app);
  }
  virtual std::string list(){return {};}
  virtual bool send(int,const Data&,double)=0;
  virtual void close(int)=0;
  virtual ~Device()=default;
};
using HwLink=std::shared_ptr<Device>;
HwLink hardware(int,const std::u16string&,int);
}
extern "C" int64_t nb_hw_start(int64_t app,int k) {
  auto d=hardware(k,{},0);
  if(!d) return 0;
  std::lock_guard guard(d->lock); d->app=app;
  if (app && !d->q.empty()) nb_panel_wake(app);
  return (int64_t)new HwLink(d);
}
extern "C" int nb_hw_take(HwLink *h,uint8_t *b,double *v) {
  if(!h) return 0;
  auto &d=**h; std::unique_lock guard(d.lock);
  if(d.lost){ v[0]=d.lost; d.lost=0; v[1]=0; return 4; }
  if(d.q.empty()) return 0;
  auto p=std::move(d.q.front()); d.q.pop_front(); guard.unlock();
  if(p.code==1){ auto text=d.list(); p.b.assign(text.begin(),text.end()); }
  if(p.b.size()>65536){ v[0]=1; v[1]=0; return 4; }
  v[0]=std::chrono::duration<double>(Clock::now()-p.at).count()*1000.0;
  v[1]=double(p.b.size()); std::copy(p.b.begin(),p.b.end(),b);
  return p.code;
}
extern "C" int nb_hw_send(HwLink *h,int op,const uint8_t *b,int n,double ms) {
  return h && n<=65536 && ms>=0 && ms<=86400000 && (*h)->send(op,Data(b,b+n),ms);
}
extern "C" int64_t nb_hw_close(HwLink *h,int mask) {
  if(!h) return 0;
  {std::lock_guard guard((*h)->lock); (*h)->app=0;}
  (*h)->close(mask); delete h; return 0;
}
