#include <stdio.h>
#include "moonbit.h"

/* The path ends with a zero. A file that cannot be read is empty. */
MOONBIT_FFI_EXPORT moonbit_bytes_t suite_read(moonbit_bytes_t path) {
  FILE *f = fopen((const char *)path, "rb");
  if (!f) return moonbit_make_bytes(0, 0);
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  rewind(f);
  moonbit_bytes_t b = moonbit_make_bytes((int32_t)n, 0);
  if (fread(b, 1, n, f) != (size_t)n) b = moonbit_make_bytes(0, 0);
  fclose(f);
  return b;
}

MOONBIT_FFI_EXPORT int32_t suite_write(moonbit_bytes_t path, uint8_t *data, int32_t n) {
  FILE *f = fopen((const char *)path, "wb");
  if (!f) return 0;
  size_t done = fwrite(data, 1, n, f);
  return fclose(f) == 0 && done == (size_t)n;
}
