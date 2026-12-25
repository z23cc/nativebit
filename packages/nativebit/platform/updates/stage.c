#define _CRT_SECURE_NO_WARNINGS
#if defined(__linux__) && !defined(__ANDROID__)
#define LINUX_APP
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#endif
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <errno.h>
#ifdef __APPLE__
#include <TargetConditionals.h>
#endif

int64_t nb_update_now(void) { return (int64_t)time(NULL); }
#if defined(_WIN32) || defined(LINUX_APP) || (defined(__APPLE__) && TARGET_OS_OSX)
#ifdef _WIN32
#include <windows.h>
#include <bcrypt.h>
#include <direct.h>
#include <io.h>
typedef wchar_t Ch;
#define open_file(p,m) _wfopen(p,L##m)
#define mkdir1 _wmkdir
#define remove_dir _wrmdir
#define remove_file _wremove
#define ci _strnicmp
#define worker DWORD WINAPI
typedef LONG Atomic;
#define add(a,n) InterlockedExchangeAdd(&(a),n)
#define publish(a,n) InterlockedExchange(&(a),n)
#else
#ifdef LINUX_APP
#include <strings.h>
int nb_update_sha256(const void *data, size_t size, uint8_t *out);
#define mkdir1(p) mkdir(p,0777)
#else
#include <CoreFoundation/CoreFoundation.h>
#include <CommonCrypto/CommonDigest.h>
#define nb_update_sha256(p,n,out) (CC_SHA256(p,(CC_LONG)(n),out)!=NULL)
#define mkdir1(p) mkdir(p,0700)
#endif
#include <unistd.h>
#include <pthread.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <stdatomic.h>
typedef char Ch;
#define open_file fopen
#define remove_dir rmdir
#define remove_file unlink
#define ci strncasecmp
#define worker void *
typedef atomic_int Atomic;
#define add(a,n) atomic_fetch_add(&(a),n)
#define publish(a,n) atomic_store(&(a),n)
#endif

// 4,096 assets and what the largest package, that of Linux, puts beside them.
enum { CAP = 4096, MAX_FILES = 4106 };
typedef struct { char *name; const uint8_t *data; unsigned length; } Entry;
typedef struct {
    Ch path[CAP]; int root, count;
    FILE *file;
    char version[32];
    Ch live[CAP];
#ifdef _WIN32
    Ch assets[24],exe[CAP];
    int reuse;
#endif
#ifdef LINUX_APP
    int lock;
#endif
    int installed;
    Atomic refs, result;
    uint8_t digest[32], meta[16384];
    Entry entries[MAX_FILES];
} Stage;

static void path(Stage *s, const char *name) {
    int i = s->root;
    s->path[i++] = '/';
    while (*name) s->path[i++] = *name++;
    s->path[i] = 0;
}

#ifdef _WIN32
#include "install_windows.h"
#else
#ifdef LINUX_APP
#include "install_linux.h"
#else
#include "install_macos.h"
#endif
#include "install_posix.h"
#endif

static int create(Stage *s) {
#ifdef _WIN32
    if (!live_path(s->live)) return 0;
    wcscpy(s->path,s->live);
    uint64_t token;
    if (BCryptGenRandom(NULL,(PUCHAR)&token,8,BCRYPT_USE_SYSTEM_PREFERRED_RNG)) return 0;
    wchar_t *base = wcsrchr(s->path,L'\\');
    if (!base) return 0;
    swprintf(base,48,L"\\.nb-update-%016llx",(unsigned long long)token);
    s->root = (int)wcslen(s->path);
    return !mkdir1(s->path);
#else
    if (!live_path(s->live)) return 0;
#ifdef LINUX_APP
    finish_confirmed();
    sweep(s->live);
#endif
    int ready=may_replace(s->live);
    if (ready<=0) return ready;
    strcpy(s->path,s->live);
    char *base=strrchr(s->path,'/');
    strcpy(base,"/.nb-update-XXXXXX");
    s->root = (int)strlen(s->path);
    if (!mkdtemp(s->path)) return 0;
#ifdef LINUX_APP
    if ((s->lock=begin_stage(s->path))<0) { remove_all(s->path); return 0; }
#endif
    return 1;
#endif
}

