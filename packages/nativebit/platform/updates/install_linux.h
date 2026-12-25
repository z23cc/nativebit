// Included by stage.c on desktop Linux only. The app is the folder of the running program.
#include <dirent.h>
#include <fcntl.h>
#include <ftw.h>
#include <spawn.h>
#include <sys/file.h>
#define CANDIDATE "app"
#define MARK "/.nb-update"
#define FLOOR "/.nb-rollback"
extern char **environ;
static char leaf[256];

static int remove_entry(const char *file, const struct stat *st, int kind, struct FTW *at) {
    (void)st; (void)kind; (void)at;
    return remove(file) && errno!=ENOENT;
}
static void remove_all(const char *dir) { nftw(dir,remove_entry,16,FTW_DEPTH|FTW_PHYS); }

static int is_stage(const char *name) { return !strncmp(name,".nb-update-",11) && strlen(name)==17; }

// The kernel follows a renamed folder, so this is where the program is now.
// A CPU emulator may answer with the name at the start. That is refused.
static int live_path(char *path) {
    struct stat a,b;
    ssize_t n=readlink("/proc/self/exe",path,CAP-320);
    if (n<=0 || n>=CAP-320) return 0;
    path[n]=0;
    if (stat("/proc/self/exe",&a) || stat(path,&b) || a.st_dev!=b.st_dev || a.st_ino!=b.st_ino) return 0;
    char *end=strrchr(path,'/');
    if (end==path || strlen(end+1)>=sizeof leaf) return 0;
    strcpy(leaf,end+1);
    *end=0;
    return strrchr(path,'/')!=NULL;
}

static int inside_stage(const char *live) {
    const char *p=strstr(live,"/.nb-update-");
    return p && strcspn(p+1,"/")==17;
}

// False when another copy has replaced the folder, or the folder has moved away from the stage.
static int still_live(char *live, const char *dir) {
    char now[CAP];
    if (!live_path(now) || inside_stage(now)) return 0;
    strcpy(live,now);
    size_t n=strrchr(now,'/')-now;
    return !strncmp(now,dir,n) && dir+n==strrchr(dir,'/');
}

static int ends(const char *name, const char *tail) {
    size_t n=strlen(name), m=strlen(tail);
    return n>m && !strcmp(name+n-m,tail);
}

static int runs(const char *name) {
    return !strcmp(name,leaf) || !strcmp(name,"install.sh") || !strcmp(name,"uninstall.sh");
}

// What the packager puts beside the program for the desktop.
static int beside(const char *name) {
    return runs(name) || ends(name,".desktop") || ends(name,".xml") || ends(name,".png");
}

static int app_info(const char *app, char version[32], char id[256]) {
    char file[CAP];
    uint8_t b[8192];
    snprintf(file,CAP,"%.*s/nativebit.info",CAP-32,app);
    FILE *f=fopen(file,"rbe");
    if (!f) return 0;
    size_t n=fread(b,1,sizeof b,f);
    fclose(f);
    int field=0;
    size_t k=0;
    version[0]=id[0]=0;
    for (size_t i=0;i+1<n;i+=2) {
        unsigned c=b[i]|b[i+1]<<8;
        if (!c) { field++; k=0; continue; }
        char *out=field==1 ? version : field==3 ? id : NULL;
        if (!out) continue;
        if (c>=128 || k+1>=(field==1 ? 32U : 256U)) return 0;
        out[k++]=(char)c;
        out[k]=0;
    }
    return !(n%2) && n<sizeof b && *version && *id;
}

// The whole folder is replaced and later deleted. Refuse one that holds anything
// which did not come with the app, such as a program put into ~/bin or Downloads.
static int only_app(const char *live, const char *id) {
    DIR *dir=opendir(live);
    if (!dir) return 0;
    int ok=1;
    for (struct dirent *e;ok && (e=readdir(dir));) {
        const char *p=e->d_name;
        const char *known[]={".","..","nativebit.info","nativebit.update","assets",".install",FLOOR+1,FLOOR ".new"+1};
        ok=runs(p) || (beside(p) && !strncmp(p,id,strlen(id)));
        for (unsigned i=0;!ok && i<sizeof known/sizeof *known;i++) ok=!strcmp(p,known[i]);
    }
    closedir(dir);
    return ok;
}

