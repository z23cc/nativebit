// Included by stage.c on Windows x64 only.
#include <wintrust.h>
#include <softpub.h>
#include <wchar.h>
#ifdef _MSC_VER
#pragma comment(lib,"wintrust.lib")
#pragma comment(lib,"bcrypt.lib")
#endif

__declspec(selectany) void (*nb_update_stop_launch)(void)=NULL;
__declspec(selectany) void (*nb_update_frame)(void)=NULL;

static int path_exists(const Ch *p) { return GetFileAttributesW(p)!=INVALID_FILE_ATTRIBUTES; }

static int live_path(Ch *live) {
    DWORD n=GetModuleFileNameW(NULL,live,CAP);
    return n && n<CAP-128 && wcsrchr(live,L'\\');
}

static void sibling(Ch *out,const Ch *file,const Ch *leaf) {
    size_t offset=wcsrchr(file,L'\\')-file+1;
    wmemcpy(out,file,offset);
    wcscpy(out+offset,leaf);
}

static LONG trust(Ch *file) {
    GUID action=WINTRUST_ACTION_GENERIC_VERIFY_V2;
    WINTRUST_FILE_INFO fi={0};
    WINTRUST_DATA data={0};
    fi.cbStruct=sizeof fi; fi.pcwszFilePath=file;
    data.cbStruct=sizeof data; data.dwUIChoice=WTD_UI_NONE;
    data.dwUnionChoice=WTD_CHOICE_FILE; data.pFile=&fi;
    data.dwProvFlags=WTD_CACHE_ONLY_URL_RETRIEVAL;
    return WinVerifyTrust((HWND)INVALID_HANDLE_VALUE,&action,&data);
}

static int acceptable(Ch *live,Ch *next) {
    return trust(live)==TRUST_E_NOSIGNATURE || trust(next)==ERROR_SUCCESS;
}

static const void *resource(HMODULE mod,int id,DWORD *n) {
    HRSRC r=FindResourceW(mod,MAKEINTRESOURCEW(id),MAKEINTRESOURCEW(10));
    if (!r || !(*n=SizeofResource(mod,r))) return NULL;
    return LockResource(LoadResource(mod,r));
}

static int folder_name(const Ch *p) {
    return wcslen(p)==23 && !wcsncmp(p,L"assets-",7) && wcsspn(p+7,L"0123456789abcdef")==16;
}

static int app_info(HMODULE mod,Ch *assets,Ch *version) {
    DWORD bytes;
    const Ch *raw=resource(mod,30001,&bytes);
    if (!raw || bytes%2 || bytes>4096) return 0;
    Ch buf[2049]; memcpy(buf,raw,bytes); buf[bytes/2]=0;
    Ch *p=buf;
    for (int i=0;i<4;i++) {
        if (!*p) return 0;
        if (i==1) {
            if (wcslen(p)>29 || p[wcsspn(p,L"0123456789.")]) return 0;
            wcscpy(version,p);
        }
        p+=wcslen(p);
        if (p==buf+bytes/2) { assets[0]=0; return i==3; }
        p++;
    }
    if (!folder_name(p) || p+23!=buf+bytes/2) return 0;
    wcscpy(assets,p);
    return 1;
}

static int by_name(const void *a,const void *b) {
    return strcmp(((Entry *)a)->name,((Entry *)b)->name);
}

static int match_file(Ch *relative,Ch *dir,WIN32_FIND_DATAW *f,Stage *s) {
    char name[CAP];
    if (!WideCharToMultiByte(CP_UTF8,0,relative,-1,name,CAP,NULL,NULL)) return 0;
    for (char *c=name;*c;c++) if (*c=='\\') *c='/';
    Entry key={name,NULL,0};
    Entry *e=bsearch(&key,s->entries,s->count,sizeof(Entry),by_name);
    FILE *in=e?_wfopen(dir,L"rb"):NULL;
    int ok=in && !f->nFileSizeHigh && f->nFileSizeLow==e->length;
    for (unsigned j=0;ok && j<e->length;) {
        uint8_t buf[8192];
        unsigned len=e->length-j>sizeof buf?sizeof buf:e->length-j;
        ok=fread(buf,1,len,in)==len && !memcmp(buf,e->data+j,len);
        j+=len;
    }
    if (in) fclose(in);
    return ok;
}

