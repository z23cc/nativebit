#include <moonbit.h>
#include <CommonCrypto/CommonDigest.h>

#include "file_identity.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/acl.h>
#include <sys/file.h>
#include <unistd.h>

enum {
    INVALID_PATH = -1, UNSAFE_STORE = -2, WRONG_PROJECT = -3,
    INVALID_PAYLOAD = -4, TOO_LARGE = -5, BUSY = -6, CONFLICT = -7, CLOSED = -8,
    MISSING = 1, IO_BASE = 1024, DRAFT_LIMIT = 12 * 1024 * 1024,
    TEMP_NAME_CAP = 40,
};

static const uint8_t draft_magic[] = "NativeBitDraft\x01";
static const uint8_t lock_magic[] = "NativeBitDraftLock\x01";
static const char lock_suffix[] = ".lock";
static const int dir_flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY;
enum {
    ROOT_OFFSET = sizeof(draft_magic) - 1,
    LENGTH_OFFSET = ROOT_OFFSET + ID_BYTES,
    HASH_OFFSET = LENGTH_OFFSET + 4,
    HEADER_SIZE = HASH_OFFSET + CC_SHA256_DIGEST_LENGTH,
};

typedef struct {
    bool present;
    struct stat file;
    uint8_t hash[CC_SHA256_DIGEST_LENGTH];
} Record;

typedef struct {
    int parent;
    int lock;
    bool initialized;
    struct stat project;
    struct stat directory;
    struct stat lock_file;
    Record expected;
    char root_path[PATH_MAX];
    char parent_path[PATH_MAX];
    char leaf[NAME_MAX + 1];
    char lock_name[NAME_MAX + 1];
} DraftStore;

static int io_error(int error) {
    return -IO_BASE - error;
}

static int path_error(int error) {
    return error == ENOENT || error == ENOTDIR || error == ELOOP
        ? INVALID_PATH : io_error(error);
}

static void close_store(void *object) {
    DraftStore *store = object;
    if (store->lock >= 0) close(store->lock);
    if (store->parent >= 0) close(store->parent);
    store->lock = -1;
    store->parent = -1;
}

static int open_directory(const char *path, struct stat *st, int *out) {
    int fd = open(path, dir_flags);
    if (fd < 0) return path_error(errno);
    if (fstat(fd, st) < 0) {
        int error = errno;
        close(fd);
        return io_error(error);
    }
    *out = fd;
    return 0;
}

static int check_outside(int parent, const struct stat *project) {
    int fd = fcntl(parent, F_DUPFD_CLOEXEC, 0);
    if (fd < 0) return io_error(errno);
    struct stat current;
    int result = 0;
    if (fstat(fd, &current) < 0) result = io_error(errno);
    for (int depth = 0; result == 0 && depth < PATH_MAX; depth++) {
        if (same_identity(&current, project)) {
            result = INVALID_PATH;
            break;
        }
        int next = openat(fd, "..", dir_flags | O_NOFOLLOW);
        if (next < 0) {
            result = io_error(errno);
            break;
        }
        close(fd);
        fd = next;
        struct stat ancestor;
        if (fstat(fd, &ancestor) < 0) {
            result = io_error(errno);
        } else if (same_identity(&current, &ancestor)) {
            close(fd);
            return 0;
        } else {
            current = ancestor;
        }
    }
    close(fd);
    return result == 0 ? INVALID_PATH : result;
}

static bool private_inode(const struct stat *file) {
    return S_ISREG(file->st_mode) && (file->st_mode & 07777) == 0600 &&
           file->st_uid == geteuid() && file->st_nlink == 1;
}

static int private_acl(int fd) {
    acl_t acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED);
    if (acl == NULL) {
        int error = errno;
        return error == ENOENT || error == ENOTSUP ? 0 : io_error(error);
    }
    acl_entry_t entry;
    int result = acl_get_entry(acl, ACL_FIRST_ENTRY, &entry) == 0 ? UNSAFE_STORE : 0;
    acl_free(acl);
    return result;
}

