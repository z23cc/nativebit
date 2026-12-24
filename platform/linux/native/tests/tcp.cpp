#include "../../../common/nb_tcp.h"
#include <gio/gio.h>
#include <cassert>
#include <cstdio>
#include <cstdlib>

int main(int argc,char **argv) {
  assert(argc==3);
  // Process-local CA, never used by the actual application.
  g_autoptr(GTlsDatabase) trust=g_tls_file_database_new(argv[2],nullptr);
  assert(trust);
  g_tls_backend_set_default_database(g_tls_backend_get_default(),trust);
  auto bus=nb_services_new(0);
  for (int i=0;i<3;++i) {
    auto h=nb_tcp_new("127.0.0.1",atoi(argv[1]),i ? 2 : 1,1);
    auto run=[&](int op,const char *b="",int n=0) {
      nb_tcp_start(h,op,reinterpret_cast<const uint8_t *>(b),n,3000,bus,41);
      int code;
      while (!nb_services_take(bus,&code)) g_main_context_iteration(nullptr,true);
      return code;
    };
    assert(!run(TCP_OPEN));
    if (i) {
      assert(!run(TCP_WRITE_BYTES,"go",2));
      assert(run(TCP_READ_BYTES,"",1)==1);
      uint8_t c;
      nb_tcp_copy(h,&c,1);
      assert(c=='Y');
      int status=run(TCP_UPGRADE);
      if (i==2) {
        assert(status==NB_TCP_TLS);
        nb_tcp_close(h);
        continue;
      }
      assert(!status);
    }
    assert(!run(TCP_WRITE_BYTES,"abc",3));
    assert(!run(TCP_FINISH));
    assert(run(TCP_READ_BYTES,"",3)==3);
    uint8_t out[3];
    nb_tcp_copy(h,out,3);
    assert(!memcmp(out,"abc",3));
    nb_tcp_close(h);
  }
  nb_services_close(bus);
  puts("LINUX_TLS_VERIFIED_UPGRADE_PASS");
}
