#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
int64_t nb_pdf_open(const uint8_t *, int32_t, const uint8_t *, int32_t);
int64_t nb_pdf_request(int64_t, int32_t, int32_t, int32_t);
int32_t nb_pdf_poll(int64_t);
void nb_pdf_copy(int64_t, uint8_t *);
void nb_pdf_drop(int64_t);
#ifdef __cplusplus
}
#endif