// Check an existing immutable directory against all archive entries,
// including spelling, extra files and reparse points. Never open it for write.
static int match_tree(Ch *dir,int prefix,Stage *s,int *count) {
    size_t n=wcslen(dir);
    DWORD attrs=GetFileAttributesW(dir);
    if (!(attrs&FILE_ATTRIBUTE_DIRECTORY) || (attrs&FILE_ATTRIBUTE_REPARSE_POINT) || n+258>=CAP) return 0;
    wcscpy(dir+n,L"\\*");
    WIN32_FIND_DATAW f;
    HANDLE it=FindFirstFileW(dir,&f);
    if (it==INVALID_HANDLE_VALUE) return 0;
    int ok=1;
    do {
        if (!wcscmp(f.cFileName,L".") || !wcscmp(f.cFileName,L"..")) continue;
        wcscpy(dir+n+1,f.cFileName);
        if (f.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT) { ok=0; break; }
        if (f.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY) ok=match_tree(dir,prefix,s,count);
        else {
            ok=match_file(dir+prefix,dir,&f,s);
            (*count)++;
        }
        if (!ok) break;
    } while (FindNextFileW(it,&f));
    ok=ok && GetLastError()==ERROR_NO_MORE_FILES;
    FindClose(it); dir[n]=0;
    return ok;
}

static int check_assets(Stage *s,BCRYPT_ALG_HANDLE alg) {
    BCRYPT_HASH_HANDLE hash=NULL;
    if (BCryptCreateHash(alg,&hash,NULL,0,NULL,0,0)) return 0;
    int ok=1, files=0;
    uint8_t digest[32];
    for (int i=0;i<s->count && ok;i++) {
        Entry e=s->entries[i];
        if (!strchr(e.name,'/')) continue;
        char *name=e.name+24;
        uint64_t sizes[]={strlen(name),e.length};
        files++;
        ok=!strncmp(e.name,"assets-",7) && !BCryptHashData(hash,(PUCHAR)sizes,16,0) &&
           !BCryptHashData(hash,(PUCHAR)name,(ULONG)sizes[0],0) &&
           !BCryptHashData(hash,(PUCHAR)e.data,e.length,0);
    }
    ok=ok && !BCryptFinishHash(hash,digest,32,0);
    BCryptDestroyHash(hash);
    if (!ok || !*s->assets) return ok && !files;
    for (int i=0;i<16;i++) if (s->assets[7+i]!=L"0123456789abcdef"[(digest[i/2]>>(i%2?0:4))&15]) return 0;
    Ch dest[CAP];
    sibling(dest,s->live,s->assets);
    if (path_exists(dest)) {
        int seen=0;
        if (!match_tree(dest,(int)wcslen(dest)-23,s,&seen) || seen!=files) return 0;
        s->reuse=1;
    }
    return 1;
}

static int check_app(Stage *s,int meta,BCRYPT_ALG_HANDLE alg) {
    qsort(s->entries,s->count,sizeof(Entry),by_name);
    Ch folder[24]={0}, version[32];
    for (int i=0;i<s->count;i++) {
        char *p=s->entries[i].name;
        if (strchr(p,'/')) swprintf(folder,24,L"%.23hs",p);
        else if (strcmp(p,"nativebit.update")) {
            path(s,p);
            wcscpy(s->exe,s->path);
        }
    }
    if (!acceptable(s->live,s->exe)) return -4;
    HMODULE mod=LoadLibraryExW(s->exe,NULL,LOAD_LIBRARY_AS_DATAFILE_EXCLUSIVE|LOAD_LIBRARY_AS_IMAGE_RESOURCE);
    if (!mod) return -5;
    DWORD size;
    const void *data=resource(mod,30002,&size);
    int ok=data && size==(DWORD)meta && !memcmp(data,s->meta,meta) && app_info(mod,s->assets,version);
    FreeLibrary(mod);
    Ch expected[32];
    swprintf(expected,32,L"%hs",s->version);
    if (!ok || wcscmp(version,expected) || (*folder && wcscmp(folder,s->assets))) return -5;
    return check_assets(s,alg)?meta:-2;
}

