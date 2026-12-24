// Programs an app writes with `@effect.Effect`, drawn into its offscreen surfaces.
//
// Every entry point runs on the main thread. An effect never touches the app context from Metal's
// compiler threads: it hops to the main thread to wake the loop.
#import <Metal/Metal.h>
#import "nb_apple_internal.h"
#import "nb_host_apple.h"

// The text between these two is `Effect::source`, whose `i` is the block of `Effect::block`.
static NSString *const kNbEffectHead = @R"(
#include <metal_stdlib>
using namespace metal;
#define SHADE_INPUTS constant float4 *i,
)";

// A surface holds straight sRGB, and its texture encodes what is written.
static NSString *const kNbEffectTail = @R"(
vertex float4 nb_effect_vertex(uint id [[vertex_id]]) {
  return float4(id == 1 ? 3.0f : -1.0f, id == 2 ? -3.0f : 1.0f, 0.0f, 1.0f);
}
fragment float4 nb_effect_fragment(float4 at [[position]], constant float4 *i [[buffer(0)]]) {
  float4 c = clamp(shade(i, at.x / i[0].x, at.y / i[0].y), 0.0f, 1.0f);
  return float4(select(pow((c.rgb + 0.055f) / 1.055f, 2.4f), c.rgb / 12.92f, c.rgb <= 0.04045f), c.a);
}
)";

static NSString *const kPictureHead = @R"(
#include <metal_stdlib>
using namespace metal;
#define SHADE_INPUTS constant float4 *i,texture2d<float,access::read> tex0,texture2d<float,access::read> tex1,texture2d<float,access::read> tex2,texture2d<float,access::read> tex3,
#define PICTURE_INPUTS constant float4 *i,texture2d<float,access::read> image,
#define IMAGE_ARG(t) i,t,
#define READ_IMAGE(p) encoded(image.read(uint2(p)))
)";
static NSString *const kPictureTail = @R"(
vertex float4 nb_effect_vertex(uint id [[vertex_id]]) {
  return float4(id==1?3.0f:-1.0f,id==2?-3.0f:1.0f,0.0f,1.0f);
}
fragment float4 nb_effect_fragment(float4 at [[position]],constant float4 *i [[buffer(0)]],
  texture2d<float,access::read> a [[texture(0)]],texture2d<float,access::read> b [[texture(1)]],
  texture2d<float,access::read> c [[texture(2)]],texture2d<float,access::read> d [[texture(3)]]) {
  float2 uv=(at.xy-i[16].xy)/i[16].zw;
  return linearColor(shade(i,a,b,c,d,uv.x,uv.y));
}
)";

@interface NbEffect : NSObject
// Atomic: `settle` writes them from a compiler thread, `state` last.
@property(atomic, assign) int32_t state;  // 0 compiling, 1 ready, -1 refused
@property(atomic, strong) id<MTLRenderPipelineState> pipeline;
@property(atomic, copy) NSString *reason;
@property(atomic, strong) MTLRenderPipelineDescriptor *picture;
@property(nonatomic, strong) id<MTLRenderPipelineState> wide;
@end

@implementation NbEffect
- (void)settle:(id<MTLRenderPipelineState>)pipeline error:(NSError *)error app:(NbAppContext *__weak)app {
  self.pipeline = pipeline;
  self.reason = error.localizedDescription;
  self.state = pipeline != nil ? 1 : -1;
  dispatch_async(dispatch_get_main_queue(), ^{
    nb_apple_notify_surface_changed(app);
  });
}
@end

