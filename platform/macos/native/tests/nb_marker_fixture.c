// A value a MoonBit test captures, to see when the last reference to it is gone.
// It needs the MoonBit runtime, so the tests that build without it cannot use it.
#include <stddef.h>
#include <stdint.h>

void *moonbit_make_external_object(void (*finalize)(void *self), uint32_t size);
static int32_t markers;
static void drop_marker(void *self) {
  (void)self;
  markers--;
}
void *nb_test_marker(void) {
  markers++;
  return moonbit_make_external_object(drop_marker, 8);
}
int32_t nb_test_touch(void *self) { return self != NULL; }
int32_t nb_test_markers(void) { return markers; }
