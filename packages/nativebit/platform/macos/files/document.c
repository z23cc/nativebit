#include <moonbit.h>
#include <CommonCrypto/CommonDigest.h>

#include "document_native.h"

#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/acl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

enum {
    CONFLICT = -1, INVALID_PATH = -2, NOT_REGULAR = -3,
    TOO_LARGE = -4, READ_ONLY = -5, IO_BASE = 1024,
};

typedef struct {
    int parent;
    char leaf[NAME_MAX + 1];
    struct stat root_stat;
    struct stat parent_stat;
} Location;

static int io_error(int error) {
    return -IO_BASE - error;
}

static int resolve_error(int error, bool saving) {
    if (error == ENOENT || error == ELOOP || error == ENOTDIR) {
        if (saving) return CONFLICT;
        if (error != ENOENT) return INVALID_PATH;
    }
    return io_error(error);
}

static void make_signature(const Location *location, const struct stat *file,
                           uint64_t out[SIGNATURE_WORDS]) {
    identity(&location->root_stat, out);
    identity(&location->parent_stat, out + ID_WORDS);
    identity(file, out + 2 * ID_WORDS);
}

static bool valid_relative_path(const char *path) {
    if (strlen(path) >= PATH_MAX) return false;
    for (;;) {
        size_t length = strcspn(path, "/");
        if (length == 0 || length > NAME_MAX ||
            (length == 1 && path[0] == '.') ||
            (length == 2 && path[0] == '.' && path[1] == '.')) return false;
        if (path[length] == '\0') return true;
        path += length + 1;
    }
}

static int resolve(const char *root, const char *path, Location *out, bool saving) {
    if (*root == '\0' || strlen(root) >= PATH_MAX || !valid_relative_path(path)) {
        return INVALID_PATH;
    }
    const int dir_flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_DIRECTORY;
    int dir = open(root, dir_flags);
    if (dir < 0) return resolve_error(errno, saving);
    if (fstat(dir, &out->root_stat) < 0) {
        int error = errno;
        close(dir);
        return io_error(error);
    }
    for (;;) {
        size_t length = strcspn(path, "/");
        memcpy(out->leaf, path, length);
        out->leaf[length] = '\0';
        if (path[length] == '\0') break;
        int next = openat(dir, out->leaf, dir_flags | O_NOFOLLOW);
        int error = errno;
        close(dir);
        if (next < 0) return resolve_error(error, saving);
        dir = next;
        path += length + 1;
    }
    if (fstat(dir, &out->parent_stat) < 0) {
        int error = errno;
        close(dir);
        return io_error(error);
    }
    out->parent = dir;
    return 0;
}

