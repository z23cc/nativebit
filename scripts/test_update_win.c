// Exercise the actual running EXE and CRT startup, with no windows.
#define _CRT_SECURE_NO_WARNINGS
#include <windows.h>
static BOOL fixture_sync(HANDLE file) {
    if (GetFileAttributesW(L"full-disk")!=INVALID_FILE_ATTRIBUTES) return FALSE;
    return FlushFileBuffers(file);
}
#define FlushFileBuffers fixture_sync
#include "../packages/nativebit/platform/updates/stage.c"
#include <assert.h>
#include <fcntl.h>

static void event(const char *text) {
    FILE *f=fopen("events","a");
    assert(f);
    fprintf(f,"%s\n",text);
    fclose(f);
}

static void close_launch(void) { event("closed"); }

// Keep the loader of the versioned folder in use, as a page does.
static void use_loader(void) {
    Ch assets[24],version[32],name[64],live[CAP],file[CAP];
    if (!app_info(GetModuleHandleW(NULL),assets,version) || !*assets) return;
    assert(live_path(live));
    swprintf(name,64,L"%ls\\WebView2Loader.dll",assets);
    sibling(file,live,name);
    assert(LoadLibraryExW(file,NULL,LOAD_LIBRARY_SEARCH_SYSTEM32));
}

int main(int argc,char **argv) {
    use_loader();
    if (argc>1 && !strcmp(argv[1],"signer")) {
        Ch python[CAP], live[CAP];
        assert(live_path(live));
        assert(GetEnvironmentVariableW(L"TEST_SIGNED_PROGRAM",python,CAP));
        if (trust(python)!=ERROR_SUCCESS) return 33;
        assert(acceptable(python,python) && !acceptable(python,live));
        return 0;
    }
    if (argc>1 && !strcmp(argv[1],"proof")) {
        Ch live[CAP];
        assert(live_path(live));
        int result=exchange(live,L"incoming.exe",L"previous.exe");
        assert(result);
        puts(result==2 ? "REPLACE_FILE_OK" : "RENAME_RUNNING_OK");
        assert(path_exists(live) && path_exists(L"previous.exe"));
        return 0;
    }
    if (argc>1) {
        unsigned char buf[16384];
        _setmode(_fileno(stdin),_O_BINARY);
        assert(fread(buf,1,32,stdin)==32);
        int64_t h=nb_stage_new(buf,(uint8_t *)"2.10.0",6);
        assert(h && h!=-1);
        size_t n;
        while ((n=fread(buf,1,sizeof buf,stdin))) assert(nb_stage_write(h,buf,(int)n));
        assert(nb_stage_finish(h));
        int result=0;
        while (!(result=nb_stage_poll(h,buf))) Sleep(1);
        printf("stage=%d\n",result);
        if (!strcmp(argv[1],"bad")) assert(result<0);
        else {
            assert(result>0);
            nb_update_stop_launch=close_launch;
            int expired=!strcmp(argv[1],"expired");
            assert(install((Stage *)(intptr_t)h,strcmp(argv[1],"quit")!=0,expired?1:0,3000)==!expired);
        }
        nb_stage_drop(h);
        return 0;
    }
    HANDLE instance=CreateFileW(L"instance",GENERIC_WRITE,0,NULL,OPEN_ALWAYS,0,NULL);
    assert(instance!=INVALID_HANDLE_VALUE);
    Ch assets[24],version[32];
    assert(app_info(GetModuleHandleW(NULL),assets,version));
    if (!wcscmp(version,L"1.0.0")) {
        uint8_t previous[32]={0};
        event(nb_update_previous(previous)>0?(char *)previous:"old");
    } else {
        assert(!wcscmp(version,L"2.10.0"));
        Ch file[CAP];
        swprintf(file,CAP,L"%ls\\icons\\star.txt",assets);
        FILE *in=_wfopen(file,L"rb");
        assert(in && fgetc(in)=='s');
        fclose(in);
        event("new");
        if (path_exists(L"hang")) Sleep(30000);
        else if (path_exists(L"frame")) { assert(nb_update_frame); nb_update_frame(); }
        else if (path_exists(L"confirm")) nb_update_confirm();
        else return 17;
    }
    // Allow the worker to reap the old image after the supervisor exits.
    for (int i=0;i<300;i++) {
        WIN32_FIND_DATAW f;
        HANDLE it=FindFirstFileW(L".nb-update-*",&f);
        if (it==INVALID_HANDLE_VALUE) break;
        FindClose(it);
        Sleep(20);
    }
    CloseHandle(instance);
    return 0;
}