static int open_private(int parent, const char *leaf, int *out, struct stat *file) {
    struct stat named;
    if (fstatat(parent, leaf, &named, AT_SYMLINK_NOFOLLOW) < 0) {
        return errno == ENOENT ? MISSING : io_error(errno);
    }
    if (!private_inode(&named)) return UNSAFE_STORE;
    int fd = openat(parent, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return errno == ENOENT || errno == ELOOP ? CONFLICT : io_error(errno);
    int result;
    if (fstat(fd, file) < 0) result = io_error(errno);
    else if (!same_observation(&named, file) || !private_inode(file)) result = CONFLICT;
    else result = private_acl(fd);
    if (result != 0) close(fd);
    else *out = fd;
    return result;
}

static void remove_temp(int parent, const char *name, int fd) {
    struct stat opened, named;
    if (fstat(fd, &opened) == 0 &&
        fstatat(parent, name, &named, AT_SYMLINK_NOFOLLOW) == 0 &&
        same_identity(&named, &opened)) {
        (void)unlinkat(parent, name, 0);
    }
}

static int make_temp(int parent, char name[TEMP_NAME_CAP]) {
    for (int attempt = 0; attempt < 16; attempt++) {
        uint32_t random[3];
        arc4random_buf(random, sizeof(random));
        snprintf(name, TEMP_NAME_CAP, ".nb-draft-%08x%08x%08x", random[0], random[1], random[2]);
        int fd = openat(parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd >= 0) return fd;
        if (errno != EEXIST) return io_error(errno);
    }
    return io_error(EEXIST);
}

static int prepare_private(int fd) {
    acl_t empty = acl_init(0);
    if (empty == NULL) return io_error(errno);
    int result = acl_set_fd(fd, empty);
    int error = errno;
    acl_free(empty);
    if (result < 0 && error != ENOTSUP) return io_error(error);
    if (fchmod(fd, 0600) < 0) return io_error(errno);
    return 0;
}

static int write_all(int fd, const uint8_t *bytes, size_t length) {
    while (length > 0) {
        ssize_t written = write(fd, bytes, length);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) return io_error(written == 0 ? EIO : errno);
        bytes += written;
        length -= (size_t)written;
    }
    return 0;
}

static int read_all(int fd, uint8_t *bytes, size_t length) {
    while (length > 0) {
        ssize_t received = read(fd, bytes, length);
        if (received < 0 && errno == EINTR) continue;
        if (received < 0) return io_error(errno);
        if (received == 0) return INVALID_PAYLOAD;
        bytes += received;
        length -= (size_t)received;
    }
    return 0;
}

static int verify_named(int parent, const char *name, const struct stat *file) {
    struct stat named;
    if (fstatat(parent, name, &named, AT_SYMLINK_NOFOLLOW) < 0) {
        return errno == ENOENT ? CONFLICT : io_error(errno);
    }
    return same_observation(file, &named) && private_inode(&named) ? 0 : CONFLICT;
}

static int provision_lock(const DraftStore *store) {
    char temp[TEMP_NAME_CAP];
    int fd = make_temp(store->parent, temp);
    if (fd < 0) return fd;
    int result = prepare_private(fd);
    if (result == 0) result = write_all(fd, lock_magic, sizeof(lock_magic) - 1);
    if (result == 0 && fsync(fd) < 0) result = io_error(errno);
    if (result == 0 &&
        renameatx_np(store->parent, temp, store->parent, store->lock_name, RENAME_EXCL) == 0) {
        close(fd);
        return 0;
    }
    if (result == 0 && errno != EEXIST) result = io_error(errno);
    remove_temp(store->parent, temp, fd);
    close(fd);
    return result;
}

static int acquire_lock(DraftStore *store) {
    int fd;
    struct stat lock;
    int result = open_private(store->parent, store->lock_name, &fd, &lock);
    if (result == MISSING) {
        result = provision_lock(store);
        if (result != 0) return result;
        result = open_private(store->parent, store->lock_name, &fd, &lock);
    }
    if (result == MISSING) return CONFLICT;
    if (result != 0) return result;
    if (flock(fd, LOCK_EX | LOCK_NB) < 0) {
        result = errno == EWOULDBLOCK ? BUSY : io_error(errno);
    } else {
        uint8_t marker[sizeof(lock_magic) - 1];
        if (lock.st_size != sizeof(marker)) result = UNSAFE_STORE;
        else if (read_all(fd, marker, sizeof(marker)) != 0 ||
                 memcmp(marker, lock_magic, sizeof(marker)) != 0) result = UNSAFE_STORE;
        else result = verify_named(store->parent, store->lock_name, &lock);
    }
    if (result != 0) close(fd);
    else {
        store->lock = fd;
        store->lock_file = lock;
    }
    return result;
}