static int open_regular(const Location *location, struct stat *opened, bool saving) {
    struct stat named;
    if (fstatat(location->parent, location->leaf, &named, AT_SYMLINK_NOFOLLOW) < 0) {
        return resolve_error(errno, saving);
    }
    if (S_ISLNK(named.st_mode)) return saving ? CONFLICT : INVALID_PATH;
    if (!S_ISREG(named.st_mode)) return saving ? CONFLICT : NOT_REGULAR;
    int fd = openat(location->parent, location->leaf,
                    O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return resolve_error(errno, saving);
    if (fstat(fd, opened) < 0) {
        int error = errno;
        close(fd);
        return io_error(error);
    }
    if (!S_ISREG(opened->st_mode) || !same_identity(&named, opened)) {
        close(fd);
        return CONFLICT;
    }
    return fd;
}

static int check_path(const char *root, const char *path, const Location *initial,
                      const struct stat *file) {
    Location current;
    int result = resolve(root, path, &current, true);
    if (result < 0) return result;
    struct stat named;
    if (!same_identity(&current.root_stat, &initial->root_stat) ||
        !same_identity(&current.parent_stat, &initial->parent_stat)) {
        result = CONFLICT;
    } else if (fstatat(current.parent, current.leaf, &named, AT_SYMLINK_NOFOLLOW) < 0) {
        result = resolve_error(errno, true);
    } else if (!same_observation(&named, file)) {
        result = CONFLICT;
    }
    close(current.parent);
    return result;
}

static ssize_t read_at(int fd, void *buffer, size_t length, off_t offset) {
    ssize_t n;
    do {
        n = pread(fd, buffer, length, offset);
    } while (n < 0 && errno == EINTR);
    return n;
}

static int load(int fd, const struct stat *file, uint8_t *buffer) {
    if (file->st_size > DOCUMENT_LIMIT) return TOO_LARGE;
    size_t used = 0;
    while (used <= DOCUMENT_LIMIT) {
        ssize_t n = read_at(fd, buffer + used, DOCUMENT_LIMIT + 1 - used, used);
        if (n < 0) return io_error(errno);
        if (n == 0) return (int)used;
        used += (size_t)n;
    }
    return TOO_LARGE;
}

int nb_document_read_snapshot(const char *base, const char *relative,
                              const struct stat *expected_root,
                              const struct stat *expected_parent,
                              uint8_t *buffer, uint64_t *signature) {
    Location location;
    int result = resolve(base, relative, &location, false);
    if (result < 0) return result;
    if ((expected_root && !same_identity(expected_root, &location.root_stat)) ||
        (expected_parent && !same_identity(expected_parent, &location.parent_stat))) {
        close(location.parent);
        return CONFLICT;
    }
    struct stat file;
    int fd = open_regular(&location, &file, false);
    if (fd < 0) {
        close(location.parent);
        return fd;
    }
    result = load(fd, &file, buffer);
    if (result >= 0) {
        int checked = check_path(base, relative, &location, &file);
        if (checked < 0) result = checked;
        else make_signature(&location, &file, signature);
    }
    close(fd);
    close(location.parent);
    return result;
}

MOONBIT_FFI_EXPORT int32_t nb_document_open(moonbit_bytes_t root, moonbit_bytes_t path,
                                           uint8_t *buffer, uint64_t *signature) {
    return nb_document_read_snapshot((const char *)root, (const char *)path,
                                     NULL, NULL, buffer, signature);
}

static int compare_file(int fd, const uint8_t *expected, size_t length) {
    uint8_t chunk[8192];
    size_t used = 0;
    while (used < length) {
        size_t remaining = length - used;
        ssize_t n = read_at(fd, chunk, remaining < sizeof(chunk) ? remaining : sizeof(chunk), used);
        if (n < 0) return io_error(errno);
        if (n == 0 || memcmp(chunk, expected + used, (size_t)n) != 0) return CONFLICT;
        used += (size_t)n;
    }
    ssize_t tail = read_at(fd, chunk, 1, used);
    if (tail < 0) return io_error(errno);
    return tail == 0 ? 0 : CONFLICT;
}

static int check_writable(const Location *location, const struct stat *file) {
    // Only transfer user flags that remain meaningful on a fresh, uncompressed inode.
    const uint32_t transferable = UF_HIDDEN | UF_NODUMP | UF_TRACKED;
    if (!(file->st_mode & 0222) || (file->st_mode & (S_ISUID | S_ISGID)) ||
        (file->st_flags & ~transferable)) {
        return READ_ONLY;
    }
    if (faccessat(location->parent, location->leaf, W_OK,
                  AT_EACCESS | AT_SYMLINK_NOFOLLOW) < 0) {
        int error = errno;
        if (error == EACCES || error == EPERM || error == EROFS) return READ_ONLY;
        return resolve_error(error, true);
    }
    return 0;
}

static int make_temp(int parent, char name[40]) {
    for (int i = 0; i < 16; i++) {
        uint32_t random[3];
        arc4random_buf(random, sizeof(random));
        snprintf(name, 40, ".nb-save-%08x%08x%08x", random[0], random[1], random[2]);
        int fd = openat(parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd >= 0) return fd;
        if (errno != EEXIST) return io_error(errno);
    }
    return io_error(EEXIST);
}

static int clear_acl(int fd) {
    acl_t empty = acl_init(0);
    if (empty == NULL) return io_error(errno);
    int result = acl_set_fd(fd, empty);
    int error = errno;
    acl_free(empty);
    return result == 0 || error == ENOTSUP ? 0 : io_error(error);
}

static int stage(int fd, int source, const struct stat *file,
                 const uint8_t *contents, size_t length) {
    // Remove any inherited directory ACL before writing the private temporary file.
    int result = clear_acl(fd);
    if (result < 0) return result;
    size_t written = 0;
    while (written < length) {
        ssize_t n = write(fd, contents + written, length - written);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return io_error(n == 0 ? EIO : errno);
        written += (size_t)n;
    }
    struct stat temp;
    if (fstat(fd, &temp) < 0) return io_error(errno);
    if ((temp.st_uid != file->st_uid || temp.st_gid != file->st_gid) &&
        fchown(fd, file->st_uid, file->st_gid) < 0) return io_error(errno);
    if (fchmod(fd, file->st_mode & 07777) < 0 ||
        fcopyfile(source, fd, NULL, COPYFILE_ACL | COPYFILE_XATTR) < 0 ||
        (file->st_flags && fchflags(fd, file->st_flags) < 0) ||
        fsync(fd) < 0 || fstat(fd, &temp) < 0) return io_error(errno);
    if (temp.st_flags != file->st_flags) return READ_ONLY;
    return 0;
}

static void discard_temp(int parent, const char *name, int fd) {
    struct stat opened, named;
    if (fstat(fd, &opened) == 0 &&
        fstatat(parent, name, &named, AT_SYMLINK_NOFOLLOW) == 0 &&
        same_identity(&opened, &named)) {
        if (unlinkat(parent, name, 0) < 0 && (errno == EACCES || errno == EPERM)) {
            (void)clear_acl(fd);
            (void)unlinkat(parent, name, 0);
        }
    }
}

static int publish(const char *root, const char *path, const Location *location,
                   int source, const struct stat *file,
                   const uint8_t *previous, size_t previous_length,
                   const uint8_t *next, size_t next_length, uint64_t *output) {
    char name[40];
    int fd = make_temp(location->parent, name);
    if (fd < 0) return fd;
    int result = stage(fd, source, file, next, next_length);
    if (result == 0) result = compare_file(source, previous, previous_length);
    if (result == 0) result = check_path(root, path, location, file);
    struct stat replacement, named;
    if (result == 0 &&
        (fstat(fd, &replacement) < 0 ||
         fstatat(location->parent, name, &named, AT_SYMLINK_NOFOLLOW) < 0)) {
        result = io_error(errno);
    }
    if (result == 0 && !same_observation(&replacement, &named)) result = CONFLICT;
    if (result == 0 && renameat(location->parent, name, location->parent, location->leaf) < 0) {
        result = resolve_error(errno, true);
    }
    if (result == 0) make_signature(location, &replacement, output);
    else discard_temp(location->parent, name, fd);
    close(fd);
    return result;
}

MOONBIT_FFI_EXPORT int32_t nb_document_save(
    moonbit_bytes_t root, moonbit_bytes_t path, moonbit_bytes_t previous,
    const uint64_t *signature, moonbit_bytes_t next, uint64_t *output) {
    const char *base = (const char *)root;
    const char *relative = (const char *)path;
    Location location;
    int result = resolve(base, relative, &location, true);
    if (result < 0) return result;
    struct stat file;
    int fd = open_regular(&location, &file, true);
    if (fd < 0) {
        close(location.parent);
        return fd;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) < 0) {
        int error = errno;
        result = error == EWOULDBLOCK ? CONFLICT : io_error(error);
    } else if (fstat(fd, &file) < 0) {
        result = io_error(errno);
    } else {
        uint64_t current[SIGNATURE_WORDS];
        make_signature(&location, &file, current);
        if (memcmp(current, signature, sizeof(current)) != 0) result = CONFLICT;
    }
    if (result == 0) result = check_path(base, relative, &location, &file);
    size_t previous_length = (size_t)Moonbit_array_length(previous);
    if (result == 0) result = compare_file(fd, previous, previous_length);
    if (result == 0) result = check_writable(&location, &file);
    if (result == 0) {
        result = publish(base, relative, &location, fd, &file, previous,
                         previous_length, next, (size_t)Moonbit_array_length(next), output);
    }
    close(fd);
    close(location.parent);
    return result;
}


MOONBIT_FFI_EXPORT moonbit_bytes_t nb_document_version(
    const uint64_t *signature, moonbit_bytes_t original) {
    uint8_t version[SIGNATURE_WORDS * 8 + CC_SHA256_DIGEST_LENGTH];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    encode_words(signature, SIGNATURE_WORDS, version);
    CC_SHA256(original, (CC_LONG)Moonbit_array_length(original),
              version + SIGNATURE_WORDS * 8);
    CC_SHA256(version, sizeof(version), digest);
    const char prefix[] = "nbdoc1:";
    const char hex[] = "0123456789abcdef";
    moonbit_bytes_t output = moonbit_make_bytes_raw(sizeof(prefix) - 1 + 2 * sizeof(digest));
    memcpy(output, prefix, sizeof(prefix) - 1);
    for (size_t i = 0; i < sizeof(digest); i++) {
        output[sizeof(prefix) - 1 + 2 * i] = hex[digest[i] >> 4];
        output[sizeof(prefix) + 2 * i] = hex[digest[i] & 15];
    }
    return output;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_files_error(int32_t code) {
    const char *s = strerror(code);
    moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)strlen(s));
    memcpy(out, s, strlen(s));
    return out;
}
