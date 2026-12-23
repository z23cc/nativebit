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

// The upright frame no wider or higher than `max_side`, as premultiplied sRGB BGRA8 rows of
// `width * 4` bytes. Answers a poll code; the caller frees `*out`.
static int32_t nb_image_decode_frame(NbImageJob *job, int32_t frame, int32_t max_side,
                                     uint8_t **out, int32_t *out_w, int32_t *out_h) {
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
    uint8_t *pixels = calloc(h, w * 4U);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef draw =
        pixels == NULL
            ? NULL
            : CGBitmapContextCreate(pixels, w, h, 8, w * 4U, space,
                                    (uint32_t)kCGImageAlphaPremultipliedFirst |
                                        (uint32_t)kCGBitmapByteOrder32Little);
    if (draw != NULL) {
      CGContextSetBlendMode(draw, kCGBlendModeCopy);
      CGContextDrawImage(draw, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), image);
      CGContextRelease(draw);
      *out = pixels;
      *out_w = (int32_t)w;
      *out_h = (int32_t)h;
      state = NB_IMAGE_READY;
    } else {
      free(pixels);
    }
    CGColorSpaceRelease(space);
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
        int32_t w = 0;
        int32_t h = 0;
        const int32_t state = nb_image_decode_frame(job, frame, max_side, &pixels, &w, &h);
        os_unfair_lock_lock(&job->_lock);
        if (job->_asked == asked) {
          job->_state = state;
          job->_pixels = pixels;
          job->_width = w;
          job->_height = h;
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

int32_t nb_host_image_poll(int64_t app_handle, int32_t ticket, int32_t *out_wh2) {
  @autoreleasepool {
    NbImageJob *job = nb_image_job(app_handle, ticket);
    if (job == nil || out_wh2 == NULL) {
      return NB_IMAGE_CORRUPT;
    }
    os_unfair_lock_lock(&job->_lock);
    const int32_t state = job->_state;
    out_wh2[0] = job->_width;
    out_wh2[1] = job->_height;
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
