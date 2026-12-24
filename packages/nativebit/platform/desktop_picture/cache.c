#define _CRT_SECURE_NO_WARNINGS
#include <moonbit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "../../../../platform/common/nb_services.h"

#ifdef _WIN32
#include <windows.h>
#include <direct.h>
typedef wchar_t Ch;
#define join(out,dir,name) _snwprintf_s(out,1024,_TRUNCATE,L"%ls/%hs",dir,name)
#define open_file(p,m) _wfopen(p,L##m)
#define erase _wremove
#define install(a,b) MoveFileExW(a,b,MOVEFILE_REPLACE_EXISTING)
#define make_dir(p) _wmkdir(p)
#define drop(r) InterlockedDecrement(r)
#define worker DWORD WINAPI
static SRWLOCK writer;
#define lock() AcquireSRWLockExclusive(&writer)
#define unlock() ReleaseSRWLockExclusive(&writer)
#else
#include <dirent.h>
#include <sys/stat.h>
#include <pthread.h>
typedef char Ch;
#ifdef __linux__
static int join(char out[1024], const char *dir, const char *name) {
    size_t n = strlen(dir), m = strlen(name);
    if (n + m + 2 > 1024) { out[0] = 0; return 1024; }
    memcpy(out,dir,n);
    out[n] = '/';
    memcpy(out+n+1,name,m+1);
    return (int)(n+m+1);
}
#else
#define join(out,dir,name) snprintf(out,1024,"%s/%s",dir,name)
#endif
#define open_file fopen
#define erase remove
#define install rename
#define make_dir(p) mkdir(p,0700)
#define drop(r) __atomic_sub_fetch(r,1,__ATOMIC_ACQ_REL)
#define worker void *
static pthread_mutex_t writer = PTHREAD_MUTEX_INITIALIZER;
#define lock() pthread_mutex_lock(&writer)
#define unlock() pthread_mutex_unlock(&writer)
#endif

typedef struct Job {
    struct Job *next;
    long refs;
    int64_t bus;
    int ticket, limit, budget, size;
    char app[96];
    char name[40];
    unsigned char *data;
} Job;

static void release(Job *job) {
    if (job && !drop(&job->refs)) { free(job->data); free(job); }
}
static void close_job(void *handle) { release(*(Job **)handle); }

// The file name is a hash. Bind the payload checksum to the original address too.
static uint64_t checksum(uint64_t h, const unsigned char *data, int size) {
    for (int i = 0; i < size; ++i) h = (h ^ data[i]) * 1099511628211ULL;
    return h;
}

static void trim(Ch *dir, int budget) {
    for (;;) {
        int64_t total = 0, oldest = INT64_MAX;
        Ch victim[1024] = {0}, path[1024];
#ifdef _WIN32
        join(path,dir,"*.nbp");
        WIN32_FIND_DATAW e;
        HANDLE h = FindFirstFileW(path,&e);
        if (h == INVALID_HANDLE_VALUE) return;
        do {
            if (wcslen(e.cFileName) != 36 || wcsspn(e.cFileName,L"0123456789abcdef") != 32) continue;
            swprintf(path,1024,L"%ls/%ls",dir,e.cFileName);
            int64_t size = ((int64_t)e.nFileSizeHigh << 32) | e.nFileSizeLow;
            int64_t stamp = ((int64_t)e.ftLastWriteTime.dwHighDateTime << 32) | e.ftLastWriteTime.dwLowDateTime;
#else
        DIR *h = opendir(dir);
        if (!h) return;
        struct dirent *e;
        while ((e = readdir(h))) {
            if (strspn(e->d_name,"0123456789abcdef") != 32 || strcmp(e->d_name+32,".nbp")) continue;
            join(path,dir,e->d_name);
            struct stat st;
            if (lstat(path,&st) || !S_ISREG(st.st_mode)) continue;
            int64_t size = st.st_size, stamp = st.st_mtime * 1000000000LL;
#ifdef __APPLE__
            stamp += st.st_mtimespec.tv_nsec;
#elif defined(__linux__)
            stamp += st.st_mtim.tv_nsec;
#endif
#endif
            total += size;
            if (stamp < oldest) { oldest = stamp; memcpy(victim,path,sizeof(path)); }
#ifdef _WIN32
        } while (FindNextFileW(h,&e));
        FindClose(h);
#else
        }
        closedir(h);
#endif
        if (total <= budget || erase(victim)) return;
    }
}

