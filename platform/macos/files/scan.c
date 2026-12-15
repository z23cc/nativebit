#include <moonbit.h>

#include "document_native.h"

#include <dirent.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <unistd.h>

enum {
    WAITING, FOUND, FINISHED, FAILED,
};

enum {
    ENTRY_LIMIT = 4096,
    ATTEMPT_LIMIT = 1024,
    MATCH_LIMIT = 256,
    DEPTH_LIMIT = 12,
    WORKER_LIMIT = 4,
};

enum { WALKED, STOPPED, READ_FAILED };

static atomic_int active_workers;
static const int directory_flags = O_RDONLY | O_DIRECTORY | O_NONBLOCK | O_CLOEXEC;

typedef struct {
    atomic_int refs;
    atomic_int event;
    atomic_bool cancelled;
    dispatch_semaphore_t consumed;
    int scanned;
    int skipped;
    bool truncated;
    size_t query_length;
    char root[PATH_MAX];
    char path[PATH_MAX];
    uint64_t signature[SIGNATURE_WORDS];
    size_t original_length;
    uint8_t original[DOCUMENT_LIMIT + 1];
    uint8_t query[];
} Job;

typedef struct {
    Job *job;
} Scan;

typedef struct {
    Job *job;
    struct stat root;
    size_t *prefix;
    int entries;
    int attempts;
    int matches;
} Walk;

static void drop_job(Job *job) {
    if (atomic_fetch_sub(&job->refs, 1) == 1) {
        dispatch_release(job->consumed);
        free(job);
    }
}

static void cancel_scan(void *object) {
    Scan *handle = object;
    Job *job = handle->job;
    if (job == NULL) return;
    handle->job = NULL;
    atomic_store(&job->cancelled, true);
    dispatch_semaphore_signal(job->consumed);
    drop_job(job);
}

static bool continuation(uint8_t c) {
    return c >= 0x80 && c <= 0xbf;
}

static bool valid_text(const uint8_t *bytes, size_t length) {
    size_t i = 0;
    while (i < length) {
        uint8_t lead = bytes[i++];
        if (lead == 0) return false;
        if (lead < 0x80) continue;
        size_t tail;
        uint8_t minimum = 0x80, maximum = 0xbf;
        if (lead >= 0xc2 && lead <= 0xdf) {
            tail = 1;
        } else if (lead >= 0xe0 && lead <= 0xef) {
            tail = 2;
            if (lead == 0xe0) minimum = 0xa0;
            if (lead == 0xed) maximum = 0x9f;
        } else if (lead >= 0xf0 && lead <= 0xf4) {
            tail = 3;
            if (lead == 0xf0) minimum = 0x90;
            if (lead == 0xf4) maximum = 0x8f;
        } else {
            return false;
        }
        if (length - i < tail || bytes[i] < minimum || bytes[i] > maximum) return false;
        for (size_t j = 1; j < tail; j++) {
            if (!continuation(bytes[i + j])) return false;
        }
        i += tail;
    }
    return true;
}

// Prefix table for linear-time literal matching even on repeated prefixes.
static void build_prefix(const Job *job, size_t *prefix) {
    prefix[0] = 0;
    for (size_t i = 1, matched = 0; i < job->query_length; i++) {
        while (matched > 0 && job->query[i] != job->query[matched]) {
            matched = prefix[matched - 1];
        }
        if (job->query[i] == job->query[matched]) matched++;
        prefix[i] = matched;
    }
}

static bool matches(const Walk *walk) {
    const Job *job = walk->job;
    for (size_t i = 0, matched = 0; i < job->original_length; i++) {
        while (matched > 0 && job->original[i] != job->query[matched]) {
            matched = walk->prefix[matched - 1];
        }
        if (job->original[i] == job->query[matched]) matched++;
        if (matched == job->query_length) return true;
    }
    return false;
}

static bool excluded(const char *name) {
    return name[0] == '.' || strcmp(name, "_build") == 0 ||
           strcmp(name, "node_modules") == 0;
}

static int inspect_file(Walk *walk, const struct stat *parent) {
    Job *job = walk->job;
    if (walk->attempts == ATTEMPT_LIMIT) {
        job->truncated = true;
        return STOPPED;
    }
    walk->attempts++;
    int length = nb_document_read_snapshot(job->root, job->path, &walk->root, parent,
                                           job->original, job->signature);
    if (atomic_load(&job->cancelled)) return STOPPED;
    if (length < 0 || !valid_text(job->original, (size_t)length)) {
        job->skipped++;
        return WALKED;
    }
    job->scanned++;
    job->original_length = (size_t)length;
    if (!matches(walk)) return WALKED;
    if (walk->matches == MATCH_LIMIT) {
        job->truncated = true;
        return STOPPED;
    }
    walk->matches++;
    // The worker cannot modify the snapshot until polling copies it or disposal wakes it.
    atomic_store(&job->event, FOUND);
    dispatch_semaphore_wait(job->consumed, DISPATCH_TIME_FOREVER);
    return atomic_load(&job->cancelled) ? STOPPED : WALKED;
}