static int verify_binding(const DraftStore *store) {
    if (store->lock < 0) return CLOSED;
    int current;
    struct stat project, parent;
    int result = open_directory(store->root_path, &project, &current);
    if (result != 0) return result == INVALID_PATH ? CONFLICT : result;
    close(current);
    if (!same_identity(&project, &store->project)) return CONFLICT;
    result = open_directory(store->parent_path, &parent, &current);
    if (result != 0) return result == INVALID_PATH ? CONFLICT : result;
    close(current);
    if (!same_identity(&parent, &store->directory)) return CONFLICT;
    result = check_outside(store->parent, &project);
    if (result != 0) return result;
    return verify_named(store->parent, store->lock_name, &store->lock_file);
}

static int initialize(DraftStore *store, const char *root, const char *path) {
    if (*root == '\0' || strlen(root) >= PATH_MAX ||
        path[0] != '/' || strlen(path) >= PATH_MAX) return INVALID_PATH;
    const char *slash = strrchr(path, '/');
    const char *leaf = slash + 1;
    size_t leaf_length = strlen(leaf);
    if (leaf_length == 0 || leaf_length + sizeof(lock_suffix) - 1 > NAME_MAX ||
        strcmp(leaf, ".") == 0 || strcmp(leaf, "..") == 0) return INVALID_PATH;

    strcpy(store->root_path, root);
    size_t parent_length = slash == path ? 1 : (size_t)(slash - path);
    memcpy(store->parent_path, path, parent_length);
    store->parent_path[parent_length] = '\0';
    strcpy(store->leaf, leaf);
    memcpy(store->lock_name, leaf, leaf_length);
    memcpy(store->lock_name + leaf_length, lock_suffix, sizeof(lock_suffix));

    int root_fd;
    int result = open_directory(root, &store->project, &root_fd);
    if (result != 0) return result;
    close(root_fd);
    result = open_directory(store->parent_path, &store->directory, &store->parent);
    if (result == 0) result = check_outside(store->parent, &store->project);
    if (result == 0) result = acquire_lock(store);
    return result;
}

MOONBIT_FFI_EXPORT void *nb_draft_open(moonbit_bytes_t root, moonbit_bytes_t path,
                                     int32_t *outcome) {
    DraftStore *store = moonbit_make_external_object(close_store, sizeof(*store));
    *store = (DraftStore){ .parent = -1, .lock = -1 };
    *outcome = initialize(store, (const char *)root, (const char *)path);
    if (*outcome != 0) close_store(store);
    return store;
}

static void project_bytes(const DraftStore *store, uint8_t *out) {
    uint64_t words[ID_WORDS];
    identity(&store->project, words);
    encode_words(words, ID_WORDS, out);
}

static int read_header(int fd, const DraftStore *store, const struct stat *file,
                       uint8_t header[HEADER_SIZE], size_t *length) {
    if (file->st_size < HEADER_SIZE) return UNSAFE_STORE;
    if (file->st_size > HEADER_SIZE + DRAFT_LIMIT) return TOO_LARGE;
    int result = read_all(fd, header, HEADER_SIZE);
    if (result != 0) return result;
    if (memcmp(header, draft_magic, ROOT_OFFSET) != 0) return UNSAFE_STORE;
    uint8_t root[ID_BYTES];
    project_bytes(store, root);
    if (memcmp(root, header + ROOT_OFFSET, sizeof(root)) != 0) return WRONG_PROJECT;
    size_t size = 0;
    for (size_t i = LENGTH_OFFSET; i < HASH_OFFSET; i++) size = (size << 8) | header[i];
    if (size > DRAFT_LIMIT) return TOO_LARGE;
    if ((off_t)(HEADER_SIZE + size) != file->st_size) return INVALID_PAYLOAD;
    *length = size;
    return 0;
}

static int read_body(int fd, size_t length, uint8_t hash[CC_SHA256_DIGEST_LENGTH],
                     moonbit_bytes_t bytes) {
    CC_SHA256_CTX digest;
    CC_SHA256_Init(&digest);
    uint8_t chunk[8192];
    for (size_t offset = 0; offset < length;) {
        size_t count = length - offset;
        if (count > sizeof(chunk)) count = sizeof(chunk);
        uint8_t *target = bytes != NULL ? bytes + offset : chunk;
        int result = read_all(fd, target, count);
        if (result != 0) return result;
        CC_SHA256_Update(&digest, target, (CC_LONG)count);
        offset += count;
    }
    CC_SHA256_Final(hash, &digest);
    return 0;
}

