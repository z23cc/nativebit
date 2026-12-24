#include <stdint.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>

int32_t nb_zone_load(uint16_t *name,int n,uint8_t *buf,int cap) {
    (void)name; (void)n; (void)buf; (void)cap;
    return 0;
}
// ICU calendars are mutable. Serialize access, including eviction and first load.
static SRWLOCK lock=SRWLOCK_INIT;
static int ready, cursor;
static struct { uint16_t name[255]; int len; void *cal; } zones[16];
static int (__cdecl *canonical)(uint16_t*,int,uint16_t*,int,int8_t*,int*);
static void *(__cdecl *create)(uint16_t*,int,const char*,int,int*);
static void (__cdecl *destroy)(void*);
static void (__cdecl *millis)(void*,double,int*);
static int (__cdecl *get)(void*,int,int*);

static int load_icu(void) {
    HMODULE dll=LoadLibraryExW(L"icu.dll",NULL,LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dll) return -1;
#define ICU(ptr,name) do { FARPROC f=GetProcAddress(dll,"ucal_" #name); \
    if (!f) { return -1; } memcpy(&ptr,&f,sizeof ptr); } while(0)
    ICU(canonical,getCanonicalTimeZoneID);
    ICU(create,open);
    ICU(destroy,close);
    ICU(millis,setMillis);
    ICU(get,get);
#undef ICU
    return 1;
}
static int query(uint16_t *name,int n,double seconds) {
    int err=0;
    if (!ready) ready=load_icu();
    if (ready<0 || n<1 || n>255) return 1000001;
    void *cal=NULL;
    for (int i=0;i<16;i++) {
        if (zones[i].len==n && !memcmp(zones[i].name,name,2*n)) {
            cal=zones[i].cal;
            break;
        }
    }
    if (!cal) {
        int8_t system=0;
        uint16_t id[512];
        canonical(name,n,id,512,&system,&err);
        if (!system || err>0) return 1000000;
        cal=create(name,n,"en",1,&err);
        if (!cal) return 1000001;
#ifdef NB_ZONE_TEST
        opens++;
#endif
        if (zones[cursor].cal) destroy(zones[cursor].cal);
        memcpy(zones[cursor].name,name,2*n);
        zones[cursor].len=n;
        zones[cursor].cal=cal;
        cursor=(cursor+1)%16;
    }
    millis(cal,seconds*1000,&err);
    int raw=get(cal,15,&err), dst=get(cal,16,&err);
    return err>0 ? 1000001 : (raw+dst)/1000;
}
int32_t nb_zone_offset(uint16_t *name,int n,double seconds) {
    AcquireSRWLockExclusive(&lock);
    int result=query(name,n,seconds);
    ReleaseSRWLockExclusive(&lock);
    return result;
}
#else
#include <stdlib.h>
#include <fcntl.h>
#include <limits.h>
#include <unistd.h>
#include <sys/stat.h>

int32_t nb_zone_load(uint16_t *name,int n,uint8_t *buf,int cap) {
    char root[PATH_MAX], path[PATH_MAX], file[PATH_MAX];
    if (!realpath("/usr/share/zoneinfo",root)) return -2;
    size_t len=strlen(root);
    if (n<=0 || n>255 || len+n+2>sizeof path) return -1;
    memcpy(path,root,len);
    path[len]='/';
    for (int i=0;i<n;i++) path[len+1+i]=(char)name[i];
    path[len+1+n]=0;
    if (!realpath(path,file) || strncmp(root,file,len) || file[len]!='/') return -1;
    int fd=open(file,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    if (fd<0) return -1;
    struct stat st;
    int got=0;
    if (!fstat(fd,&st) && S_ISREG(st.st_mode) && st.st_size>0 && st.st_size<=cap) {
        while (got<st.st_size) {
            ssize_t count=read(fd,buf+got,st.st_size-got);
            if (count<=0) { got=0; break; }
            got+=(int)count;
        }
    }
    close(fd);
    return got ? got : -3;
}
int32_t nb_zone_offset(uint16_t *name,int n,double seconds) {
    (void)name; (void)n; (void)seconds;
    return 1000001;
}
#endif