typedef struct {
    char starts, version[32];
    DWORD owner, reuse;
    Ch leaf[256], previous[32], before[24], after[24];
} Record;
typedef struct {
    Record r;
    Ch live[CAP],dir[CAP],old[CAP],bad[CAP],log[CAP];
    HANDLE file;
} Swap;
static Swap pending;
static LONG waiting;

static void paths(Swap *t) {
    swprintf(t->log,CAP,L"%ls\\unconfirmed",t->dir);
    swprintf(t->old,CAP,L"%ls\\!old-%ls.exe",t->dir,t->r.previous);
    swprintf(t->bad,CAP,L"%ls\\!failed.exe",t->dir);
}

static int io_record(Swap *t,int write) {
    DWORD n=0;
    if (SetFilePointer(t->file,0,NULL,FILE_BEGIN)!=0) return 0;
    return (write ? WriteFile(t->file,&t->r,sizeof t->r,&n,NULL) && FlushFileBuffers(t->file)
                  : ReadFile(t->file,&t->r,sizeof t->r,&n,NULL)) && n==sizeof t->r;
}

int32_t nb_update_previous(uint8_t *out) {
    Ch live[CAP];
    if (!live_path(live)) return -1;
    FILE *f=_wfopen(wcscat(live,L".nb-rollback"),L"rb");
    if (!f) return errno==ENOENT?0:-1;
    int n=(int)fread(out,1,32,f);
    fclose(f);
    return n && n<32?n:-1;
}

static void record_rollback(Swap *t) {
    char old[32]={0};
    int a,b,c,x,y,z;
    if (nb_update_previous((uint8_t *)old)>0 && sscanf(old,"%d.%d.%d",&a,&b,&c)==3 &&
        sscanf(t->r.version,"%d.%d.%d",&x,&y,&z)==3 &&
        (a>x || (a==x && (b>y || (b==y && c>=z))))) return;
    Ch temp[CAP], file[CAP];
    swprintf(temp,CAP,L"%ls\\floor",t->dir);
    swprintf(file,CAP,L"%ls.nb-rollback",t->live);
    FILE *f=_wfopen(temp,L"wbx");
    if (!f) return;
    int ok=fputs(t->r.version,f)>=0;
    if (!fclose(f) && ok) MoveFileExW(temp,file,MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH);
}

static HANDLE launch_app(const Ch *live) {
    STARTUPINFOW start={0};
    PROCESS_INFORMATION pi;
    start.cb=sizeof start;
    Ch command[CAP];
    swprintf(command,CAP,L"\"%ls\"",live);
    if (!CreateProcessW(live,command,NULL,NULL,FALSE,0,NULL,NULL,&start,&pi)) return NULL;
    CloseHandle(pi.hThread);
    return pi.hProcess;
}

// ReplaceFile may itself move the original before reporting failure.
static int exchange(Ch *live,Ch *next,Ch *retired) {
    if (ReplaceFileW(live,next,retired,0,NULL,NULL)) return 2;
    if (path_exists(retired)) {
        if (!path_exists(live)) MoveFileW(retired,live);
        return 0;
    }
    if (!MoveFileW(live,retired)) return 0;
    if (MoveFileW(next,live)) return 1;
    MoveFileW(retired,live);
    return 0;
}

static int relaunch(Swap *t) {
    HANDLE child=launch_app(t->live);
    if (child) { CloseHandle(child); return 1; }
    fprintf(stderr,"NativeBit: reopen app manually\n");
    return 0;
}

static int restore(Swap *t) {
    if (!exchange(t->live,t->old,t->bad)) return 0;
    record_rollback(t);
    t->r.starts='R'; t->r.owner=GetCurrentProcessId();
    io_record(t,1);
    CloseHandle(t->file); t->file=NULL;
    return relaunch(t);
}

