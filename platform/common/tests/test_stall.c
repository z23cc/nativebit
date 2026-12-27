#include "../../../packages/nativebit/platform/stall/watch.c"
#include <assert.h>

static void test_due(void) {
    Samples s={0,0};
    for(int t=0;t<48;t+=8)assert(due(&s,1,t,50)<0);
    assert(due(&s,1,50000,50)<0);
    for(int t=50008;t<50050;t+=8)assert(due(&s,1,t,50)<0);
    assert(due(&s,1,50056,50)==50000);
}

static void test_stage_change(void) {
    nb_stall_begin(1);
    int64_t t=load_word(ticket), start=t>>8, from;
    Samples p={start,0};
    for(int i=1;i<=4;i++)
        assert(sample_stage(&p,t,start+8*i,&from)==0);
    nb_stall_mark(3);
    assert(sample_stage(&p,t,start+49,&from)==0);
    assert(load_word(ticket)==t);
    assert(sample_stage(&p,t,start+50,&from)==3);
    assert(from==start);
    assert(exchange(ticket,0)==(t|3));
}

static void test_late_mark(void) {
    nb_stall_begin(1);
    int64_t t=load_word(ticket), start=t>>8, from;
    Samples p={start,0};
    assert(sample_stage(&p,t,start+32,&from)==0);
    assert(sample_stage(&p,t,start+50,&from)==1);
    nb_stall_mark(3);
    assert(sample_stage(&p,load_word(ticket),start+58,&from)==0);
    assert(sample_stage(&p,t,start+66,&from)==0);
    assert(exchange(ticket,0)==(t|1));
}

static void test_stale_turn(void) {
    nb_stall_begin(1);
    int64_t t=load_word(ticket), start=t>>8, from;
    Samples p={start,0};
    assert(sample_stage(&p,t,start+32,&from)==0);
    exchange(ticket,0);
    nb_stall_begin(3);
    int64_t next=load_word(ticket);
    assert(sample_stage(&p,t,start+50,&from)==0);
    assert(from==start);
    assert(exchange(ticket,0)==next);
}

static void test_sampling_gap(void) {
    nb_stall_begin(1);
    int64_t t=load_word(ticket), start=t>>8, from;
    Samples p={start,0};
    assert(sample_stage(&p,t,start+41,&from)==0);
    assert(sample_stage(&p,t,start+81,&from)==0);
    assert(sample_stage(&p,t,start+90,&from)==0);
    assert(sample_stage(&p,t,start+91,&from)==1);
    assert(from==start+41);
    assert((exchange(ticket,0)>>8)==from);
}

static void test_worker(void) {
    assert(nb_stall_start(50));
    nb_stall_begin(3);
    assert(nb_stall_wait_for_report()==3);
    assert((load_word(ticket)&7)==3);
    nb_stall_tick();
    fprintf(stderr,"UI_UNBLOCKED\n");
    assert(nb_stall_end()==3);
    assert(nb_stall_time(1)>=50);
    nb_stall_stop();
}

int main(void) {
    test_due();
    limit_ms=50;
    test_stage_change();
    test_late_mark();
    test_stale_turn();
    test_sampling_gap();
    test_worker();
}
