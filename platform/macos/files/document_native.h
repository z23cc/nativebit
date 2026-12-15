#ifndef NB_DOCUMENT_NATIVE_H
#define NB_DOCUMENT_NATIVE_H

#include "file_identity.h"

enum { DOCUMENT_LIMIT = 128 * 1024, SIGNATURE_WORDS = 3 * ID_WORDS };

int nb_document_read_snapshot(const char *root, const char *path,
                              const struct stat *expected_root,
                              const struct stat *expected_parent,
                              uint8_t *buffer, uint64_t *signature);

#endif
