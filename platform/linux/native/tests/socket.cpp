#include "../../../common/nb_services.h"
#include <glib.h>
#include <cassert>
#include <cstdio>
#include <string>

extern "C" {
int64_t nb_ws_open(const uint16_t *,int,int,int);
int nb_ws_control(int64_t,int,const char *,int);
int nb_ws_head(int64_t,int *);
void nb_ws_copy(int64_t,void *);
void nb_ws_arm(int64_t,int64_t,int);
}

int main(int argc,char **argv) {
  assert(argc==2);
  auto bus=nb_services_new(0);
  for (int mode=0;mode<=19;mode++) {
    auto uri=std::string("ws://127.0.0.1:")+argv[1]+"/"+std::to_string(mode)+"\n";
    std::u16string name(uri.begin(),uri.end());
    auto h=nb_ws_open((const uint16_t *)name.data(),name.size(),65536,2000);
    assert(h);
    nb_ws_arm(h,bus,1);
    auto take=[&](int expected,std::string bytes={}) {
      int result,n;
      while (!nb_services_take(bus,&result)) g_main_context_iteration(nullptr,true);
      int k=nb_ws_head(h,&n);
      if (k!=expected) fprintf(stderr,"socket %d expected %d got %d\n",mode,expected,k);
      assert(k==expected && n==int(bytes.size()));
      std::string got(n,' ');
      if (n) nb_ws_copy(h,got.data());
      assert(got==bytes);
    };
    auto ack=[&] {
      nb_ws_arm(h,bus,1);
      nb_ws_control(h,-2,"",0);
    };
    if (mode<=3) take(mode==2 ? -3 : -5);
    else if (mode<16 || mode==18 || mode==19) {
      take(3);
      ack();
      if (mode==4) {
        take(1,std::string("A\0B",3));
        ack();
        take(2,std::string(65536,'x'));
        for (int n:{1,126,65536}) {
          std::string body(n,'y');
          assert(!nb_ws_control(h,2,body.data(),n));
        }
        assert(nb_ws_control(h,0,"",0)==65663);
        ack();
        take(3001,"done");
        assert(!nb_ws_control(h,0,"",0));
      } else if (mode==18) {
        assert(!nb_ws_control(h,1,"cancel-write",12));
      } else if (mode==19) {
        assert(!nb_ws_control(h,3001,"closing",7));
      } else take(mode==5 || mode==6 ? -3 : -7);
    } else if (mode==17) {
      auto until=g_get_monotonic_time()+50000;
      while (g_get_monotonic_time()<until) {
        while (g_main_context_iteration(nullptr,false)) {}
        g_usleep(500);
      }
    }
    nb_ws_control(h,-1,"",0);
    if (mode>=16) {
      int code;
      assert(nb_services_take(bus,&code)==1);
    }
  }
  nb_services_close(bus);
  for (int i=0;i<50;i++) {
    while (g_main_context_iteration(nullptr,false)) {}
    g_usleep(2000);
  }
  puts("LINUX_WS_CREDITS_CONTROL_CANCEL_PASS");
}