static void supervise(Swap *t,DWORD timeout) {
    HANDLE child=launch_app(t->live);
    if (child) {
        ULONGLONG until=GetTickCount64()+timeout;
        while (!io_record(t,0) || t->r.starts!='Y') {
            if (WaitForSingleObject(child,50)==WAIT_OBJECT_0) break;
            if (GetTickCount64()>=until) {
                TerminateProcess(child,1);
                WaitForSingleObject(child,INFINITE);
                break;
            }
        }
        CloseHandle(child);
    }
    if (io_record(t,0) && t->r.starts!='Y') restore(t);
}

static void remove_tree(Ch *dir) {
    size_t n=wcslen(dir);
    if (n+258>=CAP || GetFileAttributesW(dir)&FILE_ATTRIBUTE_REPARSE_POINT) return;
    wcscpy(dir+n,L"\\*");
    WIN32_FIND_DATAW f;
    HANDLE it=FindFirstFileW(dir,&f);
    if (it==INVALID_HANDLE_VALUE) return;
    do {
        if (!wcscmp(f.cFileName,L".") || !wcscmp(f.cFileName,L"..") ||
            (f.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)) continue;
        wcscpy(dir+n+1,f.cFileName);
        if (f.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY) remove_tree(dir);
        else DeleteFileW(dir);
    } while (FindNextFileW(it,&f));
    FindClose(it); dir[n]=0; RemoveDirectoryW(dir);
}

// Keep content-addressed assets when any sibling executable may still need them.
static void retire_assets(Swap *t,const Ch *folder) {
    if (!folder_name(folder) || !wcscmp(t->r.before,t->r.after)) return;
    Ch dir[CAP], active[24], version[32];
    if (!app_info(NULL,active,version) || !wcscmp(active,folder)) return;
    sibling(dir,t->live,L"*.exe");
    WIN32_FIND_DATAW f;
    HANDLE it=FindFirstFileW(dir,&f);
    if (it==INVALID_HANDLE_VALUE) return;
    int alone=1;
    do { if (_wcsicmp(f.cFileName,t->r.leaf)) alone=0; } while (FindNextFileW(it,&f));
    FindClose(it);
    if (alone) { sibling(dir,t->live,folder); remove_tree(dir); }
}

// A running retired image cannot be deleted until its supervisor exits.
static worker retire(void *ctx) {
    Swap *t=ctx;
    HANDLE owner=OpenProcess(SYNCHRONIZE,FALSE,t->r.owner);
    if (owner) { WaitForSingleObject(owner,65000); CloseHandle(owner); }
    int failed=t->r.starts=='R';
    Ch *exe=failed?t->bad:t->old;
    if (DeleteFileW(exe) || GetLastError()==ERROR_FILE_NOT_FOUND) {
        if (!failed || !t->r.reuse) retire_assets(t,failed?t->r.after:t->r.before);
        DeleteFileW(t->log);
    }
    CloseHandle(t->file); RemoveDirectoryW(t->dir); free(t);
    return 0;
}

static void cleanup(Swap *t) {
    Swap *copy=malloc(sizeof *t);
    if (copy) {
        *copy=*t;
        HANDLE thread=CreateThread(NULL,0,retire,copy,0,NULL);
        if (thread) { CloseHandle(thread); return; }
        free(copy);
    }
    CloseHandle(t->file);
}

static void nb_update_presented(void) {
    if (!InterlockedExchange(&waiting,0)) return;
    pending.r.starts='Y';
    if (io_record(&pending,1)) cleanup(&pending);
    else CloseHandle(pending.file);
}

static HANDLE journal(Swap *t,DWORD disposition) {
    return CreateFileW(t->log,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE|
        FILE_SHARE_DELETE,NULL,disposition,FILE_FLAG_OPEN_REPARSE_POINT,NULL);
}

