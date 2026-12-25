// Image files decoded by ImageIO on a background queue (`docs/images.md`).
//
// Every entry point runs on the main thread. A job owns its copy of the file and its pixels and
// never touches the app context from the queue: it hops to the main thread to wake the loop.

#import "nb_apple_internal.h"
#include "../../common/nb_pixels.h"
#import <ImageIO/ImageIO.h>

@interface NbImageJob : NSObject {
@public
  os_unfair_lock _lock;
  // Guarded by `_lock`.
  uint64_t _asked;
  int32_t _state;
  uint8_t *_pixels;
  int32_t _width;
  int32_t _height;
  int32_t _fullWidth;
  int32_t _fullHeight;
  // Used on `_queue` only.
  CGImageSourceRef _source;
}
@property(nonatomic, strong) NSData *file;
@property(nonatomic, strong) dispatch_queue_t queue;
@end

@implementation NbImageJob
- (void)dealloc {
  free(_pixels);
  if (_source != NULL) {
    CFRelease(_source);
  }
}
@end

@interface NbImageStore : NSObject
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbImageJob *> *jobs;
@property(nonatomic, assign) int32_t nextTicket;
@end

@implementation NbImageStore
@end

static NbAppContext *nb_image_app(int64_t app_handle) {
  return app_handle == 0 ? nil : (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
}

static NbImageJob *nb_image_job(int64_t app_handle, int32_t ticket) {
  NbImageStore *store = nb_image_app(app_handle).imageStore;
  return store.jobs[@(ticket)];
}

// The upright size of the frame as the file has it. `wh` keeps the decoded size without one.
static void nb_image_full_size(CGImageSourceRef source, int32_t frame, int32_t *wh) {
  NSDictionary *info =
      CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, (size_t)frame, NULL));
  const int32_t w = [info[(__bridge NSString *)kCGImagePropertyPixelWidth] intValue];
  const int32_t h = [info[(__bridge NSString *)kCGImagePropertyPixelHeight] intValue];
  if (w > 0 && h > 0) {
    const BOOL sideways = [info[(__bridge NSString *)kCGImagePropertyOrientation] intValue] >= 5;
    wh[0] = sideways ? h : w;
    wh[1] = sideways ? w : h;
  }
}

uint8_t *nb_apple_image_rows(CGImageRef image, size_t w, size_t h, BOOL opaque) {
  uint8_t *pixels = calloc(h, w * 4U);
  if (pixels == NULL) {
    return NULL;
  }
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef draw = CGBitmapContextCreate(pixels, w, h, 8, w * 4U, space,
                                            (uint32_t)kCGImageAlphaPremultipliedFirst |
                                                (uint32_t)kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  if (draw == NULL) {
    free(pixels);
    return NULL;
  }
  if (opaque) {
    CGContextSetGrayFillColor(draw, 0, 1);
    CGContextFillRect(draw, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h));
  } else {
    CGContextSetBlendMode(draw, kCGBlendModeCopy);
  }
  CGContextDrawImage(draw, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), image);
  CGContextRelease(draw);
  return pixels;
}

