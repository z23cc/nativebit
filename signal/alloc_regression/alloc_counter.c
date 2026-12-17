#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

static bool counting;
static int32_t calls;

void *__real_mi_malloc(size_t size);

void *__wrap_mi_malloc(size_t size) {
    if (counting) {
        ++calls;
    }
    return __real_mi_malloc(size);
}

void nb_signal_count_allocations_begin(void) {
    calls = 0;
    counting = true;
}

int32_t nb_signal_count_allocations_end(void) {
    counting = false;
    return calls;
}

int32_t nb_signal_read_probe(const int32_t *array) {
    return array[0];
}
