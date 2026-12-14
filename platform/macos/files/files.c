#include <moonbit.h>

#include <dirent.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/stat.h>
#include <unistd.h>

enum { ENTRY_LIMIT = 256, FOLDER_DEPTH_LIMIT = 12,
       NAME_CAPACITY = sizeof(((struct dirent *)0)->d_name) };
enum { DIRECTORY, FILE_ENTRY, SYMLINK, OTHER };

typedef struct {
    int fd;
    int queue;
} Watch;

typedef struct {
    int32_t kind;
    size_t length;
    char name[NAME_CAPACITY];
} Entry;

typedef struct {
    atomic_int refs;
    atomic_bool cancelled;
    atomic_int status;
    char root[PATH_MAX];
    char relative[FOLDER_DEPTH_LIMIT * NAME_CAPACITY];
    Watch *watch;
    int32_t watch_error;
    int32_t count;
    bool truncated;
    Entry entries[ENTRY_LIMIT];
} Job;

static void close_watch(Watch *watch) {
    if (watch == NULL) return;
    close(watch->queue);
    close(watch->fd);
    free(watch);
}

static void drop_job(Job *job) {
    if (atomic_fetch_sub(&job->refs, 1) == 1) {
        close_watch(job->watch);
        free(job);
    }
}

static int component_valid(const char *name) {
    size_t len = strlen(name);
    return len > 0 && len < NAME_CAPACITY &&
           strcmp(name, ".") != 0 && strcmp(name, "..") != 0;
}

// The caller chooses the root. Resolve its descendants one component at a
// time so a child replaced with a symlink cannot redirect a scan.
static int open_directory(Job *job) {
    const int flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NONBLOCK;
    int fd = open(job->root, flags);
    if (fd < 0 || job->relative[0] == '\0') return fd;
    char *rest = job->relative;
    for (int depth = 0; rest != NULL; depth++) {
        char *name = strsep(&rest, "/");
        int next = -1;
        if (!component_valid(name) || depth >= FOLDER_DEPTH_LIMIT) {
            errno = EINVAL;
        } else if (atomic_load(&job->cancelled)) {
            errno = ECANCELED;
        } else {
            next = openat(fd, name, flags | O_NOFOLLOW);
        }
        int error = errno;
        close(fd);
        if (next < 0) {
            errno = error;
            return -1;
        }
        fd = next;
    }
    return fd;
}

static Watch *start_watch(int fd) {
    Watch *watch = malloc(sizeof(*watch));
    if (watch == NULL) return NULL;
    int queue = kqueue();
    if (queue >= 0) {
        struct kevent event;
        EV_SET(&event, (uintptr_t)fd, EVFILT_VNODE, EV_ADD | EV_CLEAR,
               NOTE_WRITE | NOTE_EXTEND | NOTE_ATTRIB | NOTE_LINK |
               NOTE_RENAME | NOTE_DELETE | NOTE_REVOKE, 0, NULL);
        if (fcntl(queue, F_SETFD, FD_CLOEXEC) != -1 &&
            kevent(queue, &event, 1, NULL, 0, NULL) == 0) {
            *watch = (Watch){ .fd = fd, .queue = queue };
            return watch;
        }
    }
    int error = errno;
    if (queue >= 0) close(queue);
    free(watch);
    errno = error;
    return NULL;
}

static int32_t kind_of(int fd, const struct dirent *item) {
    switch (item->d_type) {
        case DT_DIR: return DIRECTORY;
        case DT_REG: return FILE_ENTRY;
        case DT_LNK: return SYMLINK;
        case DT_UNKNOWN: {
            struct stat st;
            if (fstatat(fd, item->d_name, &st, AT_SYMLINK_NOFOLLOW) == 0) {
                if (S_ISDIR(st.st_mode)) return DIRECTORY;
                if (S_ISREG(st.st_mode)) return FILE_ENTRY;
                if (S_ISLNK(st.st_mode)) return SYMLINK;
            }
            return OTHER;
        }
        default: return OTHER;
    }
}

static int list_entries(Job *job, DIR *dir) {
    while (!atomic_load(&job->cancelled)) {
        errno = 0;
        const struct dirent *item = readdir(dir);
        if (item == NULL) return errno == 0 ? 1 : -errno;
        if (!component_valid(item->d_name)) continue;
        if (job->count == ENTRY_LIMIT) {
            job->truncated = true;
            return 1;
        }
        Entry *entry = &job->entries[job->count++];
        entry->kind = kind_of(dirfd(dir), item);
        entry->length = item->d_namlen;
        memcpy(entry->name, item->d_name, entry->length);
    }
    return -ECANCELED;
}