static NbAppContext *nb_effect_app(int64_t app_handle) {
  return app_handle == 0 ? nil : (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
}

uint32_t nb_host_effect_open(int64_t app_handle, const uint8_t *source, int32_t len) {
  @autoreleasepool {
    NbAppContext *app = nb_effect_app(app_handle);
    id<MTLDevice> device = app.device;
    NSString *text = source == NULL || len <= 0 ? nil
        : [[NSString alloc] initWithBytes:source length:(NSUInteger)len encoding:NSUTF8StringEncoding];
    if (device == nil || text == nil) {
      return 0U;
    }
    if (app.effects == nil) {
      app.effects = [NSMutableDictionary dictionary];
    }
    NbEffect *effect = [[NbEffect alloc] init];
    const uint32_t number = ++app.lastEffectId;
    app.effects[@(number)] = effect;

    MTLCompileOptions *options = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    options.fastMathEnabled = NO;
#pragma clang diagnostic pop
    __weak NbAppContext *weakApp = app;
    BOOL picture=[text hasPrefix:@"//nb-picture"];
    [device newLibraryWithSource:[NSString stringWithFormat:@"%@%@%@", picture?kPictureHead:kNbEffectHead, text, picture?kPictureTail:kNbEffectTail]
                         options:options
               completionHandler:^(id<MTLLibrary> library, NSError *error) {
                 if (library == nil) {
                   [effect settle:nil error:error app:weakApp];
                   return;
                 }
                 MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
                 desc.vertexFunction = [library newFunctionWithName:@"nb_effect_vertex"];
                 desc.fragmentFunction = [library newFunctionWithName:@"nb_effect_fragment"];
                 desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
                 if (picture) effect.picture=desc;
                 [device newRenderPipelineStateWithDescriptor:desc
                                            completionHandler:^(id<MTLRenderPipelineState> pipeline,
                                                                NSError *failure) {
                                              [effect settle:pipeline error:failure app:weakApp];
                                            }];
               }];
    return number;
  }
}

int32_t nb_host_effect_state(int64_t app_handle, uint32_t number, uint8_t *reason, int32_t cap) {
  @autoreleasepool {
    NbEffect *effect = nb_effect_app(app_handle).effects[@(number)];
    const int32_t state = effect == nil ? -1 : effect.state;
    if (state >= 0 || reason == NULL) {
      return state;
    }
    NSUInteger bytes = 0;
    [effect.reason getBytes:reason
                  maxLength:(NSUInteger)MAX(cap, 0)
                 usedLength:&bytes
                   encoding:NSUTF8StringEncoding
                    options:0
                      range:NSMakeRange(0, effect.reason.length)
             remainingRange:NULL];
    return -1 - (int32_t)bytes;
  }
}

void nb_host_effect_close(int64_t app_handle, uint32_t number) {
  @autoreleasepool {
    [nb_effect_app(app_handle).effects removeObjectForKey:@(number)];
  }
}

int32_t nb_host_effect_draw(int64_t app_handle, uint32_t number, uint32_t surface_id,
                            uint32_t surface_gen, const float *block, int32_t floats) {
  @autoreleasepool {
    NbEffect *effect = nb_effect_app(app_handle).effects[@(number)];
    id<MTLRenderPipelineState> pipeline = effect.pipeline;
    if (effect.picture || pipeline == nil || block == NULL || floats < 4 || floats > 64) {
      return 0;
    }
    return nb_apple_write_gpu(
        app_handle, surface_id, surface_gen, NB_SURFACE_STORAGE_PRIVATE,
        ^BOOL(id<MTLCommandBuffer> commands, id<MTLTexture> texture) {
          MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
          pass.colorAttachments[0].texture = texture;
          pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
          pass.colorAttachments[0].storeAction = MTLStoreActionStore;
          id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
          if (encoder == nil) {
            return NO;
          }
          [encoder setRenderPipelineState:pipeline];
          [encoder setFragmentBytes:block length:(NSUInteger)floats * sizeof(float) atIndex:0];
          [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
          [encoder endEncoding];
          return YES;
        });
  }
}

id<MTLRenderPipelineState> nb_picture_pipeline(NbAppContext *app,uint32_t number,MTLPixelFormat fmt) {
  NbEffect *effect=app.effects[@(number)];
  if (!effect.picture || effect.state!=1) return nil;
  if (effect.picture.colorAttachments[0].pixelFormat==fmt) return effect.pipeline;
  if (fmt!=MTLPixelFormatRGBA16Float) return nil;
  if (!effect.wide) {
    MTLRenderPipelineDescriptor *d=[effect.picture copy];
    d.colorAttachments[0].pixelFormat=fmt;
    effect.wide=[app.device newRenderPipelineStateWithDescriptor:d error:nil];
  }
  return effect.wide;
}
