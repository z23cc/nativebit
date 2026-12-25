// Exercise the running program, its startup hook and the real archive reader, with no windows.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/stat.h>
// STOP_AT=n ends the process before the n-th step that a power cut could separate.
static void step(void) {
    static int count;
    const char *at=getenv("STOP_AT");
    if (at && !access("armed",F_OK) && ++count==atoi(at)) _exit(99);
}
static int fixture_sync(int fd) {
    step();
    return access("full-disk",F_OK)==0 ? -1 : fsync(fd);
}
static int fixture_swap(int a, const char *from, int b, const char *to, unsigned flags) {
    step();
    // HOLD stops the process at the last moment before the exchange.
    if (getenv("HOLD") && !access("armed",F_OK)) {
        puts("holding");
        fflush(stdout);
        while (access("release",F_OK)) usleep(10000);
    }
    int result=renameat2(a,from,b,to,flags);
    step();
    return result;
}
static ssize_t fixture_pwrite(int fd, const void *p, size_t n, off_t at) {
    step();
    return pwrite(fd,p,n,at);
}
static int fixture_unlink(const char *file) {
    step();
    return unlink(file);
}
static int fixture_remove(const char *file) {
    step();
    return remove(file);
}
#define fsync fixture_sync
#define renameat2 fixture_swap
#define pwrite fixture_pwrite
#define unlink fixture_unlink
#define remove fixture_remove
#include "../packages/nativebit/platform/updates/stage.c"
#include <assert.h>
int32_t nb_update_read(uint8_t *out);

static void event(const char *text) {
    FILE *f=fopen("events","a");
    assert(f);
    fprintf(f,"%s\n",text);
    fclose(f);
}

int main(int argc, char **argv) {
    if (argc>1 && !strcmp(argv[1],"hold")) {
        puts("holding");
        fflush(stdout);
        while (access("release",F_OK)) usleep(10000);
        return 0;
    }
    if (argc>2 && !strcmp(argv[1],"where")) {
        char at[CAP];
        assert(live_path(at) && !rename(at,argv[2]));
        return !live_path(at) || strcmp(at,argv[2]);
    }
    if (argc>1) {
        uint8_t buf[16384];
        assert(fread(buf,1,32,stdin)==32);
        int64_t h=nb_stage_new(buf,(uint8_t *)"2.10.0",6);
        if (!h) return 3;
        size_t n;
        while ((n=fread(buf,1,sizeof buf,stdin))) assert(nb_stage_write(h,buf,(int)n));
        assert(nb_stage_finish(h));
        int result;
        while (!(result=nb_stage_poll(h,buf))) usleep(1000);
        if (!strcmp(argv[1],"bad")) assert(result<0);
        else {
            if (result<0) { fprintf(stderr,"stage %d\n",result); return 4; }
            Stage *s=(Stage *)(intptr_t)h;
            const char *rename_to=getenv("RENAME_TO");
            if (rename_to) assert(!rename(s->live,rename_to));
            // What the user does between the download and the end of the app.
            const char *draft=getenv("DRAFT");
            if (draft) fclose(fopen(draft,"w"));
            fclose(fopen("armed","w"));
            int expired=!strcmp(argv[1],"expired");
            Swap t={0};
            strcpy(t.live,s->live);
            memcpy(t.dir,s->path,s->root);
            strcpy(t.version,s->version);
            s->installed=install(&t,strcmp(argv[1],"quit")!=0,expired ? 1 : 0,1);
            assert(s->installed==!(expired || getenv("REFUSED")));
        }
        nb_stage_drop(h);
        return 0;
    }
    char live[CAP], file[CAP], version[32], id[256];
    assert(live_path(live) && app_info(live,version,id));
    static uint8_t config[16384+1];
    assert(nb_update_read(config)>0 && strstr((char *)config,version) && strstr((char *)config,id));
    if (!strcmp(version,"1.0.0")) {
        uint8_t floor[32]={0};
        event(nb_update_previous(floor)>0 ? (char *)floor : "old");
        return 0;
    }
    snprintf(file,CAP,"%.*s/assets/icons/star.txt",CAP-64,live);
    FILE *f=fopen(file,"r");
    assert(f && fgetc(f)=='2');
    fclose(f);
    event("new");
    if (!access("confirm",F_OK)) { nb_update_presented(); nb_update_presented(); }
    else if (!access("hang",F_OK)) sleep(20);
    else return 17;
    return 0;
}
