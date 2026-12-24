#include <stdio.h>
#include "moonbit.h"
#ifndef _WIN32
#include <dlfcn.h>
#endif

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

/* Outlines come from a host library that only --text builds, so that nothing else has to link one. */
typedef int32_t (*outline_fn)(const uint16_t *, int32_t, const uint16_t *, int32_t, const double *,
                              int32_t, int32_t, double *, int32_t);
static outline_fn outline;

MOONBIT_FFI_EXPORT int32_t suite_load(moonbit_bytes_t library, moonbit_bytes_t fonts) {
#ifndef _WIN32
  void *lib = dlopen((const char *)library, RTLD_NOW);
  void (*add_fonts)(const char *) = lib ? (void (*)(const char *))dlsym(lib, "suite_fonts") : 0;
  outline = lib ? (outline_fn)dlsym(lib, "nb_host_text_outline") : 0;
  if (add_fonts) add_fonts((const char *)fonts);
#endif
  return outline != 0;
}

MOONBIT_FFI_EXPORT int32_t suite_outline(moonbit_string_t text, moonbit_string_t families, double *spans,
                                         int32_t rtl, double *out) {
  return outline(text, Moonbit_array_length(text), families, Moonbit_array_length(families), spans,
                 Moonbit_array_length(spans), rtl, out, Moonbit_array_length(out));
}
