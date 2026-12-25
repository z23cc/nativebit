// Compile inside a disposable fixture. Never launch or swap a system app.
#include <unistd.h>
static int fixture_sync(int fd) {
    return access("full-disk",F_OK)==0 ? -1 : fsync(fd);
}
#define fsync fixture_sync
#include "../packages/nativebit/platform/updates/stage.c"
#include <assert.h>
#include <sys/file.h>

static void log_event(const char *value) {
    FILE *f=fopen("events","a");
    assert(f);
    fprintf(f,"%s\n",value);
    fclose(f);
}

static void check_system_signature(void) {
    CFURLRef url=CFURLCreateWithFileSystemPath(NULL,CFSTR("/System/Applications/TextEdit.app"),
                                               kCFURLPOSIXPathStyle,true);
    CFDictionaryRef plist=CFBundleCopyInfoDictionaryForURL(url);
    SecStaticCodeRef code=NULL;
    assert(plist && !SecStaticCodeCreateWithPath(url,0,&code));
    CFStringRef id=CFDictionaryGetValue(plist,kCFBundleIdentifierKey);
    char version[256];
    assert(CFStringGetCString(CFDictionaryGetValue(plist,CFSTR("CFBundleShortVersionString")),
                              version,sizeof version,kCFStringEncodingUTF8));
    assert(validate(code,url,id,version)==0);
    assert(validate(code,url,id,"0.0.0")==-5);
    assert(validate(code,url,CFSTR("invalid.app"),version)==-5);
    CFRelease(code);
    CFRelease(plist);
    CFRelease(url);
}

int main(int argc, char **argv) {
    uint8_t floor[32]={0};
    if (argc>1 && !strcmp(argv[1],"validate")) {
        check_system_signature();
        return 0;
    }
    if (argc>1 && !strcmp(argv[1],"floor")) {
        record_rollback("","2.10.3");
        record_rollback("","2.2.1");
        assert(nb_update_previous(floor)==6 && !strcmp((char *)floor,"2.10.3"));
        return 0;
    }
    if (argc>1 && !strcmp(argv[1],"confirm")) {
        nb_update_confirm();
        return 0;
    }
    if (argc>1 && !strcmp(argv[1],"readonly")) {
        Stage stage={0};
        assert(!create(&stage));
        return 0;
    }
    if (argc>2) {
        Swap t={0};
        assert(live_path(t.live));
        assert(strstr(t.live,"/Live.app"));
        assert(realpath(argv[2],t.dir));
        strcpy(t.version,"2.10.0");
        int expire=!strcmp(argv[1],"expired");
        int refused=!strcmp(argv[1],"refused");
        if (refused) assert(!chmod(t.live,0555));
        assert(install(&t,strcmp(argv[1],"quit")!=0,expire ? time(NULL)-1 : 0,1)==!(expire || refused));
        return 0;
    }
    int fd=open("instance",O_CREAT|O_RDWR,0600);
    assert(fd>=0 && !flock(fd,LOCK_EX|LOCK_NB));
    if (strstr(argv[0],"/Old")) {
        log_event(nb_update_previous(floor)>0 ? (const char *)floor : "old");
    } else {
        log_event("new");
        if (!access("confirm",F_OK)) { nb_update_presented(); nb_update_presented(); }
        else if (!access("hang",F_OK)) sleep(20);
        else return 17;
    }
    return 0;
}