void nb_stage_drop(int64_t handle) {
    Stage *s = (Stage *)(intptr_t)handle;
    if (add(s->refs,-1) != 1) return;
    if (s->file) fclose(s->file);
#ifndef _WIN32
    for (int i=0; i<s->count; ++i) free(s->entries[i].name);
    s->path[s->root]=0;
    if (!s->installed) remove_all(s->path);
#ifdef LINUX_APP
    close(s->lock);
#endif
#else
    path(s,"payload.zip"); remove_file(s->path);
    for (int i=0; i<s->count; ++i) {
        char *name = s->entries[i].name;
        path(s,name); remove_file(s->path);
        for (int j=s->root+(int)strlen(name); j>s->root; --j)
            if (s->path[j]=='/') { s->path[j]=0; remove_dir(s->path); }
        free(name);
    }
    s->path[s->root]=0; remove_dir(s->path);
#endif
    free(s);
}

int64_t nb_stage_new(uint8_t *digest, uint8_t *version, int32_t len) {
    Stage *s = calloc(1,sizeof *s);
    if (!s) return 0;
    int ready=create(s);
    if (ready<=0) { free(s); return ready; }
    if (len>0 && len<32) memcpy(s->version,version,len);
    publish(s->refs,1);
    memcpy(s->digest,digest,32);
    path(s,"payload.zip");
    s->file = open_file(s->path,"w+bx");
    if (!s->file) { nb_stage_drop((intptr_t)s); return 0; }
    return (intptr_t)s;
}

int32_t nb_stage_write(int64_t h, uint8_t *data, int32_t n) {
    return fwrite(data,1,n,((Stage *)(intptr_t)h)->file)==(size_t)n;
}

static unsigned u16(const uint8_t *b) { return b[0] | (b[1]<<8); }
static unsigned u32(const uint8_t *b) { return u16(b) | (u16(b+2)<<16); }

static int portable(const char *p) {
    while (*p) {
        size_t n = strcspn(p,"/"), stem = strcspn(p,"./");
        if (!n || *p=='.' || p[n-1]=='.' || p[n-1]==' ' || (p[n] && !p[n+1])) return 0;
        while (stem && p[stem-1]==' ') --stem;
        if (stem==3 && (!ci(p,"con",3) || !ci(p,"aux",3) || !ci(p,"prn",3) || !ci(p,"nul",3))) return 0;
        if (stem==4 && (!ci(p,"lpt",3) || !ci(p,"com",3)) && p[3]>='0' && p[3]<='9') return 0;
        p += n + (p[n]!=0);
    }
    return 1;
}

// Sort by folded components so alternate spellings of a directory are adjacent.
static int compare(const void *a,const void *b) {
    const char *p=((const Entry *)a)->name, *q=((const Entry *)b)->name;
    for (;;) {
        size_t m=strcspn(p,"/"), n=strcspn(q,"/");
        int r=ci(p,q,m<n?m:n);
        if (r || m!=n || !p[m] || !q[n]) return r?r:m!=n?(int)m-(int)n:p[m]-q[n];
        p+=m+1; q+=n+1;
    }
}

