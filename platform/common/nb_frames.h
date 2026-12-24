#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { NB_FRAME_IO = 1, NB_FRAME_CV, NB_FRAME_D3D, NB_FRAME_GL };
enum { NB_FRAME_OK, NB_FRAME_CLOSED, NB_FRAME_LATE, NB_FRAME_FORMAT, NB_FRAME_SIZE,
       NB_FRAME_BUSY, NB_FRAME_LOST, NB_FRAME_DROPPED };
typedef void (*NbFrameDone)(void *ctx, int32_t status);
// Retain the writer while a producer can still offer frames. Only accepted
// offers call done, once, on any thread. Never call MoonBit from done.
int64_t nb_frames_new(int64_t app, int32_t w, int32_t h);
void nb_frames_retain(int64_t writer);
void nb_frames_release(int64_t writer);
int32_t nb_frames_offer(int64_t writer, uint64_t seq, int32_t kind, void *object,
                        NbFrameDone done, void *ctx);
int32_t nb_frames_poll(int64_t writer);
int32_t nb_frames_place(int64_t writer, uint32_t sid, uint32_t gen);
void nb_frames_close(int64_t writer);
#ifdef __linux__
int32_t nb_frames_current(int64_t writer);
#endif
#ifdef __cplusplus
}
#endif
