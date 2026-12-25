// Exchange, supervision and recovery shared by macOS and Linux.
#include <sys/wait.h>
#include <signal.h>
// CLI-only clients may have no launch service linked.
__attribute__((weak,noinline)) void nb_launch_close(void) {}

typedef struct {
    char live[CAP], dir[CAP], other[CAP], journal[CAP], version[32];
    int fd, supervisor;
} Swap;

static void paths(Swap *t) {
    snprintf(t->journal,CAP,"%.*s/unconfirmed",CAP-32,t->dir);
    snprintf(t->other,CAP,"%.*s/" CANDIDATE,CAP-32,t->dir);
}

static int restore(Swap *t) {
    if (!exchange(t->live,t->other)) { perror("NativeBit rollback"); return 0; }
    if (pwrite(t->fd,"R",1,0)==1) fsync(t->fd);
    record_rollback(t->live,t->version);
    settle(t->live,t->dir);
    remove_all(t->dir);
    if (launch_app(t->live)>0) return 1;
    fprintf(stderr,"NativeBit: reopen restored app manually\n");
    return 0;
}

// Another process may still run from the previous version. The mark stays
// then, and the next start tries again.
static void retire(Swap *t) {
    if (in_use(t->dir)) return;
    clear_mark(t->live);
    remove_all(t->dir);
}

static int confirmed(int fd) {
    char state;
    return pread(fd,&state,1,0)==1 && state=='Y';
}

static uint64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return (uint64_t)t.tv_sec*1000+(uint64_t)t.tv_nsec/1000000;
}

static void supervise(Swap *t, int seconds) {
    pid_t pid=launch_app(t->live);
    if (pid>0) {
        uint64_t until=now_ms()+(uint64_t)seconds*1000;
        while (!confirmed(t->fd)) {
            pid_t ended=waitpid(pid,NULL,WNOHANG);
            if (ended==pid || (ended<0 && errno==ECHILD)) break;
            if (now_ms()>=until) {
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
    char old[32];
    if (!still_live(t->live,t->dir)) return 0;
    paths(t);
    // A second reservation cannot replace an unconfirmed update.
    if (read_mark(t->live,old,sizeof old)) return 0;
    // Mark the candidate first. A journal beside a marked candidate then
    // means that the exchange never happened.
    if (!set_mark(t->other,strrchr(t->dir,'/')+1)) return 0;
    t->fd=open(t->journal,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC,0600);
    if (t->fd<0) return 0;
    if (dprintf(t->fd,"0 %d %s\n",restart ? getpid() : 0,t->version)<=0 || fsync(t->fd) ||
        !settle(t->live,t->dir) || (expires && nb_update_now()>=expires) ||
        !exchange(t->live,t->other)) return 0;
    settle(t->live,t->dir);
    return 1;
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

// Open the journal that the mark of the live app names. Only the new app
// carries the sibling's basename. Before the first swap the live app
// therefore cannot discover a half-written journal.
static int find_update(Swap *t, char *line, size_t n) {
    char base[32]={0};
    struct stat st;
    if (!live_path(t->live) || read_mark(t->live,base,sizeof base)!=17 ||
        strncmp(base,".nb-update-",11) || strchr(base,'/') || strlen(base)!=17) return 0;
    strcpy(t->dir,t->live);
    strcpy(strrchr(t->dir,'/')+1,base);
    if (lstat(t->dir,&st)) {
        // Moved away from its backup. Nothing is left to go back to.
        if (errno==ENOENT) clear_mark(t->live);
        return 0;
    }
    if (!S_ISDIR(st.st_mode) || st.st_uid!=geteuid() || (st.st_mode&077)) return 0;
    paths(t);
    t->fd=open_journal(t->journal);
    if (t->fd<0) return 0;
    memset(line,0,n);
    if (pread(t->fd,line,n-1,0)<=0 ||
        sscanf(line+1,"%d %31[0-9.]",&t->supervisor,t->version)!=2) { close(t->fd); return 0; }
    return 1;
}

static Swap pending;
static atomic_bool waiting;

__attribute__((constructor)) static void recover_update(void) {
    Swap *t=&pending;
    char line[64];
    if (!find_update(t,line,sizeof line)) return;
    if (line[0]=='Y') { retire(t); close(t->fd); return; }
    if (line[0]=='2') {
        if (restore(t)) _exit(0);
        close(t->fd);
        return;
    }
    char starts=line[0]+1;
    if (pwrite(t->fd,&starts,1,0)!=1 || fsync(t->fd)) { close(t->fd); return; }
    atomic_store(&waiting,1);
}

void nb_update_presented(void) {
    if (!atomic_exchange(&waiting,0)) return;
    Swap *t=&pending;
    if (pwrite(t->fd,"Y",1,0)==1 && !fsync(t->fd) && getppid()!=t->supervisor) retire(t);
    close(t->fd);
}

#ifdef LINUX_APP
// Confirmed, but another copy still ran the previous version at that time.
static void finish_confirmed(void) {
    Swap t;
    char line[64];
    if (!find_update(&t,line,sizeof line)) return;
    if (line[0]=='Y') retire(&t);
    close(t.fd);
}

// Remove what a crash or a power cut left beside the app. A folder that may
// be the only way back is a journal beside an unmarked previous version.
static void sweep(const char *live) {
    Swap t={0};
    char mark[32], state;
    struct stat st;
    strcpy(t.dir,live);
    char *name=strrchr(t.dir,'/')+1;
    *name=0;
    DIR *siblings=opendir(t.dir);
    if (!siblings) return;
    for (struct dirent *e;(e=readdir(siblings));) {
        if (!is_stage(e->d_name)) continue;
        strcpy(name,e->d_name);
        // A fresh one may not hold its lock yet.
        if (lstat(t.dir,&st) || !S_ISDIR(st.st_mode) || st.st_uid!=geteuid() ||
            st.st_mtime>time(NULL)-60) continue;
        int lock=open_folder(t.dir);
        if (lock<0) continue;
        paths(&t);
        int fd=open_journal(t.journal);
        int junk=fd<0 ? errno==ENOENT : (pread(fd,&state,1,0)==1 && (state=='Y' || state=='R')) ||
            read_mark(t.other,mark,sizeof mark)>0;
        if (junk && !in_use(t.dir)) remove_all(t.dir);
        if (fd>=0) close(fd);
        close(lock);
    }
    closedir(siblings);
}
#endif