// The upright frame no wider or higher than `max_side`, as premultiplied sRGB BGRA8 rows of
// `width * 4` bytes, and in `out_wh4` what `nb_host_image_poll` answers. Answers a poll code; the
// caller frees `*out`.
static int32_t nb_image_decode_frame(NbImageJob *job, int32_t frame, int32_t max_side,
                                     uint8_t **out, int32_t *out_wh4) {
  if (job->_source == NULL) {
    NSDictionary *keep = @{(__bridge NSString *)kCGImageSourceShouldCache : @NO};
    job->_source = CGImageSourceCreateWithData((__bridge CFDataRef)job.file,
                                               (__bridge CFDictionaryRef)keep);
  }
  if (job->_source == NULL || CGImageSourceGetType(job->_source) == NULL) {
    return NB_IMAGE_UNSUPPORTED;
  }
  NSDictionary *options = @{
    (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
    (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform : @YES,
    (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @(max_side),
    (__bridge NSString *)kCGImageSourceShouldCacheImmediately : @YES,
  };
  CGImageRef image = CGImageSourceCreateThumbnailAtIndex(job->_source, (size_t)frame,
                                                         (__bridge CFDictionaryRef)options);
  if (image == NULL) {
    return NB_IMAGE_CORRUPT;
  }
  const size_t w = CGImageGetWidth(image);
  const size_t h = CGImageGetHeight(image);
  int32_t state = NB_IMAGE_OUT_OF_MEMORY;
  if (w > 0 && h > 0 && w <= (size_t)max_side && h <= (size_t)max_side) {
    *out = nb_apple_image_rows(image, w, h, NO);
    if (*out != NULL) {
      out_wh4[0] = out_wh4[2] = (int32_t)w;
      out_wh4[1] = out_wh4[3] = (int32_t)h;
      nb_image_full_size(job->_source, frame, out_wh4 + 2);
      state = NB_IMAGE_READY;
    }
  }
  CGImageRelease(image);
  return state;
}

int32_t nb_host_image_open(int64_t app_handle, const uint8_t *bytes, int32_t len) {
  NbAppContext *app = nb_image_app(app_handle);
  if (app == nil || bytes == NULL || len <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbImageStore *store = app.imageStore;
    if (store == nil) {
      store = [[NbImageStore alloc] init];
      store.jobs = [NSMutableDictionary dictionary];
      app.imageStore = store;
    }
    if (store.nextTicket == INT32_MAX) {
      return 0;
    }
    NbImageJob *job = [[NbImageJob alloc] init];
    job->_lock = OS_UNFAIR_LOCK_INIT;
    job.file = [NSData dataWithBytes:bytes length:(NSUInteger)len];
    job.queue = dispatch_queue_create(
        "nativebit.image", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                   QOS_CLASS_USER_INITIATED, 0));
    store.nextTicket += 1;
    store.jobs[@(store.nextTicket)] = job;
    return store.nextTicket;
  }
}

void nb_host_image_decode(int64_t app_handle, int32_t ticket, int32_t frame, int32_t max_side) {
  @autoreleasepool {
    NbImageJob *job = nb_image_job(app_handle, ticket);
    if (job == nil || frame < 0 || max_side <= 0) {
      return;
    }
    os_unfair_lock_lock(&job->_lock);
    job->_asked += 1ULL;
    const uint64_t asked = job->_asked;
    job->_state = NB_IMAGE_PENDING;
    uint8_t *old = job->_pixels;
    job->_pixels = NULL;
    os_unfair_lock_unlock(&job->_lock);
    free(old);
    __weak NbAppContext *weakApp = nb_image_app(app_handle);
    dispatch_async(job.queue, ^{
      @autoreleasepool {
        os_unfair_lock_lock(&job->_lock);
        const BOOL wanted = job->_asked == asked;
        os_unfair_lock_unlock(&job->_lock);
        if (!wanted) {
          return;
        }
        uint8_t *pixels = NULL;
        int32_t wh[4] = {0, 0, 0, 0};
        const int32_t state = nb_image_decode_frame(job, frame, max_side, &pixels, wh);
        os_unfair_lock_lock(&job->_lock);
        if (job->_asked == asked) {
          job->_state = state;
          job->_pixels = pixels;
          job->_width = wh[0];
          job->_height = wh[1];
          job->_fullWidth = wh[2];
          job->_fullHeight = wh[3];
          pixels = NULL;
        }
        os_unfair_lock_unlock(&job->_lock);
        free(pixels);
        dispatch_async(dispatch_get_main_queue(), ^{
          nb_apple_notify_surface_changed(weakApp);
        });
      }
    });
  }
}

int32_t nb_host_image_poll(int64_t app_handle, int32_t ticket, int32_t *out_wh4) {
  @autoreleasepool {
    NbImageJob *job = nb_image_job(app_handle, ticket);
    if (job == nil || out_wh4 == NULL) {
      return NB_IMAGE_CORRUPT;
    }
    os_unfair_lock_lock(&job->_lock);
    const int32_t state = job->_state;
    out_wh4[0] = job->_width;
    out_wh4[1] = job->_height;
    out_wh4[2] = job->_fullWidth;
    out_wh4[3] = job->_fullHeight;
    os_unfair_lock_unlock(&job->_lock);
    return state;
  }
}

int32_t nb_host_image_read(int64_t app_handle, int32_t ticket, uint8_t *out, int32_t len) {
  @autoreleasepool {
    NbImageJob *job = nb_image_job(app_handle, ticket);
    if (job == nil || out == NULL) {
      return 0;
    }
    int32_t copied = 0;
    os_unfair_lock_lock(&job->_lock);
    if (job->_state == NB_IMAGE_READY &&
        (int64_t)job->_width * (int64_t)job->_height * 4 == (int64_t)len) {
      memcpy(out, job->_pixels, (size_t)len);
      copied = 1;
    }
    os_unfair_lock_unlock(&job->_lock);
    return copied;
  }
}

int32_t nb_host_image_place(int64_t app_handle, int32_t ticket, uint32_t surface_id,
                            uint32_t surface_gen) {
  @autoreleasepool {
    NbImageJob *job = nb_image_job(app_handle, ticket);
    if (job == nil) {
      return 0;
    }
    os_unfair_lock_lock(&job->_lock);
    const BOOL ready = job->_state == NB_IMAGE_READY;
    const uint8_t *pixels = job->_pixels;
    const int32_t w = job->_width;
    const int32_t h = job->_height;
    os_unfair_lock_unlock(&job->_lock);
    // Nothing on the queue writes the pixels of a finished job, and only this thread starts
    // another or closes it. A surface of another size is refused by the upload.
    int32_t size[2] = {0, 0};
    if (!ready || nb_host_surface_size_px(app_handle, surface_id, surface_gen, size) != 1 ||
        size[0] != w || size[1] != h) {
      return 0;
    }
    return nb_host_surface_upload_pixels(app_handle, surface_id, surface_gen, pixels, w * h * 4, 0,
                                         w * 4, 0, 0, w, h);
  }
}

void nb_host_image_close(int64_t app_handle, int32_t ticket) {
  @autoreleasepool {
    NbImageJob *job = nb_image_job(app_handle, ticket);
    if (job == nil) {
      return;
    }
    os_unfair_lock_lock(&job->_lock);
    job->_asked += 1ULL;
    os_unfair_lock_unlock(&job->_lock);
    [nb_image_app(app_handle).imageStore.jobs removeObjectForKey:@(ticket)];
  }
}

int32_t nb_host_image_open_count(int64_t app_handle) {
  return (int32_t)nb_image_app(app_handle).imageStore.jobs.count;
}

int32_t nb_host_image_shrink(const uint8_t *bytes, int32_t len, int32_t max_side, int32_t quality,
                             int64_t max_pixels, uint8_t **out, int32_t *out_info3) {
  @autoreleasepool {
    NbImageJob *job = [[NbImageJob alloc] init];
    job.file = [NSData dataWithBytesNoCopy:(void *)(uintptr_t)bytes
                                    length:(NSUInteger)len
                              freeWhenDone:NO];
    job->_source = CGImageSourceCreateWithData((__bridge CFDataRef)job.file, NULL);
    if (job->_source == NULL || CGImageSourceGetType(job->_source) == NULL) {
      return NB_IMAGE_UNSUPPORTED;
    }
    const int32_t frame = (int32_t)CGImageSourceGetPrimaryImageIndex(job->_source);
    int32_t wh[4] = {0, 0, 0, 0};
    nb_image_full_size(job->_source, frame, wh);
    if (wh[0] <= 0) {
      return NB_IMAGE_CORRUPT;
    }
    if ((int64_t)wh[0] * wh[1] > max_pixels) {
      memcpy(out_info3 + 1, wh, 2 * sizeof(int32_t));
      return NB_IMAGE_TOO_LARGE;
    }
    uint8_t *pixels = NULL;
    const int32_t state =
        nb_image_decode_frame(job, frame, MIN(max_side, MAX(wh[0], wh[1])), &pixels, wh);
    if (state != NB_IMAGE_READY) {
      return state;
    }
    const size_t w = (size_t)wh[0], h = (size_t)wh[1];
    if (quality > 0) {
      nb_pixels_on_white(pixels, w * h);
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef draw = CGBitmapContextCreate(
        pixels, w, h, 8, w * 4U, space,
        (uint32_t)(quality > 0 ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst) |
            (uint32_t)kCGBitmapByteOrder32Little);
    CGImageRef image = draw == NULL ? NULL : CGBitmapContextCreateImage(draw);
    NSMutableData *file = [NSMutableData data];
    CGImageDestinationRef to = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)file, quality > 0 ? CFSTR("public.jpeg") : CFSTR("public.png"), 1,
        NULL);
    int32_t result = NB_IMAGE_OUT_OF_MEMORY;
    if (image != NULL && to != NULL) {
      NSDictionary *options = @{
        (__bridge NSString *)kCGImageDestinationLossyCompressionQuality : @(quality / 100.0)
      };
      CGImageDestinationAddImage(to, image, (__bridge CFDictionaryRef)options);
      if (CGImageDestinationFinalize(to) && file.length <= INT32_MAX &&
          (*out = malloc(file.length)) != NULL) {
        memcpy(*out, file.bytes, file.length);
        out_info3[0] = (int32_t)file.length;
        result = NB_IMAGE_READY;
      }
    }
    if (to != NULL) {
      CFRelease(to);
    }
    CGImageRelease(image);
    CGContextRelease(draw);
    CGColorSpaceRelease(space);
    free(pixels);
    return result;
  }
}

void nb_host_image_shrink_free(uint8_t *out) { free(out); }
