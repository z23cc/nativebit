// Included only by the optional updater stub.
#include <Security/Security.h>
#include <sys/xattr.h>
#include <sys/wait.h>
#include <spawn.h>
#include <signal.h>
#include <fcntl.h>
#include <removefile.h>
#include <crt_externs.h>
__asm__(".linker_option \"-framework\", \"Security\"\n"
        ".linker_option \"-framework\", \"CoreFoundation\"");
// CLI-only clients may have no launch service linked.
__attribute__((weak,noinline)) void nb_launch_close(void) {}

#define MARK "org.nativebit.update"
#define FLOOR CFSTR("NativeBitHighestRollback")
typedef struct {
    char live[CAP], dir[CAP], other[CAP], journal[CAP], version[32];
    int fd, supervisor;
} Swap;

static int live_path(char *path) {
    CFBundleRef app=CFBundleGetMainBundle();
    CFURLRef url=app ? CFBundleCopyBundleURL(app) : NULL;
    if (!url) return 0;
    int ok=CFURLGetFileSystemRepresentation(url,true,(UInt8 *)path,CAP-64);
    CFRelease(url);
    return ok && strrchr(path,'/');
}

static void paths(Swap *t) {
    snprintf(t->journal,CAP,"%s/unconfirmed",t->dir);
    snprintf(t->other,CAP,"%s/candidate.app",t->dir);
}

static int signed_info(SecStaticCodeRef code, CFDictionaryRef *info) {
    if (SecCodeCopySigningInformation(code,kSecCSSigningInformation,info)) return 0;
    CFArrayRef certs=CFDictionaryGetValue(*info,kSecCodeInfoCertificates);
    return certs && CFArrayGetCount(certs)>0;
}

// Use the signed plist, never execute a candidate to ask for its identity.
static int validate(SecStaticCodeRef running, CFURLRef url, CFStringRef id, const char *version) {
    SecStaticCodeRef next=NULL;
    SecRequirementRef req=NULL;
    CFDictionaryRef old=NULL, info=NULL;
    CFStringRef v=CFStringCreateWithCString(NULL,version,kCFStringEncodingASCII);
    int result=-4;
    if (v && signed_info(running,&old) && !SecCodeCopyDesignatedRequirement(running,0,&req) &&
        !SecStaticCodeCreateWithPath(url,0,&next) &&
        !SecStaticCodeCheckValidity(next,kSecCSStrictValidate | kSecCSCheckAllArchitectures |
                                    kSecCSCheckNestedCode,req) && signed_info(next,&info)) {
        CFDictionaryRef plist=CFDictionaryGetValue(info,kSecCodeInfoPList);
        CFTypeRef bid=plist ? CFDictionaryGetValue(plist,kCFBundleIdentifierKey) : NULL;
        CFTypeRef ver=plist ? CFDictionaryGetValue(plist,CFSTR("CFBundleShortVersionString")) : NULL;
        result=id && bid && ver && CFEqual(id,bid) && CFEqual(v,ver) ? 0 : -5;
    }
    if (v) CFRelease(v);
    if (next) CFRelease(next);
    if (req) CFRelease(req);
    if (info) CFRelease(info);
    if (old) CFRelease(old);
    return result;
}

static int check_app(Stage *s) {
    char contents[CAP];
    path(s,"Contents");
    strcpy(contents,s->path);
    path(s,"candidate.app");
    if (mkdir1(s->path)) return -3;
    path(s,"candidate.app/Contents");
    if (rename(contents,s->path)) return -3;
    path(s,"candidate.app");
    CFURLRef url=CFURLCreateFromFileSystemRepresentation(NULL,(UInt8 *)s->path,strlen(s->path),true);
    SecCodeRef me=NULL;
    SecStaticCodeRef running=NULL;
    int result=-4;
    if (url && !SecCodeCopySelf(0,&me) && !SecCodeCopyStaticCode(me,0,&running))
        result=validate(running,url,CFBundleGetIdentifier(CFBundleGetMainBundle()),s->version);
    if (running) CFRelease(running);
    if (me) CFRelease(me);
    if (url) CFRelease(url);
    return result;
}

static CFStringRef previous(void) {
    CFTypeRef value=CFPreferencesCopyAppValue(FLOOR,kCFPreferencesCurrentApplication);
    if (value && CFGetTypeID(value)!=CFStringGetTypeID()) { CFRelease(value); return NULL; }
    return value;
}

int32_t nb_update_previous(uint8_t *out) {
    CFStringRef v=previous();
    if (!v) return 0;
    int ok=CFStringGetCString(v,(char *)out,32,kCFStringEncodingASCII);
    CFRelease(v);
    return ok ? (int)strlen((char *)out) : -1;
}

static void record_rollback(const char *version) {
    CFStringRef old=previous(), v=CFStringCreateWithCString(NULL,version,kCFStringEncodingASCII);
    if (v && (!old || CFStringCompare(v,old,kCFCompareNumerically)==kCFCompareGreaterThan)) {
        CFPreferencesSetAppValue(FLOOR,v,kCFPreferencesCurrentApplication);
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
    }
    if (old) CFRelease(old);
    if (v) CFRelease(v);
}