static int access_cache(Job *j) {
    Ch path[1024], tmp[1024], directory[1024];
#ifdef _WIN32
    Ch *root = _wgetenv(L"LOCALAPPDATA");
    if (!root || !*root || join(directory,root,j->app) < 0 || wcslen(directory)>946) return -1;
#elif defined(__linux__)
    Ch *cache = getenv("XDG_CACHE_HOME");
    Ch *root = cache && *cache == '/' ? cache : getenv("HOME");
    if (!root || *root != '/') return -1;
    Ch parent[1024];
    if (snprintf(parent,1024,"%s%s",root,root == cache ? "" : "/.cache")>940) return -1;
    if (j->limit < 0) make_dir(parent);
    if (join(directory,parent,j->app)>946) return -1;
#else
    Ch *root = getenv("HOME");
    if (!root || !*root || snprintf(directory,1024,"%s/Library/Caches/%s",root,j->app)>946) return -1;
#endif
    join(path,directory,j->name);
    uint64_t head[2] = { (uint64_t)time(NULL), 0 };
    uint64_t seed = checksum(0,(unsigned char *)j->name,36);
    if (j->limit >= 0) {
        FILE *f = open_file(path,"rb");
        if (!f) return -1;
        fseek(f,0,SEEK_END);
        long size = ftell(f);
        rewind(f);
        int age = -1;
        if (size > 16 && size <= j->budget && size-16 <= (int64_t)j->limit+32768 &&
            fread(head,16,1,f) && (j->data = malloc(size-16)) &&
            fread(j->data,size-16,1,f) && head[1] == checksum(seed ^ head[0],j->data,(int)size-16)) {
            j->size = (int)size-16;
            age = (int)((uint64_t)time(NULL)-head[0]);
        }
        fclose(f);
        return age;
    }
    if (!j->size || j->size > j->budget-16) { erase(path); return 0; }
    make_dir(directory);
    char name[64];
    snprintf(name,sizeof(name),"%s-%p.tmp",j->name,(void *)j);
    join(tmp,directory,name);
    FILE *f = open_file(tmp,"wbx");
    if (!f) return -1;
    head[1] = checksum(seed ^ head[0],j->data,j->size);
    int ok = fwrite(head,16,1,f) && fwrite(j->data,j->size,1,f);
    if (!fclose(f) && ok) install(tmp,path);
    erase(tmp);
    trim(directory,j->budget);
    return 0;
}

// One FIFO worker so revalidation always sees a preceding write. No I/O under the lock.
static Job *tail;
static worker work(void *arg) {
    for (Job *j = arg; j;) {
        nb_services_done(j->bus,j->ticket,access_cache(j));
        lock();
        Job *next = j->next;
        if (!next) tail = NULL;
        unlock();
        release(j);
        j = next;
    }
    return 0;
}

void *nb_picture_start(int64_t bus, int ticket, moonbit_bytes_t app, moonbit_bytes_t url,
                       int limit, int budget, moonbit_bytes_t data) {
    Job **handle = moonbit_make_external_object(close_job,sizeof(Job *));
    Job *j = *handle = calloc(1,sizeof(Job));
    nb_services_hold(bus);
    if (j) {
        j->refs = 2;
        j->ticket = ticket;
        j->bus = bus;
        j->budget = budget;
        j->limit = limit;
        j->size = Moonbit_array_length(data);
        int n = Moonbit_array_length(url);
        snprintf(j->name,sizeof(j->name),"%016llx%016llx.nbp",
                 (unsigned long long)checksum(14695981039346656037ULL,url,n),
                 (unsigned long long)checksum(1099511628211ULL,url,n));
        memcpy(j->app,app,Moonbit_array_length(app));
        if (!j->size || (j->data = malloc(j->size))) {
            if (j->size) memcpy(j->data,data,j->size);
            lock();
            int ok = 1;
            if (tail) tail->next = j;
            else {
#ifdef _WIN32
                ok = QueueUserWorkItem(work,j,0);
#else
                pthread_t thread;
                ok = !pthread_create(&thread,NULL,work,j);
                if (ok) pthread_detach(thread);
#endif
            }
            if (ok) tail = j;
            unlock();
            if (ok) return handle;
        }
        release(j);
    }
    nb_services_done(bus,ticket,-1);
    return handle;
}

moonbit_bytes_t nb_picture_result(Job **handle) {
    Job *j = *handle;
    moonbit_bytes_t out = moonbit_make_bytes_raw(j->size);
    memcpy(out,j->data,j->size);
    return out;
}
