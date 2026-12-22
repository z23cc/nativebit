#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "moonbit.h"

enum {
  NB_WORKSPACE_MISSING = -1,
  NB_WORKSPACE_TOO_LARGE = -2,
  NB_WORKSPACE_READ_FAILED = -3,
};

MOONBIT_FFI_EXPORT int32_t nb_workspace_read(moonbit_bytes_t path,
                                             uint8_t *buffer, int32_t limit) {
  int fd = open((const char *)path,
                O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
  if (fd < 0) {
    return errno == ENOENT ? NB_WORKSPACE_MISSING : NB_WORKSPACE_READ_FAILED;
  }

  struct stat info;
  int32_t result = NB_WORKSPACE_READ_FAILED;
  if (fstat(fd, &info) == 0 && S_ISREG(info.st_mode)) {
    if (info.st_size > limit) {
      result = NB_WORKSPACE_TOO_LARGE;
    } else {
      int32_t used = 0;
      while (used <= limit) {
        ssize_t n = read(fd, buffer + used, (size_t)(limit + 1 - used));
        if (n == 0) {
          result = used;
          break;
        }
        if (n > 0) {
          used += (int32_t)n;
        } else if (errno != EINTR) {
          break;
        }
      }
      if (used > limit) {
        result = NB_WORKSPACE_TOO_LARGE;
      }
    }
  }
  close(fd);
  return result;
}

MOONBIT_FFI_EXPORT int32_t nb_workspace_replace(moonbit_bytes_t path_bytes,
                                                moonbit_bytes_t data,
                                                int32_t size) {
  const char *path = (const char *)path_bytes;
  size_t parent_len = (size_t)(strrchr(path, '/') - path) + 1;
  const char suffix[] = ".nativebit-workspace.XXXXXX";
  char *temporary = malloc(parent_len + sizeof(suffix));
  if (!temporary) {
    return 0;
  }
  memcpy(temporary, path, parent_len);
  memcpy(temporary + parent_len, suffix, sizeof(suffix));

  int fd = mkstemp(temporary);
  if (fd < 0) {
    free(temporary);
    return 0;
  }

  int32_t used = 0;
  while (used < size) {
    ssize_t n = write(fd, data + used, (size_t)(size - used));
    if (n > 0) {
      used += (int32_t)n;
    } else if (n == 0 || errno != EINTR) {
      break;
    }
  }
  int success = used == size && fsync(fd) == 0;
  if (close(fd) != 0) {
    success = 0;
  }
  if (success) {
    success = rename(temporary, path) == 0;
  }
  if (!success) {
    unlink(temporary);
  }
  free(temporary);
  return success;
}
