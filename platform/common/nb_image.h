#ifndef NATIVEBIT_IMAGE_H
#define NATIVEBIT_IMAGE_H

// Image files decoded off the UI thread by the platform's codecs (`docs/images.md`): ImageIO on
// Apple hosts, WIC on Windows. Every call is made on the UI thread; a finished decode wakes the
// dispatch pump like a changed surface.

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Answers of `nb_host_image_poll`.
#define NB_IMAGE_PENDING 0
#define NB_IMAGE_READY 1
#define NB_IMAGE_CORRUPT 2
#define NB_IMAGE_UNSUPPORTED 3
#define NB_IMAGE_OUT_OF_MEMORY 4
// Only of `nb_host_image_shrink`.
#define NB_IMAGE_TOO_LARGE 5

// A ticket for a copy of the file, 0 when it cannot be taken. The caller has checked the header
// and its pixel count.
int32_t nb_host_image_open(int64_t app_handle, const uint8_t *bytes, int32_t len);
// Starts decoding one frame, upright and no wider or higher than `max_side`. A decode still
// running for the ticket is given up.
void nb_host_image_decode(int64_t app_handle, int32_t ticket, int32_t frame, int32_t max_side);
// The state of the last decode. Once it is ready: the picture's width and height, then those of
// the whole picture before it was scaled down, upright too.
int32_t nb_host_image_poll(int64_t app_handle, int32_t ticket, int32_t *out_wh4);
// Copies the picture: premultiplied sRGB BGRA8 rows without padding, exactly `len` bytes.
int32_t nb_host_image_read(int64_t app_handle, int32_t ticket, uint8_t *out, int32_t len);
// Uploads the picture into a surface of its size (`nb_host_surface_upload_pixels`).
int32_t nb_host_image_place(
    int64_t app_handle, int32_t ticket, uint32_t surface_id, uint32_t surface_gen);
void nb_host_image_close(int64_t app_handle, int32_t ticket);
// Tickets open now, for leak checks.
int32_t nb_host_image_open_count(int64_t app_handle);

// Any thread, no app: the first frame of a file as a JPEG of `quality` 1 to 100, or a PNG for 0.
// Upright, no side over `max_side`, never enlarged, sRGB; a JPEG is laid on white. Answers a poll
// code and in `out_info3` the length of `*out`. A picture of more than `max_pixels` is refused with
// its size in the other two before its pixels take memory. Release `*out` with the call below.
int32_t nb_host_image_shrink(const uint8_t *bytes, int32_t len, int32_t max_side, int32_t quality,
                             int64_t max_pixels, uint8_t **out, int32_t *out_info3);
void nb_host_image_shrink_free(uint8_t *out);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_IMAGE_H
