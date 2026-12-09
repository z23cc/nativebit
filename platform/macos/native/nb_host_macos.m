#import "nb_host.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#if !__has_feature(objc_arc)
#error "nb_host_macos.m MUST be compiled with -fobjc-arc (see docs/architecture.md)"
#endif

@interface NbAppContext : NSObject
@property(nonatomic, strong, readonly) id<MTLDevice> device;
@property(nonatomic, strong, readonly) id<MTLCommandQueue> commandQueue;
@end

@implementation NbAppContext
- (instancetype)init {
  self = [super init];
  if (self) {
    _device = MTLCreateSystemDefaultDevice();
    if (_device != nil) {
      _commandQueue = [_device newCommandQueue];
    }
  }
  return self;
}
@end

int32_t nb_host_arc(void) {
  return 1;
}

int64_t nb_host_app_create(void) {
  @autoreleasepool {
    NbAppContext *ctx = [[NbAppContext alloc] init];
    if (ctx == nil) {
      return 0;
    }
    return (int64_t)(uintptr_t)CFBridgingRetain(ctx);
  }
}

void nb_host_app_destroy(int64_t app_handle) {
  if (app_handle == 0) {
    return;
  }
  @autoreleasepool {
    CFTypeRef ref = (CFTypeRef)(uintptr_t)app_handle;
    CFRelease(ref);
  }
}

int32_t nb_host_app_metal_available(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    return (ctx.device != nil && ctx.commandQueue != nil) ? 1 : 0;
  }
}

int32_t nb_host_app_gpu_is_uma(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (ctx.device == nil) {
      return 0;
    }
    return ctx.device.hasUnifiedMemory ? 1 : 0;
  }
}
