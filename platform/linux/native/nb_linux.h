#pragma once
#include "../../common/nb_host_core.h"

#ifdef NB_LINUX_TEST
void nb_test_lose_device(int64_t app);
uint64_t nb_test_damage(int64_t target);
#endif

extern "C" {
int32_t nb_host_surface_create(int64_t, int32_t, int32_t, uint32_t, uint32_t *);
void nb_host_surface_destroy(int64_t, uint32_t, uint32_t);
int32_t nb_host_surface_is_alive(int64_t, uint32_t, uint32_t);
int32_t nb_host_surface_size_px(int64_t, uint32_t, uint32_t, int32_t *);
uint64_t nb_host_surface_revision(int64_t, uint32_t, uint32_t);
int32_t nb_host_surface_resize(int64_t, uint32_t, uint32_t, int32_t, int32_t);
int32_t nb_host_surface_upload_bgra8(int64_t, uint32_t, uint32_t, const uint8_t *, int32_t,
                                     int32_t, int32_t, int32_t);
int32_t nb_host_surface_upload_pixels(int64_t, uint32_t, uint32_t, const uint8_t *, int32_t,
                                      int32_t, int32_t, int32_t, int32_t, int32_t, int32_t);
int32_t nb_host_surface_gpu_fill_rgba(int64_t, uint32_t, uint32_t, uint32_t);
}
