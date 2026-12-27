#include <stdint.h>
#include <stdio.h>
#ifdef _WIN32
#include <windows.h>
typedef volatile LONG64 Word;
#define load_word(p) InterlockedCompareExchange64(&(p),0,0)
#define exchange(p,x) InterlockedExchange64(&(p),x)
#define claim(p,old,x) (InterlockedCompareExchange64(&(p),x,old)==(old))
#define THREAD DWORD WINAPI
static HANDLE thread;
static volatile LONG stage;
#ifdef _MSC_VER
// An aligned LONG is atomic on both supported Windows architectures.
#define mark(n) (stage=(n))
#define current() stage
#else
#define mark(n) __atomic_store_n(&stage,n,__ATOMIC_RELAXED)
#define current() __atomic_load_n(&stage,__ATOMIC_RELAXED)
#endif
static int64_t now_ms(void) {
    LARGE_INTEGER t, hz;
    QueryPerformanceCounter(&t);
    QueryPerformanceFrequency(&hz);
    return t.QuadPart*1000/hz.QuadPart;
}
#else
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>
typedef _Atomic int64_t Word;
#define load_word(p) atomic_load(&(p))
#define exchange(p,x) atomic_exchange(&(p),x)
#define claim(p,old,x) atomic_compare_exchange_strong(&(p),&(old),x)
#define THREAD void *
static pthread_t thread;
static atomic_int stage;
#define mark(n) atomic_store_explicit(&stage,n,memory_order_relaxed)
#define current() atomic_load_explicit(&stage,memory_order_relaxed)
static int64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return (int64_t)t.tv_sec*1000+t.tv_nsec/1000000;
}
#endif

// A ticket holds start time, a serial for turns within the same ms and
// three low bits claimed by the watcher exactly once. -1 stops the thread.
static Word ticket;
static int limit_ms, serial, running;
static int64_t recovered, duration;
static const char *names[]={"idle","input","app","layout","paint","submit"};
typedef struct { int64_t last, reset; } Samples;

static int64_t due(Samples *p,int64_t start,int64_t now,int limit) {
    // Sleep or a suspended process stops the watcher too. Require a fresh
    // interval after any missed sampling window.
    if (now-p->last>40) p->reset=now;
    p->last=now;
    int64_t from=start>p->reset?start:p->reset;
    return now-from>=limit ? from : -1;
}

void nb_stall_tick(void) {
#ifdef _WIN32
    Sleep(8);
#else
    struct timespec pause={0,8000000};
    nanosleep(&pause,NULL);
#endif
}

// Native and MoonBit tests wait on the same live claim. The deadline
// bounds a dead watcher, independently of the stall detection threshold.
int nb_stall_wait_for_report(void) {
    int64_t deadline=now_ms()+2000;
    do {
        int64_t t=load_word(ticket);
        if (t<=0) return 0;
        if (t&7) return (int)(t&7);
        nb_stall_tick();
    } while (now_ms()<deadline);
    return 0;
}

// The ticket must be read before the clock. A new turn may begin while
// sampling, so only a successful claim can publish this observation.
static int sample_stage(Samples *p,int64_t t,int64_t now,int64_t *from) {
    *from=due(p,t>>8,now,limit_ms);
    if (!t || (t&7) || *from<0) return 0;
    int s=current();
    if (s<1 || s>5) return 0;
    int64_t report=(*from<<8)|(t&248)|s;
    return claim(ticket,t,report) ? s : 0;
}

static THREAD monitor(void *unused) {
    (void)unused;
    Samples p={now_ms(),0};
    for (;;) {
        nb_stall_tick();
        int64_t t=load_word(ticket);
        if (t<0) break;
        int64_t now=now_ms(), from;
        int s=sample_stage(&p,t,now,&from);
        if (s) {
            fprintf(stderr,"NB_UI_STALL stage=%s at_ms=%lld elapsed_ms=%lld\n",
                    names[s],(long long)now,(long long)(now-from));
            fflush(stderr);
        }
    }
    return 0;
}

int nb_stall_start(int ms) {
    if (running) return 0;
    limit_ms=ms;
    exchange(ticket,0);
#ifdef _WIN32
    thread=CreateThread(NULL,0,monitor,NULL,0,NULL);
    if (!thread) return 0;
#else
    if (pthread_create(&thread,NULL,monitor,NULL)) return 0;
#endif
    running=1;
    return 1;
}
void nb_stall_stop(void) {
    if (!running) return;
    exchange(ticket,-1);
#ifdef _WIN32
    WaitForSingleObject(thread,INFINITE);
    CloseHandle(thread);
#else
    pthread_join(thread,NULL);
#endif
    running=0;
}

void nb_stall_begin(int s) {
    serial=(serial+1)&31;
    mark(s);
    exchange(ticket,(now_ms()<<8)|(serial<<3));
}

void nb_stall_mark(int s) { mark(s); }

int nb_stall_end(void) {
    int64_t t=exchange(ticket,0);
    int s=(int)(t&7);
    if (s>0 && s<=5) {
        recovered=now_ms();
        duration=recovered-(t>>8);
        fprintf(stderr,"NB_UI_RESUMED stage=%s at_ms=%lld duration_ms=%lld\n",
                names[s],(long long)recovered,(long long)duration);
        fflush(stderr);
        return s;
    }
    return 0;
}
int64_t nb_stall_time(int elapsed) { return elapsed ? duration : recovered; }
