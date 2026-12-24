#pragma once
#include "nb_services.h"
#include <stdbool.h>
enum { TCP_OPEN, TCP_READ_BYTES, TCP_WRITE_BYTES, TCP_UPGRADE, TCP_FINISH };
enum { NB_TCP_NETWORK = -5, NB_TCP_TLS = -6, NB_TCP_TIMEOUT = -2 };
#ifdef __cplusplus
extern "C" {
#endif
int64_t nb_tcp_new(const char *host, int port, int mode, int keep_alive);
void nb_tcp_start(int64_t h, int op, const uint8_t *bytes, int n, int timeout, int64_t queue, int ticket);
void nb_tcp_copy(int64_t h, uint8_t *dst, int n);
void nb_tcp_close(int64_t h);
#ifdef __cplusplus
}
#endif