static int walk_directory(Walk *walk, int fd, int depth, size_t parent_length) {
    DIR *dir = fdopendir(fd);
    if (dir == NULL) {
        close(fd);
        return READ_FAILED;
    }
    struct stat parent;
    if (fstat(fd, &parent) < 0) {
        closedir(dir);
        return READ_FAILED;
    }
    Job *job = walk->job;
    int result = WALKED;
    while (!atomic_load(&job->cancelled)) {
        errno = 0;
        const struct dirent *item = readdir(dir);
        if (item == NULL) {
            if (errno != 0) result = READ_FAILED;
            break;
        }
        const char *name = item->d_name;
        if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) continue;
        if (walk->entries == ENTRY_LIMIT) {
            job->truncated = true;
            result = STOPPED;
            break;
        }
        walk->entries++;
        if (excluded(name) || !valid_text((const uint8_t *)name, item->d_namlen)) {
            job->skipped++;
            continue;
        }
        size_t offset = parent_length == 0 ? 0 : parent_length + 1;
        size_t end = offset + item->d_namlen;
        if (end >= sizeof(job->path) || item->d_namlen > NAME_MAX) {
            job->skipped++;
            job->truncated = true;
            continue;
        }
        if (offset > 0) job->path[parent_length] = '/';
        memcpy(job->path + offset, name, item->d_namlen + 1);
        int type = item->d_type;
        if (type == DT_UNKNOWN) {
            struct stat entry;
            if (fstatat(fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0) {
                if (S_ISDIR(entry.st_mode)) type = DT_DIR;
                else if (S_ISREG(entry.st_mode)) type = DT_REG;
            }
        }
        if (type == DT_DIR) {
            if (depth == DEPTH_LIMIT) {
                job->skipped++;
                job->truncated = true;
                continue;
            }
            int child = openat(fd, name, directory_flags | O_NOFOLLOW);
            if (child < 0) {
                job->skipped++;
                continue;
            }
            int nested = walk_directory(walk, child, depth + 1, end);
            if (nested == READ_FAILED) job->skipped++;
            if (nested == STOPPED) {
                result = STOPPED;
                break;
            }
        } else if (type == DT_REG) {
            result = inspect_file(walk, &parent);
            if (result == STOPPED) break;
        } else {
            job->skipped++;
        }
    }
    closedir(dir);
    return result;
}

static void run_scan(void *context) {
    Job *job = context;
    int result = READ_FAILED;
    size_t *prefix = NULL;
    if (!atomic_load(&job->cancelled)) {
        prefix = malloc(job->query_length * sizeof(*prefix));
        if (prefix != NULL) {
            Walk walk = { .job = job, .prefix = prefix };
            build_prefix(job, prefix);
            int fd = open(job->root, directory_flags);
            if (fd >= 0) {
                if (fstat(fd, &walk.root) == 0) result = walk_directory(&walk, fd, 0, 0);
                else close(fd);
            }
        }
    }
    free(prefix);
    atomic_fetch_sub(&active_workers, 1);
    atomic_store(&job->event, result == READ_FAILED ? FAILED : FINISHED);
    drop_job(job);
}

MOONBIT_FFI_EXPORT void *nb_scan_start(moonbit_bytes_t root, moonbit_bytes_t query,
                                     int32_t *outcome) {
    Scan *handle = moonbit_make_external_object(cancel_scan, sizeof(*handle));
    handle->job = NULL;
    if (atomic_fetch_add(&active_workers, 1) >= WORKER_LIMIT) {
        atomic_fetch_sub(&active_workers, 1);
        *outcome = EBUSY;
        return handle;
    }
    size_t length = (size_t)Moonbit_array_length(query);
    Job *job = calloc(1, sizeof(*job) + length);
    if (job == NULL) {
        atomic_fetch_sub(&active_workers, 1);
        *outcome = ENOMEM;
        return handle;
    }
    job->consumed = dispatch_semaphore_create(0);
    if (job->consumed == NULL) {
        free(job);
        atomic_fetch_sub(&active_workers, 1);
        *outcome = ENOMEM;
        return handle;
    }
    atomic_init(&job->refs, 2);
    atomic_init(&job->event, WAITING);
    atomic_init(&job->cancelled, false);
    job->query_length = length;
    memcpy(job->root, root, (size_t)Moonbit_array_length(root));
    memcpy(job->query, query, length);
    *outcome = 0;
    handle->job = job;
    dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), job, run_scan);
    return handle;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_scan_poll(Scan *handle, int32_t *outcome,
                                               uint64_t *signature) {
    Job *job = handle->job;
    int event = job == NULL ? FAILED : atomic_load(&job->event);
    outcome[0] = event;
    if (event == FOUND) {
        size_t path_length = strlen(job->path);
        moonbit_bytes_t packet = moonbit_make_bytes_raw((int32_t)(path_length + job->original_length));
        memcpy(packet, job->path, path_length);
        memcpy(packet + path_length, job->original, job->original_length);
        memcpy(signature, job->signature, sizeof(job->signature));
        outcome[1] = (int32_t)path_length;
        atomic_store(&job->event, WAITING);
        dispatch_semaphore_signal(job->consumed);
        return packet;
    }
    if (event == FINISHED) {
        outcome[1] = job->scanned;
        outcome[2] = job->skipped;
        outcome[3] = job->truncated;
    }
    return moonbit_make_bytes_raw(0);
}

MOONBIT_FFI_EXPORT void nb_scan_cancel(Scan *handle) {
    cancel_scan(handle);
}