static void recover_update(void) {
    Swap *t=&pending;
    if (!live_path(t->live)) return;
    sibling(t->dir,t->live,L".nb-update-*");
    WIN32_FIND_DATAW f;
    HANDLE it=FindFirstFileW(t->dir,&f);
    if (it==INVALID_HANDLE_VALUE) return;
    do {
        if (f.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT || wcslen(f.cFileName)!=27 ||
            wcsspn(f.cFileName+11,L"0123456789abcdef")!=16) continue;
        sibling(t->dir,t->live,f.cFileName);
        swprintf(t->log,CAP,L"%ls\\unconfirmed",t->dir);
        t->file=journal(t,OPEN_EXISTING);
        if (t->file==INVALID_HANDLE_VALUE) continue;
        if (!LockFile(t->file,4096,0,1,0) || !io_record(t,0) || t->r.leaf[255] ||
            t->r.version[31] || t->r.previous[31] || t->r.before[23] || t->r.after[23] ||
            t->r.previous[wcsspn(t->r.previous,L"0123456789.")] ||
            _wcsicmp(wcsrchr(t->live,L'\\')+1,t->r.leaf)) { CloseHandle(t->file); continue; }
        paths(t);
        if (t->r.starts=='Y' || t->r.starts=='R') { cleanup(t); continue; }
        Ch assets[24], version[32], expected[32];
        swprintf(expected,32,L"%hs",t->r.version);
        if (!app_info(NULL,assets,version) || wcscmp(version,expected) || !path_exists(t->old)) {
            CloseHandle(t->file);
            continue;
        }
        if (t->r.starts=='2') {
            if (restore(t)) ExitProcess(0);
            if (t->file) CloseHandle(t->file);
            break;
        }
        t->r.starts++;
        if (!io_record(t,1)) { CloseHandle(t->file); break; }
        nb_update_frame=nb_update_presented;
        InterlockedExchange(&waiting,1);
        break;
    } while (FindNextFileW(it,&f));
    FindClose(it);
}

#ifdef _MSC_VER
#pragma section(".CRT$XCU",read)
#pragma comment(linker,"/include:nb_update_init")
__declspec(allocate(".CRT$XCU")) void (__cdecl *nb_update_init)(void)=recover_update;
#else
__attribute__((constructor)) static void nb_update_init(void) { recover_update(); }
#endif

static int try_swap(Swap *t,Stage *s,int restart,int64_t expires) {
    wcscpy(t->live,s->live);
    wmemcpy(t->dir,s->path,s->root);
    wcscpy(t->r.leaf,wcsrchr(t->live,L'\\')+1);
    strcpy(t->r.version,s->version);
    t->r.owner=restart?GetCurrentProcessId():0;
    t->r.starts='0';
    wcscpy(t->r.after,s->assets);
    t->r.reuse=s->reuse;
    if (InterlockedCompareExchange(&waiting,0,0) || !app_info(NULL,t->r.before,t->r.previous)) return 0;
    paths(t);
    t->file=journal(t,CREATE_NEW);
    if (t->file==INVALID_HANDLE_VALUE) { t->file=NULL; return 0; }
    if (!io_record(t,1) || (expires && nb_update_now()>=expires)) return 0;
    if (*s->assets && !s->reuse) {
        Ch from[CAP],to[CAP];
        swprintf(from,CAP,L"%ls\\%ls",t->dir,s->assets);
        sibling(to,t->live,s->assets);
        if (!path_exists(from) && !CreateDirectoryW(from,NULL)) return 0;
        if (!MoveFileW(from,to)) return 0;
    }
    if ((!expires || nb_update_now()<expires) && exchange(t->live,s->exe,t->old)) return 1;
    if (!s->reuse && *s->assets) retire_assets(t,s->assets);
    return 0;
}

static int install(Stage *s,int restart,int64_t expires,DWORD timeout) {
    Swap t={0};
    int ok=try_swap(&t,s,restart,expires);
    if (!ok && t.file) DeleteFileW(t.log);
    if (restart) {
        if (nb_update_stop_launch) nb_update_stop_launch();
        if (ok) supervise(&t,timeout);
        else relaunch(&t);
    }
    if (t.file) CloseHandle(t.file);
    return ok;
}
