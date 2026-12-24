#include "../../../packages/nativebit/platform/stall/watch.c"
#include <assert.h>
int main(void) {
    Samples s={0,0};
    for(int t=0;t<48;t+=8)assert(due(&s,1,t,50)<0);
    assert(due(&s,1,50000,50)<0);
    for(int t=50008;t<50050;t+=8)assert(due(&s,1,t,50)<0);
    assert(due(&s,1,50056,50)==50000);
    assert(nb_stall_start(50));
    nb_stall_begin(1);
    for(int i=0;i<4;i++)nb_stall_tick();
    nb_stall_mark(3);
    for(int i=0;i<20 && !(load_word(ticket)&7);i++)nb_stall_tick();
    assert((load_word(ticket)&7)==3);
    nb_stall_tick();
    fprintf(stderr,"UI_UNBLOCKED\n");
    assert(nb_stall_end()==3);
    assert(nb_stall_time(1)>=50);
    nb_stall_stop();
}
