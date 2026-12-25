// Included only by the optional updater stub.
#include <Security/Security.h>
#include <sys/xattr.h>
#include <spawn.h>
#include <fcntl.h>
#include <removefile.h>
#include <crt_externs.h>
__asm__(".linker_option \"-framework\", \"Security\"\n"
        ".linker_option \"-framework\", \"CoreFoundation\"");
#define MARK "org.nativebit.update"
#define CANDIDATE "candidate.app"
#define remove_all(p) removefile(p,NULL,REMOVEFILE_RECURSIVE)
#define FLOOR CFSTR("NativeBitHighestRollback")
static int live_path(char *path) {
    CFBundleRef app=CFBundleGetMainBundle();
    CFURLRef url=app ? CFBundleCopyBundleURL(app) : NULL;
    if (!url) return 0;
    int ok=CFURLGetFileSystemRepresentation(url,true,(UInt8 *)path,CAP-64);
    CFRelease(url);
    return ok && strrchr(path,'/');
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
    path(s,CANDIDATE);
    if (mkdir1(s->path)) return -3;
    path(s,CANDIDATE "/Contents");
    if (rename(contents,s->path)) return -3;
    path(s,CANDIDATE);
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

static void record_rollback(const char *live, const char *version) {
    (void)live;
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

static int exchange(const char *live, const char *other) {
    return renameatx_np(AT_FDCWD,live,AT_FDCWD,other,RENAME_SWAP)==0;
}

static int still_live(char *live, const char *dir) { (void)live; (void)dir; return 1; }
static int in_use(const char *dir) { (void)dir; return 0; }

static int open_journal(const char *file) {
    return open(file,O_RDWR|O_CLOEXEC|O_NOFOLLOW|O_EXLOCK|O_NONBLOCK);
}

// The mark stays on the bundle, so it moves with the exchange.
static int read_mark(const char *live, char *base, size_t n) {
    ssize_t size=getxattr(live,MARK,base,n,0,0);
    return size>=0 ? (int)size : errno==ENOATTR ? 0 : -1;
}

static int set_mark(const char *app, const char *base) {
    return setxattr(app,MARK,base,strlen(base),0,XATTR_CREATE)==0;
}

static void clear_mark(const char *live) { removexattr(live,MARK,0); }
static int settle(const char *live, const char *dir) { (void)live; (void)dir; return 1; }

static int may_replace(const char *live) {
    if (strstr(live,"/AppTranslocation/")) return -1;
    return access(live,W_OK)==0;
}