static bool same_record(const Record *a, const Record *b) {
    return a->present == b->present && (!a->present ||
        (same_identity(&a->file, &b->file) && memcmp(a->hash, b->hash, sizeof(a->hash)) == 0));
}

static int read_record(const DraftStore *store, Record *record, moonbit_bytes_t *out) {
    int fd;
    int result = open_private(store->parent, store->leaf, &fd, &record->file);
    if (result == MISSING) {
        record->present = false;
        return 0;
    }
    if (result != 0) return result;
    record->present = true;
    uint8_t header[HEADER_SIZE];
    size_t length;
    moonbit_bytes_t bytes = NULL;
    result = read_header(fd, store, &record->file, header, &length);
    if (result == 0) {
        if (out != NULL) bytes = moonbit_make_bytes_raw((int32_t)length);
        result = read_body(fd, length, record->hash, bytes);
    }
    if (result == 0 && memcmp(record->hash, header + HASH_OFFSET, sizeof(record->hash)) != 0) {
        result = INVALID_PAYLOAD;
    }
    if (result == 0) result = verify_named(store->parent, store->leaf, &record->file);
    close(fd);
    if (result == 0 && out != NULL) *out = bytes;
    else if (bytes != NULL) moonbit_decref(bytes);
    return result;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_draft_load(DraftStore *store, int32_t *outcome) {
    Record actual = {0};
    moonbit_bytes_t bytes = NULL;
    int result = verify_binding(store);
    if (result == 0) result = read_record(store, &actual, &bytes);
    if (result == 0 && store->initialized && !same_record(&actual, &store->expected)) {
        result = CONFLICT;
    }
    if (result == 0) {
        store->expected = actual;
        store->initialized = true;
        if (!actual.present) result = MISSING;
    }
    *outcome = result;
    if (result == 0) return bytes;
    if (bytes != NULL) moonbit_decref(bytes);
    return moonbit_make_bytes_raw(0);
}

static int stage_record(const DraftStore *store, int fd, const uint8_t *payload,
                        size_t length, Record *replacement) {
    uint8_t header[HEADER_SIZE];
    memcpy(header, draft_magic, ROOT_OFFSET);
    project_bytes(store, header + ROOT_OFFSET);
    for (int i = 0; i < 4; i++) {
        header[LENGTH_OFFSET + i] = (uint8_t)(length >> (8 * (3 - i)));
    }
    CC_SHA256(payload, (CC_LONG)length, replacement->hash);
    memcpy(header + HASH_OFFSET, replacement->hash, sizeof(replacement->hash));
    int result = prepare_private(fd);
    if (result == 0) result = write_all(fd, header, sizeof(header));
    if (result == 0) result = write_all(fd, payload, length);
    if (result == 0 && (fsync(fd) < 0 || fstat(fd, &replacement->file) < 0)) {
        result = io_error(errno);
    }
    return result;
}

MOONBIT_FFI_EXPORT int32_t nb_draft_save(DraftStore *store, moonbit_bytes_t bytes) {
    size_t length = (size_t)Moonbit_array_length(bytes);
    if (length > DRAFT_LIMIT) return TOO_LARGE;
    int result = verify_binding(store);
    if (result != 0) return result;
    if (!store->initialized) return CLOSED;

    char temp[TEMP_NAME_CAP];
    int fd = make_temp(store->parent, temp);
    if (fd < 0) return fd;
    Record replacement = { .present = true };
    result = stage_record(store, fd, bytes, length, &replacement);
    if (result == 0) result = verify_binding(store);
    Record actual = {0};
    if (result == 0) result = read_record(store, &actual, NULL);
    if (result == 0 && !same_record(&actual, &store->expected)) result = CONFLICT;
    if (result == 0) result = verify_named(store->parent, temp, &replacement.file);
    if (result == 0) {
        int renamed = actual.present
            ? renameat(store->parent, temp, store->parent, store->leaf)
            : renameatx_np(store->parent, temp, store->parent, store->leaf, RENAME_EXCL);
        if (renamed < 0) result = errno == ENOENT || errno == EEXIST ? CONFLICT : io_error(errno);
    }
    if (result == 0) store->expected = replacement;
    else remove_temp(store->parent, temp, fd);
    close(fd);
    return result;
}

MOONBIT_FFI_EXPORT void nb_draft_close(DraftStore *store) {
    close_store(store);
}