static int extract(Stage *s, const uint8_t *buf, unsigned len) {
    if (len<22) return -2;
    const uint8_t *end=buf+len-22;
    unsigned count=u16(end+10), pos=u32(end+16), start=pos, offset=0, mask=0, assets=0;
    if (u32(end)!=0x06054b50 || u32(end+4) || count!=u16(end+8) || count>MAX_FILES ||
        u16(end+20) || pos>len-22 || u32(end+12)!=len-22-pos) return -2;
#ifdef _WIN32
    const char *fixed[]={"nativebit.update"};
    char folder[25]={0};
#elif defined(LINUX_APP)
    const char *fixed[]={CANDIDATE "/nativebit.update",CANDIDATE "/nativebit.info"};
#else
    const char *fixed[]={"Contents/Resources/nativebit.update","Contents/Info.plist",
        "Contents/Resources/nativebit.info","Contents/_CodeSignature/CodeResources",
        "Contents/CodeResources","Contents/Resources/AppIcon.icns"};
#endif
    int meta=0;
    for (unsigned i=0;i<count;i++) {
        if (len-22-pos<46 || start-offset<30) return -2;
        const uint8_t *c=buf+pos, *l=buf+offset;
        unsigned n=u16(c+28), size=u32(c+20), mode=u16(c+40)&0170000;
        if (u32(c)!=0x02014b50 || u32(l)!=0x04034b50 || u32(c+42)!=offset ||
            u32(c+8) || u32(c+30) || u16(c+34) || (mode && mode!=0100000) ||
            u16(l+28) || memcmp(c+6,l+4,24) || size!=u32(c+24) ||
            !n || n>=CAP-s->root-2U || n>len-22-pos-46 || n>start-offset-30 ||
            size>start-offset-30-n || memcmp(c+46,l+30,n)) return -2;
        pos+=46+n; offset+=30+n+size;
        char *name=calloc(n+1,1);
        if (!name) return -3;
        memcpy(name,c+46,n);
        for (unsigned j=0;j<n;j++) if (!name[j] || !strchr("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_ .-/",name[j])) {
            free(name); return -2;
        }
        if (!portable(name)) { free(name); return -2; }
        Entry *e=&s->entries[s->count++];
        e->name=name; e->length=size; e->data=l+30+n;
        unsigned j=0;
        while (j<sizeof(fixed)/sizeof(*fixed) && strcmp(name,fixed[j])) j++;
        if (j<sizeof(fixed)/sizeof(*fixed)) {
            mask|=1U<<j;
            if (!j) {
                if (!size || size>sizeof s->meta) return -2;
                memcpy(s->meta,e->data,size); meta=(int)size;
            }
            continue;
        }
#ifdef _WIN32
        if (n>4 && !strchr(name,'/') && !strcmp(name+n-4,".exe") && !(mask&64)) mask|=64;
        else if (n>24 && !strncmp(name,"assets-",7) && name[23]=='/' &&
                 strspn(name+7,"0123456789abcdef")==16 && (!folder[0] || !strncmp(folder,name,24))) {
            memcpy(folder,name,24); assets++;
        } else return -2;
#elif defined(LINUX_APP)
        if (strncmp(name,CANDIDATE "/",sizeof CANDIDATE)) return -2;
        const char *file=name+sizeof CANDIDATE;
        if (!strcmp(file,leaf)) mask|=64;
        else if (!strncmp(file,"assets/",7)) assets++;
        else if (strchr(file,'/') || !beside(file)) return -2;
#else
        if (!strncmp(name,"Contents/MacOS/",15) && !strchr(name+15,'/') && !(mask&64)) mask|=64;
        else if (!strncmp(name,"Contents/Resources/assets/",26)) assets++;
        else return -2;
#endif
    }
#ifdef _WIN32
    if (mask!=65) return -2;
#elif defined(LINUX_APP)
    if (mask!=67) return -2;
#else
    if ((mask&79)!=79) return -2;
#endif
    if (assets>4096 || pos!=len-22 || offset!=start) return -2;
    qsort(s->entries,count,sizeof(Entry),compare);
    for (int i=0;i<s->count;i++) {
        Entry *e=&s->entries[i];
        if (i) {
            const char *a=s->entries[i-1].name,*b=e->name;
            if (!compare(e-1,e)) return -2;
            while (*a && *a==*b) { a++; b++; }
            if (ci(a,b,strcspn(a,"/"))==0 && strcspn(a,"/")==strcspn(b,"/")) return -2;
        }
        if (add(s->refs,0)==1) return -3;
        path(s,e->name);
        for (int j=s->root+1;s->path[j];j++) if (s->path[j]=='/') {
            s->path[j]=0;
            if (mkdir1(s->path) && errno!=EEXIST) return -3;
            s->path[j]='/';
        }
        FILE *out=open_file(s->path,"wbx");
        if (!out) return -3;
        int ok=fwrite(e->data,1,e->length,out)==e->length;
        if (fclose(out) || !ok) return -3;
#ifdef LINUX_APP
        if (runs(e->name+sizeof CANDIDATE) && chmod(s->path,0755)) return -3;
#elif !defined(_WIN32)
        if (!strncmp(e->name,"Contents/MacOS/",15) && chmod(s->path,0755)) return -3;
#endif
    }
    return meta;
}