static int scan(Job *job) {
    if (atomic_load(&job->cancelled)) return -ECANCELED;
    int fd = open_directory(job);
    if (fd < 0) return -errno;

    // Register before reading. A change racing with enumeration can then
    // invalidate the snapshot after it is applied on the UI thread.
    job->watch = start_watch(fd);
    int reader_fd = fd;
    if (job->watch != NULL) {
        reader_fd = fcntl(fd, F_DUPFD_CLOEXEC, 0);
        if (reader_fd < 0) return -errno;
    } else {
        job->watch_error = errno;
    }
    DIR *dir = fdopendir(reader_fd);
    if (dir == NULL) {
        int error = errno;
        close(reader_fd);
        return -error;
    }
    int result = list_entries(job, dir);
    closedir(dir);
    return result;
}

static void run_job(void *context) {
    Job *job = context;
    atomic_store(&job->status, scan(job));
    drop_job(job);
}

MOONBIT_FFI_EXPORT int64_t nb_files_start(moonbit_bytes_t root, moonbit_bytes_t path) {
    size_t root_len = (size_t)Moonbit_array_length(root);
    size_t path_len = (size_t)Moonbit_array_length(path);
    if (root_len == 0) return -EINVAL;
    if (root_len >= sizeof(((Job *)0)->root) ||
        path_len >= sizeof(((Job *)0)->relative)) return -ENAMETOOLONG;
    if (memchr(root, 0, root_len) || memchr(path, 0, path_len)) return -EINVAL;

    Job *job = calloc(1, sizeof(*job));
    if (job == NULL) return -ENOMEM;
    memcpy(job->root, root, root_len);
    if (path_len != 0) memcpy(job->relative, path, path_len);
    atomic_init(&job->refs, 2);
    atomic_init(&job->cancelled, false);
    atomic_init(&job->status, 0);
    dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), job, run_job);
    return (int64_t)(intptr_t)job;
}

MOONBIT_FFI_EXPORT void nb_files_cancel(int64_t handle) {
    atomic_store(&((Job *)(intptr_t)handle)->cancelled, true);
}

MOONBIT_FFI_EXPORT void nb_files_release(int64_t handle) {
    nb_files_cancel(handle);
    drop_job((Job *)(intptr_t)handle);
}

MOONBIT_FFI_EXPORT int32_t nb_files_status(int64_t handle) {
    return atomic_load(&((Job *)(intptr_t)handle)->status);
}

MOONBIT_FFI_EXPORT int32_t nb_files_count(int64_t handle) {
    return ((Job *)(intptr_t)handle)->count;
}

MOONBIT_FFI_EXPORT int32_t nb_files_truncated(int64_t handle) {
    return ((Job *)(intptr_t)handle)->truncated;
}

MOONBIT_FFI_EXPORT int32_t nb_files_watch_error(int64_t handle) {
    return ((Job *)(intptr_t)handle)->watch_error;
}

static moonbit_bytes_t copy_bytes(const char *data, size_t length) {
    moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)length);
    memcpy(out, data, length);
    return out;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_files_error(int32_t code) {
    char message[256];
    if (strerror_r(code, message, sizeof(message)) != 0) {
        return copy_bytes("Filesystem error", sizeof("Filesystem error") - 1);
    }
    return copy_bytes(message, strlen(message));
}

MOONBIT_FFI_EXPORT int32_t nb_files_kind(int64_t handle, int32_t index) {
    return ((Job *)(intptr_t)handle)->entries[index].kind;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_files_name(int64_t handle, int32_t index) {
    Entry *entry = &((Job *)(intptr_t)handle)->entries[index];
    return copy_bytes(entry->name, entry->length);
}

MOONBIT_FFI_EXPORT int64_t nb_files_take_watch(int64_t handle) {
    Job *job = (Job *)(intptr_t)handle;
    Watch *watch = job->watch;
    job->watch = NULL;
    return (int64_t)(intptr_t)watch;
}

MOONBIT_FFI_EXPORT int32_t nb_files_watch_changed(int64_t handle) {
    Watch *watch = (Watch *)(intptr_t)handle;
    struct kevent event;
    const struct timespec now = { 0, 0 };
    int count = kevent(watch->queue, NULL, 0, &event, 1, &now);
    if (count < 0) return errno == EINTR ? 0 : -errno;
    if (count == 0) return 0;
    if ((event.flags & (EV_ERROR | EV_EOF)) ||
        (event.fflags & (NOTE_RENAME | NOTE_DELETE | NOTE_REVOKE))) return 2;
    return 1;
}

MOONBIT_FFI_EXPORT void nb_files_watch_close(int64_t handle) {
    close_watch((Watch *)(intptr_t)handle);
}