// Read the executable name from disk after exchange, not from the cached main bundle.
static pid_t launch_app(const char *live) {
    CFURLRef url=CFURLCreateFromFileSystemRepresentation(NULL,(UInt8 *)live,strlen(live),true);
    if (!url) return -1;
    CFDictionaryRef plist=CFBundleCopyInfoDictionaryForURL(url);
    CFRelease(url);
    if (!plist) return -1;
    CFTypeRef name=CFDictionaryGetValue(plist,kCFBundleExecutableKey);
    char leaf[256], exe[CAP], *argv[]={exe,NULL};
    pid_t child=-1;
    if (name && CFGetTypeID(name)==CFStringGetTypeID() &&
        CFStringGetCString(name,leaf,sizeof leaf,kCFStringEncodingUTF8) && !strchr(leaf,'/') &&
        snprintf(exe,CAP,"%s/Contents/MacOS/%s",live,leaf)<CAP) {
        posix_spawnattr_t attr;
        posix_spawn_file_actions_t files;
        if (!posix_spawnattr_init(&attr)) {
            if (!posix_spawn_file_actions_init(&files)) {
                for (int fd=0;fd<=2;fd++) if (fcntl(fd,F_GETFD)>=0)
                    posix_spawn_file_actions_addinherit_np(&files,fd);
                if (!posix_spawnattr_setflags(&attr,POSIX_SPAWN_CLOEXEC_DEFAULT) &&
                    posix_spawn(&child,exe,&files,&attr,argv,*_NSGetEnviron())) child=-1;
                posix_spawn_file_actions_destroy(&files);
            }
            posix_spawnattr_destroy(&attr);
        }
    }
    CFRelease(plist);
    return child;
}

static int exchange(Swap *t) {
    return renameatx_np(AT_FDCWD,t->live,AT_FDCWD,t->other,RENAME_SWAP)==0;
}

static int restore(Swap *t) {
    if (!exchange(t)) { perror("NativeBit rollback"); return 0; }
    record_rollback(t->version);
    removefile(t->dir,NULL,REMOVEFILE_RECURSIVE);
    if (launch_app(t->live)>0) return 1;
    fprintf(stderr,"NativeBit: reopen restored app manually\n");
    return 0;
}

static void retire(Swap *t) {
    removexattr(t->live,MARK,0);
    removefile(t->dir,NULL,REMOVEFILE_RECURSIVE);
}

static int confirmed(int fd) {
    char state;
    return pread(fd,&state,1,0)==1 && state=='Y';
}

static void supervise(Swap *t, int seconds) {
    pid_t pid=launch_app(t->live);
    if (pid>0) {
        uint64_t until=clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)+(uint64_t)seconds*1000000000;
        while (!confirmed(t->fd)) {
            pid_t ended=waitpid(pid,NULL,WNOHANG);
            if (ended==pid || (ended<0 && errno==ECHILD)) break;
            if (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)>=until) {
                kill(pid,SIGKILL);
                while (waitpid(pid,NULL,0)<0 && errno==EINTR) {}
                break;
            }
            usleep(50000);
        }
    }
    if (confirmed(t->fd)) retire(t);
    else restore(t);
}

static int try_swap(Swap *t, int restart, int64_t expires) {
    paths(t);
    // A second reservation cannot replace an unconfirmed update.
    if (getxattr(t->live,MARK,NULL,0,0,0)>=0 || errno!=ENOATTR) return 0;
    t->fd=open(t->journal,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC,0600);
    if (t->fd<0) return 0;
    const char *base=strrchr(t->dir,'/')+1;
    return dprintf(t->fd,"0 %d %s\n",restart ? getpid() : 0,t->version)>0 &&
        !fsync(t->fd) && !setxattr(t->other,MARK,base,strlen(base),0,XATTR_CREATE) &&
        (!expires || nb_update_now()<expires) && exchange(t);
}

static int install(Swap *t, int restart, int64_t expires, int timeout) {
    t->fd=-1;
    int ok=try_swap(t,restart,expires);
    if (restart) {
        nb_launch_close();
        if (ok) supervise(t,timeout);
        else if (launch_app(t->live)<0) fprintf(stderr,"NativeBit: reopen unchanged app manually\n");
    }
    if (t->fd>=0) close(t->fd);
    return ok;
}

static Swap pending;
static atomic_bool waiting;

// Only the new bundle carries the sibling's basename. Before the first swap
// the live bundle therefore cannot discover a half-written journal.
__attribute__((constructor)) static void recover_update(void) {
    Swap *t=&pending;
    char base[32]={0};
    if (!live_path(t->live) || getxattr(t->live,MARK,base,sizeof base,0,0)!=17 ||
        strncmp(base,".nb-update-",11) || strchr(base,'/') || strlen(base)!=17) return;
    strcpy(t->dir,t->live);
    strcpy(strrchr(t->dir,'/')+1,base);
    struct stat st;
    if (lstat(t->dir,&st) || !S_ISDIR(st.st_mode) || st.st_uid!=geteuid() || (st.st_mode&077)) return;
    paths(t);
    t->fd=open(t->journal,O_RDWR|O_CLOEXEC|O_NOFOLLOW|O_EXLOCK|O_NONBLOCK);
    if (t->fd<0) return;
    char line[64]={0};
    if (pread(t->fd,line,sizeof line-1,0)<=0 ||
        sscanf(line+1,"%d %31[0-9.]",&t->supervisor,t->version)!=2) { close(t->fd); return; }
    if (line[0]=='Y') { retire(t); close(t->fd); return; }
    if (line[0]=='2') {
        if (restore(t)) _exit(0);
        close(t->fd);
        return;
    }
    char starts=line[0]+1;
    if (pwrite(t->fd,&starts,1,0)!=1 || fsync(t->fd)) { close(t->fd); return; }
    atomic_store(&waiting,true);
}

void nb_update_presented(void) {
    if (!atomic_exchange(&waiting,false)) return;
    Swap *t=&pending;
    if (pwrite(t->fd,"Y",1,0)==1 && !fsync(t->fd) && getppid()!=t->supervisor) retire(t);
    close(t->fd);
}
