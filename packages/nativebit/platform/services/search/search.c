#ifndef __APPLE__
#include <stdint.h>
int32_t nb_search_available(void) { return 0; }
void nb_search_submit(int64_t bus, int32_t ticket, int32_t op, const uint16_t *text, int32_t n) {
  (void)bus; (void)ticket; (void)op; (void)text; (void)n;
}
#endif