static worker verify_stage(void *ctx) {
    Stage *s=ctx;
    int result=-3;
    uint8_t hash[32];
    long n=ftell(s->file);
    if (n>0 && n<=268435456 && !fflush(s->file)) {
#ifdef _WIN32
        HANDLE file=(HANDLE)_get_osfhandle(_fileno(s->file));
        HANDLE map=CreateFileMappingW(file,NULL,PAGE_READONLY,0,0,NULL);
        uint8_t *data=map?MapViewOfFile(map,FILE_MAP_READ,0,0,0):NULL;
        BCRYPT_ALG_HANDLE alg=NULL;
        if (data && !BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,NULL,0) &&
            !BCryptHash(alg,NULL,0,data,n,hash,32))
            result=memcmp(hash,s->digest,32)?-1:extract(s,data,n);
        if (result>0) result=check_app(s,result,alg);
        if (alg) BCryptCloseAlgorithmProvider(alg,0);
        if (data) UnmapViewOfFile(data);
        if (map) CloseHandle(map);
#else
        uint8_t *data=mmap(NULL,n,PROT_READ,MAP_PRIVATE,fileno(s->file),0);
        if (data!=MAP_FAILED) {
            if (nb_update_sha256(data,n,hash))
                result=memcmp(hash,s->digest,32)?-1:extract(s,data,(unsigned)n);
            munmap(data,n);
            if (result>0) {
                int error=check_app(s);
                if (error) result=error;
            }
        }
#endif
    }
    publish(s->result,result);
    nb_stage_drop((intptr_t)s);
    return 0;
}

int32_t nb_stage_finish(int64_t h) {
    Stage *s=(Stage *)(intptr_t)h;
    add(s->refs,1);
#ifdef _WIN32
    HANDLE thread=CreateThread(NULL,0,verify_stage,s,0,NULL);
    if (thread) { CloseHandle(thread); return 1; }
#else
    pthread_t thread;
    if (!pthread_create(&thread,NULL,verify_stage,s)) { pthread_detach(thread); return 1; }
#endif
    nb_stage_drop(h);
    return 0;
}

int32_t nb_stage_poll(int64_t h,uint8_t *out) {
    Stage *s=(Stage *)(intptr_t)h;
    int n=add(s->result,0);
    if (n>0) memcpy(out,s->meta,n);
    return n;
}
#else
int64_t nb_stage_new(uint8_t *hash,uint8_t *v,int32_t n) { return 0; }
int32_t nb_stage_write(int64_t h,uint8_t *p,int32_t n) { return 0; }
int32_t nb_stage_finish(int64_t h) { return 0; }
int32_t nb_stage_poll(int64_t h,uint8_t *out) { return -3; }
void nb_stage_drop(int64_t h) {}
#endif

#if defined(_WIN32) || defined(LINUX_APP) || (defined(__APPLE__) && TARGET_OS_OSX)
void nb_update_retain(int64_t h) {
    Stage *s=(Stage *)(intptr_t)h;
    add(s->refs,1);
}

void nb_update_install(int64_t h,int32_t restart,int64_t expires) {
    Stage *s=(Stage *)(intptr_t)h;
    if (s->installed || add(s->result,0)<=0) return;
#ifdef _WIN32
    s->installed=install(s,restart,expires,60000);
#else
    Swap t={0};
    strcpy(t.live,s->live);
    memcpy(t.dir,s->path,s->root);
    strcpy(t.version,s->version);
    path(s,"payload.zip");
    unlink(s->path);
    s->installed=install(&t,restart,expires,60);
#endif
    if (!s->installed) fprintf(stderr,"NativeBit: did not install update\n");
}
#else
int32_t nb_update_previous(uint8_t *out) { (void)out; return 0; }
void nb_update_retain(int64_t h) { (void)h; }
void nb_update_install(int64_t h,int32_t restart,int64_t expires) {
    (void)h; (void)restart; (void)expires;
}
#endif

void nb_update_confirm(void) {
#if defined(_WIN32) || defined(LINUX_APP) || (defined(__APPLE__) && TARGET_OS_OSX)
    nb_update_presented();
#endif
}
