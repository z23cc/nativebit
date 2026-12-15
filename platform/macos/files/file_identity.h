#ifndef NB_FILE_IDENTITY_H
#define NB_FILE_IDENTITY_H

#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>

enum { ID_WORDS = 5, ID_BYTES = ID_WORDS * 8 };

static inline void identity(const struct stat *st, uint64_t out[ID_WORDS]) {
    out[0] = (uint64_t)st->st_dev;
    out[1] = (uint64_t)st->st_ino;
    out[2] = (uint64_t)st->st_gen;
    out[3] = (uint64_t)st->st_birthtimespec.tv_sec;
    out[4] = (uint64_t)st->st_birthtimespec.tv_nsec;
}

static inline bool same_identity(const struct stat *a, const struct stat *b) {
    uint64_t left[ID_WORDS], right[ID_WORDS];
    identity(a, left);
    identity(b, right);
    return memcmp(left, right, sizeof(left)) == 0;
}

static inline bool same_time(struct timespec a, struct timespec b) {
    return a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec;
}

static inline bool same_observation(const struct stat *a, const struct stat *b) {
    return same_identity(a, b) && a->st_size == b->st_size &&
           a->st_mode == b->st_mode && a->st_uid == b->st_uid &&
           a->st_gid == b->st_gid && a->st_flags == b->st_flags &&
           same_time(a->st_mtimespec, b->st_mtimespec) &&
           same_time(a->st_ctimespec, b->st_ctimespec);
}

static inline void encode_words(const uint64_t *words, size_t count, uint8_t *bytes) {
    for (size_t i = 0; i < count; i++) {
        for (int j = 0; j < 8; j++) {
            bytes[8 * i + j] = (uint8_t)(words[i] >> (8 * (7 - j)));
        }
    }
}

#endif
