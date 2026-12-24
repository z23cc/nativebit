#include "../../platform/common/nb_double_tap.h"
#include <cassert>
#include <initializer_list>
static void modifier_pairs() {
  NbTap t{};
  t.tickets[2]=42;
  t.tickets[3]=9;
  auto step=[&](int mod,int down,uint32_t time) { return nb_tap_step(&t,mod,down,time,400); };
  for (int cancel : {0,1,2,3}) {
    assert(!step(2,1,0) && !step(2,0,10));
    if (!cancel) assert(!step(0,1,25)); // Another key or a mouse button.
    if (cancel==1) assert(!step(3,1,25) && !step(3,0,30));
    assert(!step(2,1,120));
    if (cancel==2) assert(!step(2,1,130)); // Repeat.
    assert(!step(2,0,cancel==3 ? 521 : 150));
    assert(!step(0,0,600));
  }
  assert(!step(2,1,0xfffffff0) && !step(2,0,0xffffffff));
  assert(!step(2,1,30) && step(2,0,60)==42);
  assert(!step(3,1,100) && !step(3,0,200));
  assert(nb_tap_remove(&t,9));
  t.tickets[3]=10;
  assert(!step(3,1,300) && !step(3,0,400));
  assert(!step(3,1,500) && step(3,0,700)==10);
}
