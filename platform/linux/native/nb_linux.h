#pragma once
// The minimum versions in Ubuntu 24.04 keep the X11 and animated GIF APIs.
#ifndef GDK_VERSION_MIN_REQUIRED
#define GDK_VERSION_MIN_REQUIRED GDK_VERSION_4_14
#endif
#ifndef GDK_PIXBUF_VERSION_MIN_REQUIRED
#define GDK_PIXBUF_VERSION_MIN_REQUIRED GDK_PIXBUF_VERSION_2_40
#endif
#include "../../common/nb_host_core.h"
#include "../../common/nb_image.h"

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

extern "C" int nb_linux_stage_font(int64_t, uint32_t, const uint8_t *, int, int, int, int,
                                    const uint16_t *, int, const uint32_t *, int);
extern "C" void nb_linux_publish_fonts(int64_t);
#include "../../common/nb_outline.h"
extern "C" int nb_linux_app_outline(int64_t, const uint16_t *, int, const uint16_t *, int,
                                     const double *, int, int, double *, int);
extern "C" uint32_t nb_linux_icon(int64_t,const char *,float,uint32_t *);

// Register after install_host_views, before the first placement. The factory
// returns a fresh unparented GTK widget. GTK takes its floating reference.
struct _GtkWidget;
using NbLinuxViewFactory=_GtkWidget *(*)(uint32_t window,uint64_t packed,uint64_t instance,uint32_t style);
extern "C" int nb_linux_register_view(int64_t app,uint32_t window,const char *,NbLinuxViewFactory);