// AppImage and Flatpak bring their own updates, even where the files can be written.
static int may_replace(const char *live) {
    char version[32], id[256], parent[CAP];
    struct stat app,up;
    const char *image=getenv("APPDIR");
    size_t n=image ? strlen(image) : 0;
    if (n && getenv("APPIMAGE") && !strncmp(live,image,n) && (!live[n] || live[n]=='/')) return 0;
    strcpy(parent,live);
    *strrchr(parent,'/')=0;
    if (!access("/.flatpak-info",F_OK) || inside_stage(live) || stat(live,&app) ||
        stat(*parent ? parent : "/",&up) || app.st_uid!=geteuid() || app.st_dev!=up.st_dev ||
        access(live,W_OK) || access(*parent ? parent : "/",W_OK)) return 0;
    strcpy(parent,live);
    strcat(parent,MARK);
    return access(parent,F_OK) && app_info(live,version,id) && only_app(live,id);
}

static int exchange(const char *live, const char *other) {
    return renameat2(AT_FDCWD,live,AT_FDCWD,other,RENAME_EXCHANGE)==0;
}

static int open_folder(const char *dir) {
    int fd=open(dir,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if (fd>=0 && flock(fd,LOCK_EX|LOCK_NB)) { close(fd); return -1; }
    return fd;
}

// Hold the folder while it is in use. Also learn before the download whether
// the file system can exchange two folders in one step.
static int begin_stage(const char *dir) {
    char app[CAP], probe[CAP];
    snprintf(app,CAP,"%.*s/" CANDIDATE,CAP-32,dir);
    snprintf(probe,CAP,"%.*s/probe",CAP-32,dir);
    int fd=open_folder(dir);
    if (fd<0) return -1;
    if (mkdir(app,0777) || mkdir(probe,0777) ||
        !exchange(app,probe) || rmdir(probe)) { close(fd); return -1; }
    return fd;
}

// True if a process other than this one runs a program below the folder.
static int in_use(const char *dir) {
    DIR *procs=opendir("/proc");
    if (!procs) return 1;
    int found=0;
    size_t n=strlen(dir);
    for (struct dirent *e;!found && (e=readdir(procs));) {
        int pid=atoi(e->d_name);
        if (pid<=0 || pid==getpid()) continue;
        char link[32], exe[CAP];
        snprintf(link,sizeof link,"/proc/%d/exe",pid);
        ssize_t k=readlink(link,exe,sizeof exe);
        found=k>(ssize_t)n && !strncmp(exe,dir,n) && exe[n]=='/';
    }
    closedir(procs);
    return found;
}

static int open_journal(const char *file) {
    int fd=open(file,O_RDWR|O_CLOEXEC|O_NOFOLLOW);
    if (fd>=0 && flock(fd,LOCK_EX|LOCK_NB)) { close(fd); errno=EBUSY; return -1; }
    return fd;
}

static int read_mark(const char *live, char *base, size_t n) {
    char file[CAP];
    snprintf(file,CAP,"%.*s" MARK,CAP-32,live);
    int fd=open(file,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
    if (fd<0) return errno==ENOENT ? 0 : -1;
    int size=(int)read(fd,base,n);
    close(fd);
    return size>0 ? size : -1;
}

static int write_file(const char *app, const char *name, const char *text) {
    char file[CAP];
    snprintf(file,CAP,"%.*s%s",CAP-32,app,name);
    int fd=open(file,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,0600);
    if (fd<0) return 0;
    ssize_t n=strlen(text);
    int ok=write(fd,text,n)==n && !fsync(fd);
    return !close(fd) && ok;
}

static int set_mark(const char *app, const char *base) { return write_file(app,MARK,base); }

static void clear_mark(const char *live) {
    char file[CAP];
    snprintf(file,CAP,"%.*s" MARK,CAP-32,live);
    unlink(file);
}

static int sync_dir(const char *dir) {
    int fd=open(dir,O_RDONLY|O_DIRECTORY|O_CLOEXEC);
    int ok=fd>=0 && !fsync(fd);
    if (fd>=0) close(fd);
    return ok;
}

// Bring the names on both sides of an exchange to the disk.
static int settle(const char *live, const char *dir) {
    char path[CAP];
    snprintf(path,CAP,"%.*s/" CANDIDATE,CAP-32,dir);
    int ok=sync_dir(path) && sync_dir(dir);
    strcpy(path,live);
    *strrchr(path,'/')=0;
    return sync_dir(*path ? path : "/") && ok;
}

int32_t nb_update_previous(uint8_t *out) {
    char file[CAP];
    if (!live_path(file)) return -1;
    strcat(file,FLOOR);
    int fd=open(file,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
    if (fd<0) return errno==ENOENT ? 0 : -1;
    int n=(int)read(fd,out,32);
    close(fd);
    return n>0 && n<32 ? n : -1;
}

// The restored folder carries the version that failed. A later version
// replaces the folder and is higher anyway.
static void record_rollback(const char *live, const char *version) {
    char file[CAP], temp[CAP], old[32]={0};
    snprintf(file,CAP,"%.*s" FLOOR,CAP-32,live);
    snprintf(temp,CAP,"%.*s" FLOOR ".new",CAP-32,live);
    int fd=open(file,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
    if (fd>=0) {
        ssize_t n=read(fd,old,31);
        close(fd);
        if (n>0 && strverscmp(old,version)>=0) return;
    }
    unlink(temp);
    if (write_file(live,FLOOR ".new",version)) rename(temp,file);
}

static pid_t launch_app(const char *live) {
    char exe[CAP], *argv[]={exe,NULL};
    pid_t child=-1;
    posix_spawn_file_actions_t files;
    if (snprintf(exe,CAP,"%s/%s",live,leaf)>=CAP || posix_spawn_file_actions_init(&files)) return -1;
    if (posix_spawn_file_actions_addclosefrom_np(&files,3) ||
        posix_spawn(&child,exe,&files,NULL,argv,environ)) child=-1;
    posix_spawn_file_actions_destroy(&files);
    return child;
}

// An installed app keeps the inventory of its uninstaller in .install.
static int keep_installed(const char *live, const char *app) {
    char from[CAP], to[CAP];
    snprintf(from,CAP,"%.*s/.install",CAP-32,live);
    struct stat st;
    if (lstat(from,&st)) return errno==ENOENT;
    snprintf(from,CAP,"%.*s/install.sh",CAP-32,app);
    snprintf(to,CAP,"%.*s/.install",CAP-32,app);
    FILE *in=fopen(from,"rbe"), *out=in ? fopen(to,"wbxe") : NULL;
    char b[8192];
    size_t n;
    int ok=out!=NULL;
    while (ok && (n=fread(b,1,sizeof b,in))) ok=fwrite(b,1,n,out)==n;
    if (in) ok=!ferror(in) && ok;
    if (in) fclose(in);
    if (out) ok=!fclose(out) && ok;
    return ok;
}

static int check_app(Stage *s) {
    char app[CAP], magic[4]={0}, now[32], version[32], id[256], other[256];
    struct stat st;
    s->path[s->root]=0;
    snprintf(app,CAP,"%.*s/" CANDIDATE,CAP-32,s->path);
    snprintf(s->path+s->root,CAP-s->root,"/" CANDIDATE "/%s",leaf);
    FILE *f=fopen(s->path,"rbe");
    size_t n=f ? fread(magic,1,4,f) : 0;
    if (f) fclose(f);
    if (n!=4 || memcmp(magic,"\177ELF",4) || !app_info(s->live,now,id) || !app_info(app,version,other) ||
        strcmp(id,other) || strcmp(version,s->version)) return -5;
    // Without this a power cut after the exchange could leave empty files.
    return !stat(s->live,&st) && !chmod(app,st.st_mode&0777) && keep_installed(s->live,app) &&
        !syncfs(s->lock) ? 0 : -3;
}
