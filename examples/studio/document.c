#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "moonbit.h"

// A directory can be swapped for a symlink between enumeration and activation.
MOONBIT_FFI_EXPORT int32_t nb_studio_document(moonbit_bytes_t base,
    moonbit_bytes_t path, uint8_t *bytes, int32_t cap) {
  int dir = open((const char *)base, O_DIRECTORY | O_RDONLY | O_CLOEXEC);
  if (dir < 0) return -1;
  const char *part = (const char *)path;
  for (;;) {
    size_t len = strcspn(part, "/");
    char name[256];
    if (!len || len >= sizeof name) break;
    memcpy(name, part, len);
    name[len] = 0;
    if (!strcmp(name, ".") || !strcmp(name, "..")) break;
    int more = part[len] != 0;
    int fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC |
                    O_NONBLOCK | (more ? O_DIRECTORY : 0));
    close(dir);
    if (fd < 0) return -1;
    dir = fd;
    if (!more) {
      struct stat st;
      if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size >= cap) break;
      int32_t n = 0;
      while (n < cap) {
        ssize_t r = read(fd, bytes + n, cap - n);
        if (r < 0 && errno == EINTR) continue;
        if (r < 0) break;
        if (!r) {
          close(fd);
          return n;
        }
        n += (int32_t)r;
      }
      break;
    }
    part += len + 1;
  }
  close(dir);
  return -1;
}
