#pragma once
#include "nb_http.h"
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <windows.h>
#include <io.h>
#include <share.h>
#include <bcrypt.h>
#pragma comment(lib, "bcrypt.lib")
#define nb_seek _fseeki64
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#define nb_seek fseeko
#endif

// B is a delimiter, T is literal UTF-8, F is offset:length:source.
// Every record ends in NUL. The owning worker keeps the descriptor alive.
typedef struct {
  const char *text;
  FILE *file;
  int64_t size, offset;
  int length;
} NbPiece;

typedef struct {
  char delimiter[35];
  bool generated, once;
  int count, length;
  NbPiece parts[514];
} NbUpload;

static void nb_up_free(NbUpload *u) {
  if (!u) return;
  for (int i = 0; i < u->count; i++)
    if (u->parts[i].file) fclose(u->parts[i].file);
  free(u);
}

static int64_t nb_size(FILE *file) {
#ifdef _WIN32
  return _filelengthi64(_fileno(file));
#else
  struct stat st;
  return !fstat(fileno(file), &st) && S_ISREG(st.st_mode) ? st.st_size : -1;
#endif
}

static FILE *nb_file(const char *name) {
#ifdef _WIN32
  wchar_t path[32768];
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, name, -1, path, 32768)) return NULL;
  return _wfsopen(path, L"rb", _SH_DENYNO);
#else
  int fd = open(name, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) return NULL;
  FILE *file = fdopen(fd, "rb");
  if (!file) close(fd);
  return file;
#endif
}

static int nb_up_open(NbUpload **out, const char *p, int length, int limit) {
  NbUpload *u = *out = (NbUpload *)calloc(1, sizeof(NbUpload));
  if (!u) return HTTP_LIMIT;
  if (length <= 0 || p[length - 1]) return HTTP_INVALID;
  if (*p == 'S' || *p == 'R') {
    u->once = *p == 'S';
    u->generated = true;
    u->length = atoi(p + 1);
    return u->length > limit ? HTTP_LIMIT : 0;
  }
  if (*p == 'B') {
    unsigned char bytes[16];
#ifdef _WIN32
    if (BCryptGenRandom(NULL, bytes, sizeof bytes, BCRYPT_USE_SYSTEM_PREFERRED_RNG)) return HTTP_INVALID;
#else
    arc4random_buf(bytes, sizeof bytes);
#endif
    memcpy(u->delimiter, "--", 2);
    for (int i = 0; i < 32; i++)
      u->delimiter[i + 2] = "0123456789abcdef"[(bytes[i / 2] >> (4 * (i % 2))) & 15];
  }
  const char *end = p + length;
  for (; p < end; p += strlen(p) + 1) {
    if (u->count == 514 || !*p) return HTTP_INVALID;
    NbPiece *item = u->parts + u->count++;
    int64_t n;
    if (*p == 'F') {
      char *q;
      item->offset = strtoll(p + 1, &q, 10);
      if (*q != ':' || item->offset < 0) return HTTP_INVALID;
      n = strtoll(q + 1, &q, 10);
      if (*q != ':' || !(item->file = nb_file(q + 1))) return HTTP_INVALID;
      item->size = nb_size(item->file);
      if (item->size < item->offset || n > item->size - item->offset) return HTTP_INVALID;
      if (n < 0) n = item->size - item->offset;
    } else {
      item->text = *p == 'B' ? u->delimiter : p + 1;
      if (*p != 'B' && strstr(item->text, u->delimiter + 2)) return HTTP_INVALID;
      n = (int64_t)strlen(item->text);
    }
    if (n > limit - u->length) return HTTP_LIMIT;
    item->length = (int)n;
    u->length += (int)n;
  }
  return 0;
}

static bool nb_up_same(NbUpload *u) {
  if (u)
    for (int i = 0; i < u->count; i++) {
      NbPiece *p = u->parts + i;
      if (p->file && nb_size(p->file) != p->size) return false;
    }
  return true;
}

// Positional reads also handle partial WinHTTP writes and redirect replay.
// Check the overlap so a boundary spanning two reads cannot reach the wire.
static int nb_up_read(NbUpload *u, int at, uint8_t *dst, int cap) {
  for (int i = 0; i < u->count; i++) {
    NbPiece *p = u->parts + i;
    if (at >= p->length) {
      at -= p->length;
      continue;
    }
    int n = p->length - at;
    if (n > cap) n = cap;
    if (!p->file) {
      memcpy(dst, p->text + at, n);
      return n;
    }
    int back = u->delimiter[0] ? (at < 31 ? at : 31) : 0;
    if (cap <= back) return -1;
    if (n > cap - back) n = cap - back;
    if (nb_seek(p->file, p->offset + at - back, SEEK_SET) ||
        fread(dst, 1, (size_t)(n + back), p->file) != (size_t)(n + back) || nb_size(p->file) != p->size)
      return -1;
    if (u->delimiter[0]) {
      for (int j = 0; j + 32 <= n + back; j++)
        if (dst[j] == (uint8_t)u->delimiter[2] && !memcmp(dst + j, u->delimiter + 2, 32)) return -1;
      if (back) memmove(dst, dst + back, n);
    }
    return n;
  }
  return -1;
}
