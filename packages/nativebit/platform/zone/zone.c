#include <stdint.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>

int32_t nb_zone_load(uint16_t *name,int n,uint8_t *buf,int cap) {
    (void)name; (void)n; (void)buf; (void)cap;
    return 0;
}
// ICU's C API is optional on older Windows builds. Never let ICU silently
// substitute GMT for a name it doesn't know.
int32_t nb_zone_offset(uint16_t *name,int n,double seconds) {
    int result=1000001, err=0;
    HMODULE dll=LoadLibraryExW(L"icu.dll",NULL,LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dll) return result;
#define ICU(fn,r,args) r (__cdecl *fn)args; do { FARPROC f=GetProcAddress(dll,#fn); \
    if (!f) goto done; memcpy(&fn,&f,sizeof fn); } while(0)
    ICU(ucal_getCanonicalTimeZoneID,int,(uint16_t*,int,uint16_t*,int,int8_t*,int*));
    ICU(ucal_open,void*,(uint16_t*,int,const char*,int,int*));
    ICU(ucal_close,void,(void*));
    ICU(ucal_setMillis,void,(void*,double,int*));
    ICU(ucal_get,int,(void*,int,int*));
#undef ICU
    int8_t system=0;
    uint16_t id[512];
    ucal_getCanonicalTimeZoneID(name,n,id,512,&system,&err);
    if (!system || err>0) result=1000000;
    else {
        void *cal=ucal_open(name,n,"en",1,&err);
        if (cal) {
            ucal_setMillis(cal,seconds*1000,&err);
            int raw=ucal_get(cal,15,&err), dst=ucal_get(cal,16,&err);
            if (err<=0) result=(raw+dst)/1000;
            ucal_close(cal);
        }
    }
done:
    FreeLibrary(dll);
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
