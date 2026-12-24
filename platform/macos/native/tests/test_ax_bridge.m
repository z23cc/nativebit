// Standalone macOS NSAccessibility & NBAX v1..v6 bridge regression suite.
// Compiled with `-fobjc-arc -Wall -Wextra -Werror -O2` and executed in CI.

#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "platform/macos/native/nb_host.h"
#include "platform/macos/native/nb_window_macos.m"
#include "platform/common/nb_ax_test_packet.h"

static NSMutableData *nb_test_build_nbax_version(
    uint16_t version,
    uint32_t frame_id,
    int32_t focused_idx,
    uint32_t rev_flags,
    const NbAxNodeRecord *recs,
    uint32_t node_count,
    NSData *pool) {
  uint32_t str_pool_off = NB_AX_HEADER_BYTES + node_count * NB_AX_RECORD_BYTES;
  for (uint32_t i = 0; i < node_count; ++i) str_pool_off += nb_ax_extension_size(recs[i].role);
  uint32_t pool_len = (pool != nil) ? (uint32_t)pool.length : 0U;
  NbAxHeader hdr;
  memset(&hdr, 0, sizeof(hdr));
  hdr.magic = NB_AX_MAGIC;
  hdr.version = version;
  hdr.hdr_bytes = NB_AX_HEADER_BYTES;
  hdr.frame_id = frame_id;
  hdr.focused_idx = focused_idx;
  hdr.node_count = node_count;
  hdr.str_pool_off = str_pool_off;
  hdr.total_bytes = str_pool_off + pool_len;
  hdr.rev_flags = rev_flags;

  NSMutableData *out = [NSMutableData dataWithCapacity:hdr.total_bytes];
  [out appendBytes:&hdr length:sizeof(hdr)];
  if (node_count > 0U && recs != NULL) {
    [out appendBytes:recs length:(size_t)node_count * sizeof(NbAxNodeRecord)];
  }
  out.length = str_pool_off;
  if (pool_len > 0U) {
    [out appendData:pool];
  }
  return out;
}

static NSMutableData *nb_test_build_nbax(
    uint32_t frame_id,
    int32_t focused_idx,
    uint32_t rev_flags,
    const NbAxNodeRecord *recs,
    uint32_t node_count,
    NSData *pool) {
  return nb_test_build_nbax_version(NB_AX_VERSION_V7, frame_id, focused_idx, rev_flags, recs, node_count, pool);
}

static uint32_t nb_test_pool_append_str(NSMutableData *pool, NSString *s, uint32_t *out_cu) {
  uint32_t off = (uint32_t)pool.length;
  NSData *d = [s dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
  if (d != nil && d.length > 0U) {
    [pool appendData:d];
    *out_cu = (uint32_t)(d.length / 2U);
  } else {
    *out_cu = 0U;
  }
  return off;
}

static NbAxNodeRecord nb_test_make_rec(
    uint64_t pk,
    int32_t parent_idx,
    uint32_t role,
    float x,
    float y,
    float w,
    float h,
    uint32_t flags) {
  NbAxNodeRecord r;
  memset(&r, 0, sizeof(r));
  r.packed_id = pk;
  r.parent_idx = parent_idx;
  r.role = role;
  r.x = x;
  r.y = y;
  r.w = w;
  r.h = h;
  r.flags = flags;
  r.row_index = (role == 7 || role == 9 || role == 16 || role == 20) ? 0 : -1;
  r.row_count = 0;
  return r;
}

static int32_t nb_test_publish_nbax_v3(
    int64_t winH, uint32_t serial, const NbAxNodeRecord *recs, uint32_t count, NSData *pool) {
  NSData *pkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, serial, -1, serial, recs, count, pool);
  return nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt.bytes, (int32_t)pkt.length);
}

static void nb_test_assert_v3_selectors(NbAxElement *el, uint32_t role, BOOL canRequestExpanded) {
  assert([el isAccessibilitySelectorAllowed:@selector(isAccessibilityExpanded)] == (role == NB_AX_ROLE_COMBO_BOX));
  assert([el isAccessibilitySelectorAllowed:@selector(setAccessibilityExpanded:)] == canRequestExpanded);
  assert([el isAccessibilitySelectorAllowed:@selector(accessibilityPerformShowMenu)] == canRequestExpanded);
  assert([el isAccessibilitySelectorAllowed:@selector(isAccessibilitySelected)] == (role == NB_AX_ROLE_LIST_OPTION));
  assert([el isAccessibilitySelectorAllowed:@selector(accessibilitySelectedChildren)] == (role == NB_AX_ROLE_LIST_BOX));
  assert([el isAccessibilitySelectorAllowed:@selector(accessibilityTabs)] == (role == NB_AX_ROLE_TAB_LIST));
  assert([el isAccessibilitySelectorAllowed:@selector(accessibilityContents)] == (role == NB_AX_ROLE_TAB_LIST));
  assert([el isAccessibilitySelectorAllowed:@selector(accessibilityLinkedUIElements)] ==
         (role == NB_AX_ROLE_TAB || role == NB_AX_ROLE_COMBO_BOX));
  assert([el isAccessibilitySelectorAllowed:@selector(accessibilityTitleUIElement)] == (role == NB_AX_ROLE_TAB_PANEL));
}

static void nb_test_expect_ax_notifications(NbWindowContext *ctx, int32_t posted, NSArray *expected) {
  assert(g_nb_test_ax_notifications_posted == posted);
  assert(ctx.axPendingNotifications.count == expected.count);
  for (NSArray *pair in expected) {
    assert([ctx.axPendingNotifications containsObject:pair]);
  }
  ctx.inLiveResize = NO;
  nb_ax_flush_deferred_notifications(ctx);
  assert(g_nb_test_ax_notifications_posted == posted + (int32_t)expected.count);
  assert(ctx.axPendingNotifications.count == 0U);
}

static void nb_test_expect_ax_action_text(
    int64_t appH, uint32_t kind, uint64_t packedId, uint32_t rev, NSString *text) {
  NbDispatchEntry entries[2];
  assert(nb_host_peek_dispatch(appH, 0, entries, 2) == 1);
  NbDispatchEntry entry = entries[0];
  assert(entry.channel == NB_DISPATCH_CHAN_AX_ACTION);
  uint32_t meta[3];
  uint64_t receivedId;
  uint8_t utf8[16];
  int32_t utf8Len;
  assert(nb_host_take_ax_action(appH, entry.payload_handle, meta, &receivedId, utf8, sizeof(utf8), &utf8Len) == 1);
  assert(meta[0] == kind && receivedId == packedId && meta[2] == rev);
  assert(utf8Len == (int32_t)text.length && memcmp(utf8, text.UTF8String, (size_t)utf8Len) == 0);
  nb_host_consume_dispatch_entry(appH, NB_DISPATCH_CHAN_AX_ACTION, entry.payload_handle);
  nb_host_ack_barrier(appH, entry.barrier_serial);
}

static void nb_test_expect_ax_action(int64_t appH, uint32_t kind, uint64_t packedId) {
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
  NbWindowContext *ctx = app.windows[@(1U)];
  nb_test_expect_ax_action_text(appH, kind, packedId, ctx.axSnapshotRev, @"");
}

static void nb_test_publish_and_expect_notifications(
    int64_t winH, uint16_t version, uint32_t serial, const NbAxNodeRecord *recs,
    uint32_t count, NSData *pool, int32_t delta) {
  int32_t posted = g_nb_test_ax_notifications_posted;
  NSData *pkt = nb_test_build_nbax_version(version, serial, -1, serial, recs, count, pool);
  assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt.bytes, (int32_t)pkt.length) == 1);
  assert(g_nb_test_ax_notifications_posted == posted + delta);
}

// Publishes during a live resize, with `focused` holding the focus, and expects `pending` to wait.
static void nb_test_publish_v6_in_resize(
    int64_t winH, NbWindowContext *ctx, uint32_t serial, int32_t focused,
    const NbAxNodeRecord *recs, uint32_t count, NSData *pool, NSArray *pending) {
  NSMutableData *records = [NSMutableData dataWithBytes:recs length:count * sizeof(NbAxNodeRecord)];
  if (focused >= 0) {
    ((NbAxNodeRecord *)records.mutableBytes)[focused].flags |= NB_AX_NODE_FLAG_FOCUSED;
  }
  int32_t posted = g_nb_test_ax_notifications_posted;
  ctx.inLiveResize = YES;
  NSData *pkt = nb_test_build_nbax_version(
      NB_AX_VERSION_V7, serial, focused, serial, records.bytes, count, pool);
  assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt.bytes, (int32_t)pkt.length) == 1);
  assert(g_nb_test_ax_notifications_posted == posted);
  assert([ctx.axPendingNotifications ?: @[] isEqualToArray:pending]);
}

static void nb_test_expect_rejected_snapshot(int64_t winH, NbWindowContext *ctx, NSData *pkt) {
  uint32_t rev = ctx.axSnapshotRev;
  NSArray *roots = ctx.axRootElements;
  NSDictionary *values = ctx.axCommittedValues;
  uint32_t announced = ctx.axLastAnnouncement;

  int32_t posted = g_nb_test_ax_notifications_posted;
  NSDictionary *lastAnnouncement = g_nb_test_last_ax_announcement;
  assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt.bytes, (int32_t)pkt.length) == 0);
  assert(ctx.axSnapshotRev == rev && ctx.axRootElements == roots && ctx.axCommittedValues == values);
  assert(ctx.axLastAnnouncement == announced);
  assert(g_nb_test_ax_notifications_posted == posted && g_nb_test_last_ax_announcement == lastAnnouncement);
  assert(ctx.axPendingNotifications.count == 0U);
}

static NSDictionary *nb_test_announcement_info(NSString *text) {
  return @{NSAccessibilityAnnouncementKey: text, NSAccessibilityPriorityKey: @50};
}

static void nb_test_expect_overlay_attributes(
    NbAxElement *el, NSString *label, NSAccessibilitySubrole subrole, NSString *description) {
  assert([[el accessibilityLabel] isEqualToString:label]);
  assert([[el accessibilityRole] isEqualToString:NSAccessibilityGroupRole]);
  assert([[el accessibilitySubrole] isEqualToString:subrole]);
  assert([[el accessibilityRoleDescription] isEqualToString:description]);
}

static BOOL nb_test_super_allows_help(NbAxElement *el) {
  struct objc_super fromElement = {el, [NSAccessibilityElement class]};
  return ((BOOL (*)(struct objc_super *, SEL, SEL))objc_msgSendSuper)(
      &fromElement, @selector(isAccessibilitySelectorAllowed:), @selector(accessibilityHelp));
}

@interface TestScreen : NSObject
@end
@implementation TestScreen
- (NSPoint)convertPointFromScreen:(NSPoint)p { return NSMakePoint(p.x+300,200-p.y); }
- (NSRect)convertRectToScreen:(NSRect)r { return NSMakeRect(r.origin.x-300,200-NSMaxY(r),r.size.width,r.size.height); }
- (NSPoint)convertPoint:(NSPoint)p fromView:(NSView *)v { (void)v; return p; }
- (NSRect)convertRect:(NSRect)r toView:(NSView *)v { (void)v; return r; }
@end

static void test_ranges(int64_t appH, NbAppContext *app) {
  NbWindowContext *ctx = [NbWindowContext new];
  ctx.windowInitialized = YES;
  ctx.app = app;
  ctx.windowId = 1;
  ctx.nsWindow = (id)[TestScreen new];
  ctx.metalView = (id)[TestScreen new];
  app.windows[@1] = ctx;
  int64_t h = (int64_t)(uintptr_t)(__bridge void *)ctx;
  const uint16_t text[] = {'e',0x301,'x','\n'};
  const uint8_t marks[] = {7,0,3,1,7};
  const int32_t lines[] = {0,2};
  const NbTextBox boxes[] = {{0,2,5,10,8,16,5},{2,2,13,10,1,16,13},{2,3,5,26,10,16,15},{3,4,15,26,1,16,15}};
  NbAxNodeRecord recs[] = {
    nb_test_make_rec(41,-1,4,0,0,100,100,1 | (3<<4)),
    nb_test_make_rec(42,-1,3,0,0,100,100,1)
  };
  recs[0].value_total_cu = 4;
  recs[0].sel_len = 2;
  assert(!nb_host_window_ax_text_v1(h,1,41,text,4,0,0,marks,lines,2,NULL,0,0,0,4));
  assert(!ctx.axTextStage);
  nb_ax_mark_queried(ctx);
  for (int i=1;i<=2;i++) {
    assert(nb_host_window_ax_text_v1(h,i,41,text,4,i==1?2:0,i==1,marks,lines,2,(const int32_t *)boxes,28,0,0,i==1?4:0));
    assert(nb_host_window_ax_text_v1(h,i,42,NULL,0,-1,0,NULL,NULL,0,NULL,0,0,0,0));
    recs[0].flags |= NB_AX_NODE_PLACEHOLDER;
    NSMutableData *pkt = nb_test_build_nbax_version(NB_AX_VERSION_V7,i,-1,i,recs,2,nil);
    {
      uint32_t offset = (uint32_t)pkt.length;
      uint32_t hint[] = {0,4};
      [pkt appendBytes:hint length:8];
      [pkt appendData:[@"Hint" dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
      NbAxHeader *header = pkt.mutableBytes;
      header->str_pool_off += 8;
      header->total_bytes = (uint32_t)pkt.length;
      uint32_t *off = (uint32_t *)((uint8_t *)pkt.mutableBytes+offset);
      *off = UINT32_MAX-1;
      assert(!nb_host_window_publish_ax_snapshot(h,pkt.bytes,(int32_t)pkt.length));
      *off = 0;
    }
    NSData *secret = [@"hidden😀" dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
    assert([pkt rangeOfData:secret options:0 range:NSMakeRange(0,pkt.length)].location==NSNotFound);
    int posted = g_nb_test_ax_notifications_posted;
    assert(!nb_host_window_publish_ax_snapshot(h,pkt.bytes,(int32_t)pkt.length-1));
    assert(ctx.axSnapshotRev == (uint32_t)i-1);
    assert(nb_host_window_publish_ax_snapshot(h,pkt.bytes,(int32_t)pkt.length));
    if (i==2) assert(g_nb_test_ax_notifications_posted == posted+1);
    NbAxElement *field = ctx.axElementsById[@41];
    assert([field.accessibilityPlaceholderValue isEqual:@"Hint"]);
    assert(field.accessibilityInsertionPointLineNumber == 0);
    NSRect caret = [field accessibilityFrameForRange:NSMakeRange(2,0)];
    assert(caret.origin.x == (i==1 ? -287 : -285));
    recs[0].flags = 1 | (2<<4);
  }
  NbAxElement *el = ctx.axElementsById[@41], *secure = ctx.axElementsById[@42];
  assert([secure.accessibilitySubrole isEqualToString:NSAccessibilitySecureTextFieldSubrole]);
  assert(!secure.accessibilityValue && !secure.accessibilitySelectedText && !secure.accessibilityNumberOfCharacters);
  assert(![secure accessibilityStringForRange:NSMakeRange(0,100)].length);
  assert(![secure accessibilityAttributedStringForRange:NSMakeRange(0,100)]);
  assert(NSEqualRanges([el accessibilityRangeForIndex:1],NSMakeRange(0,2)));
  assert(el.accessibilityInsertionPointLineNumber == 0);
  assert([el accessibilityLineForIndex:2]==1 && [el accessibilityLineForIndex:4]==2);
  assert([el accessibilityLineForIndex:-1]==NSNotFound);
  assert(NSEqualRanges([el accessibilityRangeForLine:2],NSMakeRange(4,0)));
  assert(NSEqualRanges(el.accessibilityVisibleCharacterRange,NSMakeRange(0,4)));
  assert(!NSIsEmptyRect([el accessibilityFrameForRange:NSMakeRange(3,1)]));
  assert([el.accessibilitySelectedText isEqualToString:@"e\u0301"]);
  assert([[el accessibilityAttributedStringForRange:NSMakeRange(2,2)].string isEqualToString:@"x\n"]);
  NSRect frame = [el accessibilityFrameForRange:NSMakeRange(2,1)];
  assert(NSEqualRects(frame,NSMakeRect(-295,158,10,16)));
  assert(NSEqualRanges([el accessibilityRangeForPosition:NSMakePoint(-290,160)],NSMakeRange(2,1)));
  [el setAccessibilitySelectedTextRange:NSMakeRange(1,1)];
  [el setAccessibilitySelectedTextRange:NSMakeRange(0,2)];
  nb_test_expect_ax_action_text(appH,9,41,2,@"00000000000002");
  [el setAccessibilityVisibleCharacterRange:NSMakeRange(2,1)];
  nb_test_expect_ax_action_text(appH,10,41,2,@"00000020000003");
  el.axFlags = 0;
  [el setAccessibilitySelectedTextRange:NSMakeRange(0,2)];
  assert(app.axActions.count==0);
  // Native part of the same 100k-line case as the Signal benchmark.
  const int32_t length = 500000;
  uint16_t *large = calloc(length,sizeof(uint16_t));
  uint8_t *bits = calloc(length+1,1);
  int32_t *starts = calloc(length/5,sizeof(int32_t));
  for (int32_t i=0;i<length;i++) {
    large[i] = i%5==4 ? '\n' : 'a';
    bits[i] = i%5==0 ? 7 : 1;
    if (i%5==0) starts[i/5] = i;
  }
  bits[length] = 7;
  recs[0].flags = 1 | (3<<4);
  recs[0].value_total_cu = length;
  uint64_t begin = 0;
  for (int rev=3;rev<=23;rev++) {
    large[length/2] = 'b'+rev%2;
    if (rev==4) begin = nb_host_now_ns();
    assert(nb_host_window_ax_text_v1(h,rev,41,large,length,2,0,bits,starts,length/5,NULL,0,
        rev==3 ? 0 : length/2,rev==3 ? 4 : 1,rev==3 ? length : 1));
    assert(nb_test_publish_nbax_v3(h,rev,recs,1,nil));
  }
  printf("Native AX publication 1 MB UTF-16 mean %.3f ms\n",(nb_host_now_ns()-begin)/2e7);
  assert([el accessibilityLineForIndex:length]==100000);
  assert([[el accessibilityStringForRange:NSMakeRange(length-5,5)] isEqualToString:@"aaaa\n"]);
  free(large);
  free(bits);
  free(starts);
  ctx.nsWindow = nil;
  ctx.metalView = nil;
  nb_ax_invalidate_window(ctx);
  assert([el accessibilityLineForIndex:0]==NSNotFound);
  [app.windows removeObjectForKey:@1];
}

@interface NbTestClip : NSObject
@property(nonatomic, strong) NSData *png;
@property(nonatomic, strong) NSData *tiff;
@property(nonatomic) NSInteger changeCount;
@property(nonatomic) NSInteger tiffReads;
@property(nonatomic) BOOL files;
@property(nonatomic, strong) NSArray *types;
@end

@implementation NbTestClip
- (NSData *)dataForType:(NSString *)type {
  if ([type isEqual:NSPasteboardTypePNG]) return self.png;
  assert([type isEqual:NSPasteboardTypeTIFF]);
  self.tiffReads++;
  return self.tiff;
}
- (NSArray *)readObjectsForClasses:(NSArray *)classes options:(NSDictionary *)options {
  assert([classes isEqual:@[NSURL.class]] && [options[NSPasteboardURLReadingFileURLsOnlyKey] boolValue]);
  if (!self.files) return @[];
  return @[[NSURL fileURLWithPath:@"/a" isDirectory:NO], [NSURL fileURLWithPath:@"/é" isDirectory:NO]];
}
@end

@interface NbTestSource : NbMetalView
@property(nonatomic, strong) NSArray<NSDraggingItem *> *sent;
@end

@implementation NbTestSource
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                              event:(NSEvent *)event source:(id<NSDraggingSource>)source {
  assert(event == self.dragEvent && source == self);
  self.sent = items;
  return (id)self;
}
@end

@interface NbIncoming : NSObject
@property(nonatomic) NSInteger draggingSequenceNumber;
@property(nonatomic, strong) NSPasteboard *draggingPasteboard;
@property(nonatomic) NSDragOperation draggingSourceOperationMask;
@property(nonatomic) NSPoint draggingLocation;
@end
@implementation NbIncoming
@end

@interface NbCountFiles : NSObject
@property(nonatomic) int reads;
@property(nonatomic) BOOL canChooseFiles,canChooseDirectories,allowsMultipleSelection;
@property(nonatomic,copy) NSString *selection;
@property(nonatomic,strong) NSArray *promises;
@end
@implementation NbCountFiles
- (NSArray *)readObjectsForClasses:(NSArray *)classes options:(NSDictionary *)opts {
  if (classes.firstObject == NSFilePromiseReceiver.class) return self.promises;
  assert(classes.count && opts.count);
  self.reads++;
  if (self.selection) return @[];
  return @[[NSURL fileURLWithPath:@"/tmp/row.txt" isDirectory:NO]];
}
- (NSArray *)types { return self.promises ? NSFilePromiseReceiver.readableDraggedTypes : @[NSPasteboardTypeString]; }
- (NSString *)stringForType:(NSString *)type { return [type isEqual:NSPasteboardTypeString] ? self.selection : nil; }
@end

@interface NbFakePromise : NSObject
@end
@implementation NbFakePromise
- (NSArray *)fileTypes { return @[@"public.data",@"public.text",@"public.data"]; }
- (void)receivePromisedFilesAtDestination:(NSURL *)dir options:(NSDictionary *)opts
    operationQueue:(NSOperationQueue *)queue reader:(void (^)(NSURL *,NSError *))read {
  assert(NSThread.isMainThread && queue && opts);
  [queue addOperationWithBlock:^{
    assert(!NSThread.isMainThread);
    NSURL *url=[dir URLByAppendingPathComponent:@"CON.txt"];
    assert([@"one" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    read(url,nil);
    read(nil,[NSError errorWithDomain:NSPOSIXErrorDomain code:ENOSPC userInfo:nil]);
    assert([@"two" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    read(url,nil);
  }];
}
@end
static int64_t ticket;
static int leaves,promiseLeaves;
static BOOL listening;
static int32_t test_hover(int64_t win,float x,float y,int64_t ptr,int32_t n) {
  assert(win);
  if (!n) { ++leaves; return 0; }
  if (n==-3) { ++promiseLeaves; return 0; }
  if (n==-1) return listening && x>10 && nb_promise(ptr,1,0,0,NULL,NULL)==3;
  if (n==-2) {
    ticket=ptr;
    return nb_promise(ptr,4,0,5,NULL,NULL)==3;
  }
  if (n == 10 && !memcmp((void *)ptr,"text/plain",10)) return 1;
  const char expected[] = "row.txt\0text/plain";
  assert(n == (int32_t)sizeof(expected)-1 && !memcmp((void *)ptr,expected,n));
  return x > 10 && y > 0;
}

static void test_alpha_output(void) {
  id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
  if (!dev) { puts("ALPHA_NO_DEVICE"); return; }
  id<MTLRenderPipelineState> pso = nb_metal_cover_pipeline(dev, YES);
  assert(pso);
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
      width:4 height:1 mipmapped:NO];
  d.storageMode = MTLStorageModeShared;
  d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
  id<MTLTexture> src = [dev newTextureWithDescriptor:d], dst = [dev newTextureWithDescriptor:d];
  uint32_t pixels[] = {0,0x80bcbcbc,0x80000000,0xffabcdef};
  MTLRegion row = MTLRegionMake2D(0,0,4,1);
  [src replaceRegion:row mipmapLevel:0 withBytes:pixels bytesPerRow:16];
  id<MTLCommandBuffer> cb = [[dev newCommandQueue] commandBuffer];
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = dst;
  pass.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
  [enc setRenderPipelineState:pso];
  NbMaterial m = {};
  [enc setFragmentBytes:&m length:sizeof(m) atIndex:0];
  [enc setFragmentTexture:src atIndex:0];
  [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [enc endEncoding];
  [cb commit];
  [cb waitUntilCompleted];
  [dst getBytes:pixels bytesPerRow:16 fromRegion:row mipmapLevel:0];
  assert(!pixels[0] && pixels[1] == 0x80808080 && pixels[2] == 0x80000000 && pixels[3] == 0xffabcdef);
  // A solid surface must cover the region exactly and leave the surrounding clear unchanged.
  uint32_t empty[] = {0,0,0,0};
  [src replaceRegion:row mipmapLevel:0 withBytes:empty bytesPerRow:16];
  m = (NbMaterial){.slots={[7]={.bounds={0,0,4,1},.clip={1,0,3,1},.surface=0xff2a170f,.tint=1}},.clear=0xfffcfaf8,.count=8};
  cb = [[dev newCommandQueue] commandBuffer];
  enc = [cb renderCommandEncoderWithDescriptor:pass];
  [enc setRenderPipelineState:pso];
  [enc setFragmentBytes:&m length:sizeof(m) atIndex:0];
  [enc setFragmentTexture:src atIndex:0];
  [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [enc endEncoding];
  [cb commit];
  [cb waitUntilCompleted];
  [dst getBytes:pixels bytesPerRow:16 fromRegion:row mipmapLevel:0];
  assert(pixels[0] == 0xfff8fafc && pixels[3] == pixels[0]);
  assert(pixels[1] == 0xff0f172a && pixels[2] == pixels[1]);
  puts("ALPHA_OK");
}

@interface NbTabs : NSObject
@property(nonatomic, getter=isVisible) BOOL visible;
@property(nonatomic) NSWindowTabbingMode tabbingMode;
@property(nonatomic,copy) NSString *tabbingIdentifier;
@property(nonatomic) int actions;
@end
@implementation NbTabs
- (void)mergeAllWindows:(id)sender { (void)sender; self.actions |= 1; }
- (void)moveTabToNewWindow:(id)sender { (void)sender; self.actions |= 2; }
- (void)selectNextTab:(id)sender { (void)sender; self.actions |= 4; }
- (void)selectPreviousTab:(id)sender { (void)sender; self.actions |= 8; }
@end

@interface NbPrivateBoard : NSObject
@property(nonatomic) NSInteger changeCount, reads;
@property(nonatomic,strong) NSPasteboardItem *item;
@end
@implementation NbPrivateBoard
- (NSInteger)clearContents { self.item=nil; self.changeCount++; return self.changeCount; }
- (BOOL)writeObjects:(NSArray *)items { self.item=items.firstObject; return YES; }
- (NSData *)dataForType:(NSString *)type { self.reads++; return [self.item dataForType:type]; }
@end

static void test_private(void) {
  NbPrivateBoard *pb=[NbPrivateBoard new];
  NbClipboard *c=[NbClipboard new];
  c.board=(id)pb;
  c.secret=-1;
  int64_t h=(int64_t)CFBridgingRetain(c);
  assert(nb_clip_watch(h,1));
  const uint8_t name[]="application/x-caret";
  const uint8_t payload[]={1,0,2,0};
  const uint16_t text[]={'x'};
  const uint8_t html[]="<b>x</b>";
  assert(nb_clip_offer(h,name,sizeof(name)-1,payload,4,text,1,html,8,0));
  [c tick];
  assert(!nb_clip_watch(h,2));
  assert([[pb.item stringForType:NSPasteboardTypeString] isEqual:@"x"]);
  assert([[pb.item dataForType:NSPasteboardTypeHTML] length]==8);
  uint8_t data[4]={};
  assert(nb_clip_read(h,name,sizeof(name)-1,data,4)==4 && !memcmp(data,payload,4));
  assert(nb_clip_offer(h,NULL,0,NULL,0,text,1,NULL,0,2000));
  assert([pb.item.types containsObject:@"org.nspasteboard.ConcealedType"]);
  pb.changeCount++;
  [c tick];
  assert(nb_clip_watch(h,2) && !nb_clip_watch(h,2) && pb.reads==1);
  [c expire];
  assert(pb.item);
  assert(nb_clip_offer(h,NULL,0,NULL,0,text,1,NULL,0,2000));
  [c.expiry fire];
  assert(!pb.item);
  nb_clip_close(h);
}

static void test_export(NbTestSource *view,NbWindowContext *ctx,int64_t app) {
  uint16_t name[]={'a','.','t','x','t'}, bad[]={'C','o','n','.','X'};
  assert(!nb_offer(app,2,1,bad,5,NULL,0,-1));
  NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  assert([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:nil]);
  NSString *path=[dir stringByAppendingPathComponent:@"data"];
  assert([@"abc" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
  uint16_t source[PATH_MAX];
  [path getCharacters:source range:NSMakeRange(0,path.length)];
  for (int mode=0;mode<5;mode++) {
    ctx.activePointerSeqs[@0]=@8;
    view.dragEvent=[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(72,4)
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1];
    int64_t key=nb_offer(app,2,1,name,5,NULL,0,3);
    assert(key && !nb_offer(key,0,0,NULL,0,NULL,0,0));
    NSFilePromiseProvider *provider=(id)view.sent.firstObject.item;
    id<NSFilePromiseProviderDelegate> writer=provider.delegate;
    assert([[writer filePromiseProvider:provider fileNameForType:provider.fileType] isEqual:@"a.txt"]);
    NSOperationQueue *q=[writer operationQueueForFilePromiseProvider:provider];
    NSURL *dest=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"export"]];
    __block int done=0;
    if (mode!=4) {
      [q addOperationWithBlock:^{
        [writer filePromiseProvider:provider writePromiseToURL:dest completionHandler:^(NSError *err) {
          assert(!NSThread.isMainThread && !done);
          done=err ? -1 : 1;
        }];
      }];
      [q waitUntilAllOperationsAreFinished];
    }
    assert(!done && !nb_offer(key,0,0,NULL,0,NULL,0,0));
    [view draggingSession:(id)view endedAtPoint:NSZeroPoint operation:mode==1 ? NSDragOperationNone : NSDragOperationCopy];
    int64_t status=nb_offer(key,0,0,NULL,0,NULL,0,0);
    assert(status==(mode==1 ? -2 : mode==4 ? 0 : 1));
    if (mode==0 || mode==2) {
      assert(nb_offer(key,1,0,source,mode ? 1 : (int)path.length,NULL,0,0)==1);
      [q waitUntilAllOperationsAreFinished];
      assert(nb_offer(key,0,0,NULL,0,NULL,0,0)==(mode ? -1 : 2));
    }
    nb_offer(key,-1,0,NULL,0,NULL,0,0);
    [q waitUntilAllOperationsAreFinished];
    assert(done==(mode==4 ? 0 : mode ? -1 : 1));
    if (!mode) {
      assert([[NSString stringWithContentsOfURL:dest encoding:NSUTF8StringEncoding error:nil] isEqual:@"abc"]);
      [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
    } else assert(![NSFileManager.defaultManager fileExistsAtPath:dest.path]);
  }
  assert([NSFileManager.defaultManager removeItemAtPath:dir error:nil]);
  puts("PROMISE_EXPORT_OK");
}

static void test_drag_data(void) {
  test_private();
  test_alpha_output();
  NbAppContext *app = [NbAppContext new];
  NbWindowContext *ctx = [NbWindowContext new];
  ctx.app = app;
  ctx.windowId = 1;
  int64_t h = (int64_t)(uintptr_t)(__bridge void *)ctx;
  NbTestSource *view = [[NbTestSource alloc] initWithFrame:NSMakeRect(0,0,100,100)];
  ctx.metalView = view;
  view.winCtx = ctx;
  NbIncoming *incoming = [NbIncoming new];
  NbTabs *tabs = [NbTabs new];
  ctx.nsWindow = (id)tabs;
  app.windows = [@{@1:ctx} mutableCopy];
  int64_t ah = (int64_t)(__bridge void *)app;
  double values[14] = {};
  uint16_t key[] = {'a'};
  assert(nb_host_window_op(ah,1,19,values,key,1));
  assert(tabs.tabbingMode == NSWindowTabbingModePreferred && [tabs.tabbingIdentifier isEqual:@"a"]);
  for (int act=1;act<=4;act++) {
    values[0] = act;
    assert(nb_host_window_op(ah,1,20,values,NULL,0));
  }
  assert(tabs.actions == 15);
  ctx.nsWindow = nil;
  NbCountFiles *files = [NbCountFiles new];
  incoming.draggingPasteboard = (id)files;
  incoming.draggingSourceOperationMask = NSDragOperationCopy;
  id<NSDraggingInfo> drag = (id)incoming;
  app.hostCommands = [NSMutableDictionary dictionary];
  app.dispatchLedger = [NSMutableData data];
  app.outstandingBarriers = [NSMutableDictionary dictionary];
  app.nextHostCmdHandle = 1;
  nb_host_file_hover(h, test_hover);
  assert(nb_host_window_set_file_drop(h,1));
  incoming.draggingLocation = NSMakePoint(2,50);
  assert([view draggingEntered:drag] == NSDragOperationNone);
  incoming.draggingLocation = NSMakePoint(30,50);
  for (int i = 0; i < 10; ++i) assert([view draggingUpdated:drag] == NSDragOperationCopy);
  assert(files.reads == 1);
  [view draggingExited:drag];
  incoming.draggingSequenceNumber++;
  assert(leaves == 1 && [view draggingEntered:drag] == NSDragOperationCopy);
  assert([view performDragOperation:drag]);
  assert([app.hostCommands[@1].strings isEqual:@[@"/tmp/row.txt"]]);
  files.selection = @"hello 世界";
  incoming.draggingSequenceNumber++;
  assert([view draggingEntered:drag] == NSDragOperationCopy);
  assert([view performDragOperation:drag]);
  assert([app.hostCommands[@2].strings isEqual:@[files.selection]] && app.hostCommands[@2].u32Arg0 == 1);
  incoming.draggingSequenceNumber++;
  files.selection=@"https://example.org";
  files.promises=@[[NbFakePromise new]];
  assert([view draggingEntered:drag]==NSDragOperationCopy && [view performDragOperation:drag]);
  assert([app.hostCommands[@3].strings isEqual:@[files.selection]] && !ticket);
  listening=YES;
  incoming.draggingSequenceNumber++;
  assert([view draggingEntered:drag]==NSDragOperationCopy);
  incoming.draggingLocation=NSMakePoint(3,50);
  assert([view draggingUpdated:drag]==NSDragOperationCopy && promiseLeaves==1);
  assert([view draggingUpdated:drag]==NSDragOperationCopy && promiseLeaves==1);
  [view draggingExited:drag];
  assert(leaves==2);
  incoming.draggingSequenceNumber++;
  assert([view draggingEntered:drag]==NSDragOperationCopy);
  incoming.draggingLocation=NSMakePoint(30,50);
  assert([view draggingUpdated:drag]==NSDragOperationCopy && leaves==3);
  [view draggingExited:drag];
  assert(promiseLeaves==2);
  incoming.draggingSequenceNumber++;
  assert([view draggingEntered:drag] == NSDragOperationCopy);
  assert(!ticket && [view performDragOperation:drag] && ticket);
  NbPromise *job=(__bridge NbPromise *)(void *)ticket;
  [job->queue waitUntilAllOperationsAreFinished];
  uint8_t bytes[32768];
  int len=nb_promise(ticket,5,0,0,bytes,NULL);
  assert(len>0);
  NSString *path=[[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
  assert([path.lastPathComponent isEqual:@"0-CON.txt"]);
  assert([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:@"one"]);
  assert(nb_promise(ticket,5,1,0,bytes,NULL)==-1 && nb_promise(ticket,5,2,0,bytes,NULL)==-2);
  nb_promise(ticket,6,0,0,NULL,NULL);
  [job->queue waitUntilAllOperationsAreFinished];
  assert(![NSFileManager.defaultManager fileExistsAtPath:job->root.path]);
  NbIdle clock={};
  for (unsigned i=1;i<=8;i++) assert(!nb_stalled(&clock,i*30000,i,0));
  assert(!nb_stalled(&clock,280000,8,1) && nb_stalled(&clock,340000,8,1));
  assert(nb_host_window_set_file_drop(h,0));
  assert(files.reads == 7);
  NSString *url = @"https://example.org";
  uint16_t chars[32] = {};
  [url getCharacters:chars range:NSMakeRange(0,url.length)];
  assert(nb_host_transfer(h,2,NULL,0,NULL,0,chars,(int)url.length) == -1);
  ctx.activePointerSeqs[@0] = @7;
  view.dragEvent = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(102,5)
      modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1];
  assert(nb_host_transfer(h,2,NULL,0,NULL,0,chars,(int)url.length) == 1);
  assert(ctx.activePointerSeqs.count == 0 && view.sent.count == 1);
  NSPasteboardItem *item = (id)view.sent[0].item;
  assert([[item stringForType:NSPasteboardTypeURL] isEqual:url]);
  assert([[item stringForType:NSPasteboardTypeString] isEqual:url]);
  assert(![view draggingSession:(id)view sourceOperationMaskForDraggingContext:NSDraggingContextWithinApplication]);
  assert([view draggingSession:(id)view sourceOperationMaskForDraggingContext:NSDraggingContextOutsideApplication] == NSDragOperationCopy);
  assert(nb_host_transfer(h,-1,NULL,0,NULL,0,NULL,0) == 0);
  for (NSNumber *op in @[@(NSDragOperationCopy), @(NSDragOperationMove), @(NSDragOperationNone)]) {
    [view draggingSession:(id)view endedAtPoint:NSZeroPoint operation:op.unsignedIntegerValue];
    assert(nb_host_transfer(h,-1,NULL,0,NULL,0,NULL,0) ==
        (op.intValue == NSDragOperationCopy ? 1 : -1));
  }
  test_export(view,ctx,ah);
}

static void test_clip_data(void) {
  test_drag_data();
  NbTestClip *clip = [NbTestClip new];
  NSPasteboard *pb = (id)clip;
  clip.files = YES;
  uint8_t out[4096] = {};
  assert(nb_read_clip_data(pb, out, sizeof(out), 5) == 0);
  NSData *path = [[NSURL fileURLWithPath:@"/é" isDirectory:NO].path dataUsingEncoding:NSUTF8StringEncoding];
  assert(nb_read_clip_data(pb, out, sizeof(out), sizeof(out)) == -(3 + (int32_t)path.length));
  assert(!memcmp(out, "/a\0", 3) && !memcmp(out + 3, path.bytes, path.length));
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
      pixelsWide:1 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
      isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:4 bitsPerPixel:32];
  memset(rep.bitmapData, 0xff, 4);
  clip.tiff = rep.TIFFRepresentation;
  assert(nb_read_clip_data(pb, NULL, 0, sizeof(out)) == -(3 + (int32_t)path.length));
  assert(clip.tiffReads == 0);
  clip.files = NO;
  clip.changeCount++;
  int32_t n = nb_read_clip_data(pb, NULL, 0, sizeof(out));
  assert(n > 8 && n <= (int32_t)sizeof(out));
  assert(nb_read_clip_data(pb, out, n, sizeof(out)) == n && !memcmp(out, "\x89PNG\r\n\x1a\n", 8));
  assert(clip.tiffReads == 1);
  // A subsequent read cannot use the consumed image, even with the same change count.
  assert(nb_read_clip_data(pb, out, n, sizeof(out)) == n && clip.tiffReads == 2);
  assert(nb_read_clip_data(pb, NULL, 0, sizeof(out)) == n);
  clip.changeCount++;
  clip.png = [NSData dataWithBytes:out length:8];
  clip.tiff = nil;
  clip.types = @[NSPasteboardTypeString, NSPasteboardTypePNG];
  assert(nb_read_clip_data(pb, out, n, sizeof(out)) == 0);
  clip.types = @[NSPasteboardTypeURL, NSPasteboardTypeString, NSPasteboardTypePNG];
  assert(nb_read_clip_data(pb, out, n, sizeof(out)) == 8);
  clip.changeCount++;
  clip.types = @[NSPasteboardTypePNG];
  assert(nb_read_clip_data(pb, out, sizeof(out), 7) == 0);
  assert(nb_read_clip_data(pb, out, sizeof(out), 8) == 8);
  NSPasteboard *named = [NSPasteboard pasteboardWithUniqueName];
  NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  assert(nb_write_data(named, nb_transfer_items(png, @"", @"one")) == 1);
  assert([[named dataForType:NSPasteboardTypePNG] isEqual:png]);
  assert([named dataForType:NSPasteboardTypeTIFF].length > 0);
  assert([[named stringForType:NSPasteboardTypeString] isEqual:@"one"]);
  NSInteger before = named.changeCount;
  assert(nb_write_data(named, nb_transfer_items(nil, @"relative", @"two")) == -2);
  assert(nb_write_data(named, nb_transfer_items(clip.png, @"", @"two")) == -2);
  assert(named.changeCount == before && [[named dataForType:NSPasteboardTypePNG] isEqual:png]);
  assert(nb_write_data(named, nb_transfer_items(nil, @"/a\0/b", @"names")) == 1);
  assert(nb_read_clip_data(named, out, sizeof(out), sizeof(out)) == -5);
  assert(!memcmp(out, "/a\0/b", 5));
  assert([[named stringForType:NSPasteboardTypeString] isEqual:@"names"]);
  [named releaseGlobally];
  puts("CLIP_DATA_OK");
}

@interface NbRealWriter : NSObject<NSFilePromiseProviderDelegate>
@property(atomic) BOOL invoked;
@property(nonatomic) BOOL refuse;
@end
@implementation NbRealWriter
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type {
  return @"example.txt";
}
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url
         completionHandler:(void (^)(NSError *))done {
  self.invoked=YES;
  NSError *error=nil;
  if (self.refuse) error=[NSError errorWithDomain:NSPOSIXErrorDomain code:ENOSPC userInfo:nil];
  else assert([@"abc" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error]);
  done(error);
}
@end

static void test_local_promise(BOOL refuse) {
  NSPasteboard *pb=[NSPasteboard pasteboardWithUniqueName];
  NbRealWriter *writer=[NbRealWriter new];
  writer.refuse=refuse;
  NSFilePromiseProvider *provider=[[NSFilePromiseProvider alloc] initWithFileType:@"public.plain-text" delegate:writer];
  NbPromise *job=[NbPromise new];
  int64_t k=(int64_t)(__bridge void *)job;
  BOOL claimed=NO;
  @try {
    BOOL written=[pb writeObjects:@[provider]];
    job->sources=[pb readObjectsForClasses:@[NSFilePromiseReceiver.class] options:@{}];
    job->types=job->sources.firstObject.fileTypes.mutableCopy;
    if (!written || job->sources.count!=1 || job->types.count!=1) {
      NSLog(@"LOCAL_PROMISE_UNAVAILABLE written=%d receivers=%lu types=%@",written,
          (unsigned long)job->sources.count,pb.types);
      return;
    }
    claimed=nb_promise(k,4,0,100,NULL,NULL)==1;
    assert(claimed);
    [job start];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:4];
    uint8_t buf[32768];
    int n;
    while (!(n=nb_promise(k,5,0,0,buf,NULL)) && deadline.timeIntervalSinceNow>0)
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    if (!writer.invoked) {
      NSLog(@"LOCAL_PROMISE_NO_WRITER result=%d error_case=%d",n,refuse);
      return;
    }
    if (refuse) assert(n==-1);
    else {
      assert(n>0);
      NSString *path=[[NSString alloc] initWithBytes:buf length:n encoding:NSUTF8StringEncoding];
      assert([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:@"abc"]);
    }
    printf("LOCAL_PROMISE_OK error_case=%d\n",refuse);
  } @catch (NSException *ex) {
    NSLog(@"LOCAL_PROMISE_REFUSED %@",ex);
    assert(!writer.invoked);
  } @finally {
    if (claimed) nb_promise(k,6,0,0,NULL,NULL);
    [pb releaseGlobally];
  }
}

int main(int argc, char **argv) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    g_nb_test_force_voiceover_off = YES;
    g_nb_test_suppress_ax_notifications = YES;
    NbCountFiles *panel = [NbCountFiles new];
    nb_open_options((id)panel, YES, NB_DIALOG_KIND_OPEN_MANY);
    assert(!panel.canChooseFiles && panel.canChooseDirectories && panel.allowsMultipleSelection);
    nb_open_options((id)panel, NO, NB_DIALOG_KIND_OPEN_ONE);
    assert(panel.canChooseFiles && !panel.canChooseDirectories && !panel.allowsMultipleSelection);
    if (argc == 2 && !strcmp(argv[1],"--transfer-only")) { test_drag_data(); return 0; }
    if (getenv("GITHUB_ACTIONS")) { test_local_promise(NO); test_local_promise(YES); }

    int64_t appH = nb_host_app_create();
    assert(appH != 0);
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)appH;
    assert(app != nil);
    test_ranges(appH,app);
    test_clip_data();
    if (argc == 2 && !strcmp(argv[1],"--ranges-only")) return 0;

    // Create a headless borderless window positioned at a negative-origin multi-monitor coordinate!
    NbWindowContext *ctx = [[NbWindowContext alloc] init];
    ctx.app = app;
    ctx.domain = app.mainDomain;
    ctx.windowId = 1U;
    ctx.windowInitialized = YES;
    NSRect winFrame = NSMakeRect(-1400.0, -300.0, 400.0, 200.0);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:winFrame
                                                styleMask:NSWindowStyleMaskBorderless
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    [win setReleasedWhenClosed:NO];
    [win setFrameOrigin:winFrame.origin];
    NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 400.0, 200.0)];
    view.winCtx = ctx;
    [win setContentView:view];
    ctx.nsWindow = win;
    ctx.metalView = view;
    app.windows[@(1U)] = ctx;
    int64_t winH = (int64_t)(uintptr_t)(__bridge_retained void *)ctx;

    // 1. Idle activation: first accessibilityChildren query activates axActive & bumps wake serial!
    assert(nb_host_window_ax_is_active(winH) == 0);
    uint64_t wakeBefore = app.pendingSurfaceSerial;
    NSArray *initKids = [view accessibilityChildren];
    assert(initKids.count == 0U);
    assert(nb_host_window_ax_is_active(winH) == 1);
    assert(app.pendingSurfaceSerial > wakeBefore);

    // 2. Publish valid initial snapshot: Root Group + Button + MenuItem + Dialog + 2 TextFields (A & B)
    NSMutableData *pool1 = [NSMutableData data];
    NbAxNodeRecord recs1[6];
    recs1[0] = nb_test_make_rec(10ULL, -1, 1U, 0.0f, 0.0f, 400.0f, 200.0f, NB_AX_NODE_FLAG_ENABLED);
    recs1[1] = nb_test_make_rec(
        11ULL, 0, 2U, 20.0f, 30.0f, 100.0f, 40.0f, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS);
    recs1[1].label_off = nb_test_pool_append_str(pool1, @"SaveBtn", &recs1[1].label_cu);
    recs1[2] = nb_test_make_rec(
        12ULL, 0, 9U, 20.0f, 80.0f, 120.0f, 24.0f, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS);
    recs1[2].label_off = nb_test_pool_append_str(pool1, @"OpenItem", &recs1[2].label_cu);
    recs1[3] = nb_test_make_rec(13ULL, 0, 10U, 50.0f, 50.0f, 200.0f, 100.0f, NB_AX_NODE_FLAG_ENABLED);
    recs1[3].label_off = nb_test_pool_append_str(pool1, @"ConfirmDlg", &recs1[3].label_cu);
    recs1[4] = nb_test_make_rec(
        14ULL,
        0,
        3U,
        150.0f,
        20.0f,
        120.0f,
        24.0f,
        NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSED | NB_AX_NODE_FLAG_SETTABLE |
            (NB_AX_VALUE_MODE_INLINE << 4));
    recs1[4].label_off = nb_test_pool_append_str(pool1, @"FieldA", &recs1[4].label_cu);
    recs1[4].value_off = nb_test_pool_append_str(pool1, @"Alpha", &recs1[4].value_cu);
    recs1[4].value_total_cu = recs1[4].value_cu;
    recs1[4].sel_start = 1;
    recs1[4].sel_len = 3;
    recs1[5] = nb_test_make_rec(
        15ULL,
        0,
        3U,
        150.0f,
        60.0f,
        120.0f,
        24.0f,
        NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_SETTABLE | (NB_AX_VALUE_MODE_INLINE << 4));
    recs1[5].label_off = nb_test_pool_append_str(pool1, @"FieldB", &recs1[5].label_cu);
    recs1[5].value_off = nb_test_pool_append_str(pool1, @"BetaKeep", &recs1[5].value_cu);
    recs1[5].value_total_cu = recs1[5].value_cu;

    NSMutableData *pkt1 = nb_test_build_nbax(1U, 4, 1U, recs1, 6U, pool1);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt1.bytes, (int32_t)pkt1.length) == 1);

    // Check roles, §6 probe #4 Title+Label on Button/MenuItem & "dialog" roleDescription on Dialog!
    NSArray *roots = [view accessibilityChildren];
    assert(roots.count == 1U);
    NbAxElement *rootEl = roots[0];
    NSArray *kids = [rootEl accessibilityChildren];
    assert(kids.count == 5U);
    NbAxElement *btnEl = kids[0];
    NbAxElement *menuItemEl = kids[1];
    NbAxElement *dlgEl = kids[2];
    NbAxElement *tfAEl = kids[3];
    NbAxElement *tfBEl = kids[4];
    assert([[btnEl accessibilityRole] isEqualToString:NSAccessibilityButtonRole]);
    nb_test_assert_v3_selectors(btnEl, 2U, NO);
    assert([[btnEl accessibilityTitle] isEqualToString:@"SaveBtn"]);
    assert([[btnEl accessibilityLabel] isEqualToString:@"SaveBtn"]);
    assert([[menuItemEl accessibilityRole] isEqualToString:NSAccessibilityMenuItemRole]);
    assert([[menuItemEl accessibilityTitle] isEqualToString:@"OpenItem"]);
    assert([[menuItemEl accessibilityLabel] isEqualToString:@"OpenItem"]);
    assert([[dlgEl accessibilityRole] isEqualToString:NSAccessibilityGroupRole]);
    assert([[dlgEl accessibilitySubrole] isEqualToString:NSAccessibilityDialogSubrole]);
    assert([[dlgEl accessibilityRoleDescription] isEqualToString:@"dialog"]);
    assert([view accessibilityFocusedUIElement] == tfAEl);
    assert([[tfAEl accessibilityValue] isEqualToString:@"Alpha"]);
    assert([[tfAEl accessibilityStringForRange:NSMakeRange(1, 3)] isEqualToString:@"lph"]);
    assert([[tfBEl accessibilityValue] isEqualToString:@"BetaKeep"]);

    // 3. Negative-origin multi-monitor flipped-view coordinate conversion check!
    // view is flipped (top-left origin), height 200; win origin is (-1400, -300).
    // btnEl viewRect = (20, 30, 100, 40) -> bottom in flipped view is y=70 -> screen y = -300 + (200 - 70) = -170!
    NSRect expectedWinRect = [view convertRect:NSMakeRect(20.0, 30.0, 100.0, 40.0) toView:nil];
    NSRect expectedScreenRect = [win convertRectToScreen:expectedWinRect];
    NSRect gotScreenRect = [btnEl accessibilityFrame];
    assert(fabs(gotScreenRect.origin.x - expectedScreenRect.origin.x) < 0.01);
    assert(fabs(gotScreenRect.origin.y - expectedScreenRect.origin.y) < 0.01);
    assert(fabs(gotScreenRect.size.width - 100.0) < 0.01);
    assert(fabs(gotScreenRect.size.height - 40.0) < 0.01);
    assert(gotScreenRect.origin.x < 0.0 && gotScreenRect.origin.y < 0.0);

    // 4. Unchanged non-focused FieldB stays visible across unrelated frame; surviving wrappers reused!
    NSMutableData *pool2 = [NSMutableData data];
    NbAxNodeRecord recs2[6];
    memcpy(recs2, recs1, sizeof(recs1));
    recs2[1].label_off = nb_test_pool_append_str(pool2, @"SaveBtn", &recs2[1].label_cu);
    recs2[2].label_off = nb_test_pool_append_str(pool2, @"OpenItem", &recs2[2].label_cu);
    recs2[3].label_off = nb_test_pool_append_str(pool2, @"ConfirmDlg", &recs2[3].label_cu);
    recs2[4].label_off = nb_test_pool_append_str(pool2, @"FieldA", &recs2[4].label_cu);
    recs2[4].value_off = nb_test_pool_append_str(pool2, @"Bravo", &recs2[4].value_cu);
    recs2[4].value_cu = 5U;
    recs2[4].value_total_cu = 5U;
    // FieldB uses value_mode = UNCHANGED (2) with value_off=0, value_cu=0, value_total_cu=8!
    recs2[5].label_off = nb_test_pool_append_str(pool2, @"FieldB", &recs2[5].label_cu);
    recs2[5].flags = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_SETTABLE | (NB_AX_VALUE_MODE_UNCHANGED << 4);
    recs2[5].value_off = 0U;
    recs2[5].value_cu = 0U;
    recs2[5].value_total_cu = 8U;

    NSMutableData *pkt2 = nb_test_build_nbax(2U, 4, 2U, recs2, 6U, pool2);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt2.bytes, (int32_t)pkt2.length) == 1);
    // Surviving wrapper identity preserved!
    assert([rootEl accessibilityChildren][0] == btnEl);
    assert([rootEl accessibilityChildren][4] == tfBEl);
    assert([[tfAEl accessibilityValue] isEqualToString:@"Bravo"]);
    assert([[tfBEl accessibilityValue] isEqualToString:@"BetaKeep"]);
    assert([[tfBEl accessibilityStringForRange:NSMakeRange(4, 4)] isEqualToString:@"Keep"]);

    // 5. Bad packets strictly rejected while keeping committed tree & values 100% untouched!
    {
      // (a) Bad magic
      NSMutableData *bad = [pkt2 mutableCopy];
      ((uint8_t *)bad.mutableBytes)[0] ^= 0xFFU;
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)bad.bytes, (int32_t)bad.length) == 0);
      // (b) Duplicate packed_id
      NbAxNodeRecord dupRecs[2] = {recs2[0], recs2[0]};
      dupRecs[1].parent_idx = 0;
      NSMutableData *badDup = nb_test_build_nbax(3U, -1, 3U, dupRecs, 2U, [NSMutableData data]);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)badDup.bytes, (int32_t)badDup.length) == 0);
      // (c) DAG cycle / parent_idx >= own_idx
      NbAxNodeRecord dagRecs[2] = {
          nb_test_make_rec(100ULL, 1, 1U, 0, 0, 10, 10, NB_AX_NODE_FLAG_ENABLED),
          nb_test_make_rec(101ULL, 0, 1U, 0, 0, 10, 10, NB_AX_NODE_FLAG_ENABLED)};
      NSMutableData *badDag = nb_test_build_nbax(3U, -1, 3U, dagRecs, 2U, [NSMutableData data]);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)badDag.bytes, (int32_t)badDag.length) == 0);
      // (d) NaN rect
      NbAxNodeRecord nanRec = nb_test_make_rec(200ULL, -1, 1U, NAN, 0, 10, 10, NB_AX_NODE_FLAG_ENABLED);
      NSMutableData *badNan = nb_test_build_nbax(3U, -1, 3U, &nanRec, 1U, [NSMutableData data]);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)badNan.bytes, (int32_t)badNan.length) == 0);
      // (e) Unchanged referencing missing packed_id 999
      NbAxNodeRecord missUnc = nb_test_make_rec(
          999ULL, -1, 3U, 0, 0, 10, 10, NB_AX_NODE_FLAG_ENABLED | (NB_AX_VALUE_MODE_UNCHANGED << 4));
      missUnc.value_total_cu = 4U;
      NSMutableData *badUnc = nb_test_build_nbax(3U, -1, 3U, &missUnc, 1U, [NSMutableData data]);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)badUnc.bytes, (int32_t)badUnc.length) == 0);
      // (f) ExternalStore missing staged value
      NbAxNodeRecord missExt = nb_test_make_rec(
          998ULL, -1, 3U, 0, 0, 10, 10, NB_AX_NODE_FLAG_ENABLED | (NB_AX_VALUE_MODE_EXTERNAL << 4));
      missExt.value_total_cu = 100U;
      NSMutableData *badExt = nb_test_build_nbax(3U, -1, 3U, &missExt, 1U, [NSMutableData data]);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)badExt.bytes, (int32_t)badExt.length) == 0);
      // Committed values & elements remained 100% intact!
      assert([[tfAEl accessibilityValue] isEqualToString:@"Bravo"]);
      assert([[tfBEl accessibilityValue] isEqualToString:@"BetaKeep"]);
    }

    // 6. 256 × 64 KiB ExternalStore chunked upload & readback (< 16 MiB packet)!
    {
      uint32_t extRev = 10U;
      uint32_t fieldCu = 32768U; // 64 KiB UTF-16LE
      uint16_t *chunkBuf = (uint16_t *)malloc((size_t)16384U * sizeof(uint16_t));
      assert(chunkBuf != NULL);
      NbAxNodeRecord *extRecs = (NbAxNodeRecord *)calloc(257U, sizeof(NbAxNodeRecord));
      assert(extRecs != NULL);
      extRecs[0] = nb_test_make_rec(1000ULL, -1, 1U, 0, 0, 400, 200, NB_AX_NODE_FLAG_ENABLED);
      for (uint32_t i = 0U; i < 256U; i++) {
        uint64_t pk = 2000ULL + (uint64_t)i;
        uint16_t ch = (uint16_t)('A' + (i % 26U));
        for (uint32_t j = 0U; j < 16384U; j++) {
          chunkBuf[j] = ch;
        }
        // Stage in 2 contiguous 16,384-CU chunks
        assert(nb_host_window_ax_stage_value_chunk(winH, extRev, pk, 0U, chunkBuf, 16384U, fieldCu) == 1);
        assert(nb_host_window_ax_stage_value_chunk(winH, extRev, pk, 16384U, chunkBuf, 16384U, fieldCu) == 1);
        extRecs[1U + i] = nb_test_make_rec(
            pk,
            0,
            4U,
            0,
            (float)i,
            200,
            10,
            NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_SETTABLE | (NB_AX_VALUE_MODE_EXTERNAL << 4));
        extRecs[1U + i].value_total_cu = fieldCu;
      }
      NSMutableData *extPkt = nb_test_build_nbax(10U, -1, extRev, extRecs, 257U, [NSMutableData data]);
      assert(extPkt.length < NB_AX_MAX_TOTAL_BYTES);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)extPkt.bytes, (int32_t)extPkt.length) == 1);
      // Old wrappers evicted & invalidated!
      assert(btnEl.invalidated == YES);
      assert([btnEl isAccessibilityElement] == NO);
      assert([btnEl accessibilityPerformPress] == NO);
      // Read back full 64 KiB field #255 via accessibilityValue & accessibilityStringForRange:
      NbAxElement *extRoot = [view accessibilityChildren][0];
      NbAxElement *lastField = [extRoot accessibilityChildren][255];
      assert([lastField accessibilityNumberOfCharacters] == 32768);
      NSString *tailSlice = [lastField accessibilityStringForRange:NSMakeRange(32760, 8)];
      assert(tailSlice.length == 8U);
      assert([tailSlice characterAtIndex:0] == (unichar)('A' + (255U % 26U)));
      free(extRecs);
      free(chunkBuf);
    }

    // 7. 9,000 × 256-CU labels fixture with 2 MiB label sub-budget & str_truncated flag
    {
      uint32_t lblRev = 11U;
      NSMutableData *lblPool = [NSMutableData dataWithCapacity:2097152U];
      NbAxNodeRecord *lblRecs = (NbAxNodeRecord *)calloc(9001U, sizeof(NbAxNodeRecord));
      assert(lblRecs != NULL);
      lblRecs[0] = nb_test_make_rec(50000ULL, -1, 1U, 0, 0, 400, 200, NB_AX_NODE_FLAG_ENABLED);
      uint16_t raw256[256];
      for (int k = 0; k < 256; k++) raw256[k] = (uint16_t)'Z';
      for (uint32_t i = 0U; i < 9000U; i++) {
        lblRecs[1U + i] = nb_test_make_rec(
            50001ULL + (uint64_t)i,
            0,
            2U,
            0,
            0,
            10,
            10,
            NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS);
        if (lblPool.length + 512U <= 2097152U) {
          lblRecs[1U + i].label_off = (uint32_t)lblPool.length;
          lblRecs[1U + i].label_cu = 256U;
          [lblPool appendBytes:raw256 length:512U];
        }
      }
      NSMutableData *lblPkt = nb_test_build_nbax(
          11U, -1, lblRev | NB_AX_REV_FLAG_STR_TRUNCATED, lblRecs, 9001U, lblPool);
      assert(lblPkt.length <= NB_AX_MAX_TOTAL_BYTES);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)lblPkt.bytes, (int32_t)lblPkt.length) == 1);
      free(lblRecs);
    }

    // 8. Live-resize notification deferral & flush on nb_live_resize_end, plus zero-reentrancy AX actions!
    NSMutableData *pkt1_r12 = nb_test_build_nbax(12U, 4, 12U, recs1, 6U, pool1);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt1_r12.bytes, (int32_t)pkt1_r12.length) == 1);
    NbAxElement *freshRoot = [view accessibilityChildren][0];
    NbAxElement *freshBtn = [freshRoot accessibilityChildren][0];
    NbAxElement *freshTfA = [freshRoot accessibilityChildren][3];
    // Re-created wrapper after eviction MUST have strictly newer generation!
    assert(freshBtn != btnEl);
    assert(freshBtn.generation > btnEl.generation);

    int32_t notifsBefore = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    NSMutableData *pkt2_r13 = nb_test_build_nbax(13U, 4, 13U, recs2, 6U, pool2);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt2_r13.bytes, (int32_t)pkt2_r13.length) == 1);
    assert(g_nb_test_ax_notifications_posted == notifsBefore); // deferred during liveResize!
    assert(ctx.axPendingNotifications.count > 0U);
    nb_live_resize_end(ctx);
    assert(g_nb_test_ax_notifications_posted > notifsBefore); // flushed after liveResize!
    // Clear any WindowResized event emitted by nb_live_resize_end before testing AX action ledger order.
    [app.dispatchLedger setLength:0U];
    [app.eventGroups removeAllObjects];

    // Enqueue Press + Focus + SetValue -> strictly queued on NB_DISPATCH_CHAN_AX_ACTION with barrier!
    assert([freshBtn accessibilityPerformPress] == YES);
    [freshTfA setAccessibilityFocused:YES];
    [freshTfA setAccessibilityValue:@"VoiceOverText"];
    assert(app.barrierPendingSerial != 0ULL);

    NbDispatchEntry entries[8];
    int32_t nEnt = nb_host_peek_dispatch(appH, 0, entries, 8);
    assert(nEnt == 3);
    assert(entries[0].channel == NB_DISPATCH_CHAN_AX_ACTION);
    assert(entries[1].channel == NB_DISPATCH_CHAN_AX_ACTION);
    assert(entries[2].channel == NB_DISPATCH_CHAN_AX_ACTION);

    uint32_t meta3[3] = {0};
    uint64_t pkOut = 0ULL;
    uint8_t utf8Buf[64];
    int32_t utf8Len = 0;
    assert(nb_host_take_ax_action(appH, entries[0].payload_handle, meta3, &pkOut, utf8Buf, 64, &utf8Len) == 1);
    assert(meta3[0] == NB_AX_ACTION_PRESS && meta3[1] == 1U && pkOut == 11ULL);
    nb_host_consume_dispatch_entry(appH, NB_DISPATCH_CHAN_AX_ACTION, entries[0].payload_handle);

    assert(nb_host_take_ax_action(appH, entries[1].payload_handle, meta3, &pkOut, utf8Buf, 64, &utf8Len) == 1);
    assert(meta3[0] == NB_AX_ACTION_FOCUS && pkOut == 14ULL);
    nb_host_consume_dispatch_entry(appH, NB_DISPATCH_CHAN_AX_ACTION, entries[1].payload_handle);

    // Verify buffer-too-small (-2) is non-destructive on SetValue!
    assert(nb_host_take_ax_action(appH, entries[2].payload_handle, meta3, &pkOut, utf8Buf, 4, &utf8Len) == NB_POLL_BUFFER_TOO_SMALL);
    assert(utf8Len == 13);
    assert(nb_host_take_ax_action(appH, entries[2].payload_handle, meta3, &pkOut, utf8Buf, 64, &utf8Len) == 1);
    assert(meta3[0] == NB_AX_ACTION_SET_VALUE && pkOut == 14ULL && utf8Len == 13);
    assert(memcmp(utf8Buf, "VoiceOverText", 13) == 0);
    nb_host_consume_dispatch_entry(appH, NB_DISPATCH_CHAN_AX_ACTION, entries[2].payload_handle);
    nb_host_ack_barrier(appH, entries[2].barrier_serial);
    assert(app.barrierPendingSerial == 0ULL);

    // 9. 30-second inactivity hysteresis deactivates, retires pending AX action barriers (zero strand!),
    //    clears cache, and refreshes axLastQueryNs on title/role/children wrapper reads!
    // Verify wrapper title query refreshes axLastQueryNs:
    ctx.axLastQueryNs = 1ULL;
    assert([[freshBtn accessibilityTitle] isEqualToString:@"SaveBtn"]);
    assert(ctx.axLastQueryNs > 1ULL);

    // Enqueue a Press action, then expire 30s inactivity BEFORE taking -> barrier MUST be retired cleanly!
    assert([freshBtn accessibilityPerformPress] == YES);
    assert(app.barrierPendingSerial != 0ULL);
    assert(app.outstandingBarriers.count == 1U);
    uint64_t tQuery = ctx.axLastQueryNs;
    assert(nb_host_window_ax_check_inactivity(winH, tQuery + 29000000000ULL) == 0);
    assert(nb_host_window_ax_is_active(winH) == 1);
    assert(nb_host_window_ax_check_inactivity(winH, tQuery + 30000000000ULL) == 1);
    assert(nb_host_window_ax_is_active(winH) == 0);
    assert(app.axActions.count == 0U);
    assert(app.barrierPendingSerial == 0ULL);
    assert(app.outstandingBarriers.count == 0U);
    assert(nb_host_peek_dispatch(appH, 0, entries, 8) == 0);
    assert(freshBtn.invalidated == YES);
    assert(freshTfA.invalidated == YES);
    assert(ctx.axCommittedValues.count == 0U);
    // Publishing pkt2 (which expects Unchanged FieldB) MUST now be rejected until full baseline resent!
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt2.bytes, (int32_t)pkt2.length) == 0);
    // Resending full baseline pkt1 succeeds cleanly (axSnapshotRev was reset to 0 on inactivity)!
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt1.bytes, (int32_t)pkt1.length) == 1);

    // 10. Monotonic snapshot & staging revisions (Codex P1-4): reject stale rev 1 after rev 3,
    //     reject stale rev 6 staging during rev 7 staging, and accept 30-bit wrap (0x3FFFFFFF -> 1)!
    {
      NSMutableData *pkt_r3 = nb_test_build_nbax(30U, 4, 3U, recs2, 6U, pool2);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt_r3.bytes, (int32_t)pkt_r3.length) == 1);
      // Stale rev 1 after rev 3 MUST fail and keep rev 3 ("Bravo")!
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt1.bytes, (int32_t)pkt1.length) == 0);
      assert(ctx.axSnapshotRev == 3U);
      NbAxElement *curTfA = [[view accessibilityChildren][0] accessibilityChildren][3];
      assert([[curTfA accessibilityValue] isEqualToString:@"Bravo"]);

      // Staging rev 7 chunk 1/2 -> stale rev 6 staging rejected -> valid older publish rev 6
      // preserves rev 7 staging (Codex Round-2 P1-4) -> rev 7 chunk 2/2 & publish rev 7 succeed!
      uint16_t u_part[2] = {(uint16_t)'O', (uint16_t)'K'};
      assert(nb_host_window_ax_stage_value_chunk(winH, 7U, 14ULL, 0U, &u_part[0], 1U, 2U) == 1);
      assert(nb_host_window_ax_stage_value_chunk(winH, 6U, 14ULL, 0U, &u_part[0], 1U, 2U) == 0);
      NSMutableData *pkt_r6 = nb_test_build_nbax(30U, 4, 6U, recs2, 6U, pool2);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt_r6.bytes, (int32_t)pkt_r6.length) == 1);
      assert(ctx.axSnapshotRev == 6U);
      assert(ctx.axStagedRev == 7U);
      assert(nb_host_window_ax_stage_value_chunk(winH, 7U, 14ULL, 1U, &u_part[1], 1U, 2U) == 1);
      NbAxNodeRecord recs7[6];
      memcpy(recs7, recs2, sizeof(recs2));
      recs7[4].flags = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSED | NB_AX_NODE_FLAG_SETTABLE |
                       (NB_AX_VALUE_MODE_EXTERNAL << 4);
      recs7[4].value_off = 0U;
      recs7[4].value_cu = 0U;
      recs7[4].value_total_cu = 2U;
      recs7[4].sel_start = 2;
      recs7[4].sel_len = 0;
      NSMutableData *pkt_r7 = nb_test_build_nbax(30U, 4, 7U, recs7, 6U, pool2);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt_r7.bytes, (int32_t)pkt_r7.length) == 1);
      assert(ctx.axSnapshotRev == 7U);
      assert(ctx.axStagedRev == 0U);
      assert([[curTfA accessibilityValue] isEqualToString:@"OK"]);

      // Commit 3 -> 0x20000000 -> 0x3FFFFFFF -> 1 (each step strictly < 0x20000000 forward in 30-bit mod space)!
      NSMutableData *pkt_mid = nb_test_build_nbax(31U, 4, 0x20000000U, recs2, 6U, pool2);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt_mid.bytes, (int32_t)pkt_mid.length) == 1);
      NSMutableData *pkt_max = nb_test_build_nbax(32U, 4, 0x3FFFFFFFU, recs2, 6U, pool2);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt_max.bytes, (int32_t)pkt_max.length) == 1);
      NSMutableData *pkt_wrap = nb_test_build_nbax(33U, 4, 1U, recs2, 6U, pool2);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt_wrap.bytes, (int32_t)pkt_wrap.length) == 1);
      assert(ctx.axSnapshotRev == 1U);
    }

    // 11. Semantic notifications (Codex P1-5): title change, selection-only change, and sibling reorder!
    {
      // (a) Title-only change: SaveBtn -> ZaveBtn
      NSMutableData *poolT = [NSMutableData data];
      NbAxNodeRecord recsT[6];
      memcpy(recsT, recs2, sizeof(recs2));
      recsT[1].label_off = nb_test_pool_append_str(poolT, @"ZaveBtn", &recsT[1].label_cu);
      recsT[2].label_off = nb_test_pool_append_str(poolT, @"OpenItem", &recsT[2].label_cu);
      recsT[3].label_off = nb_test_pool_append_str(poolT, @"ConfirmDlg", &recsT[3].label_cu);
      recsT[4].label_off = nb_test_pool_append_str(poolT, @"FieldA", &recsT[4].label_cu);
      recsT[4].flags = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSED | NB_AX_NODE_FLAG_SETTABLE |
                       (NB_AX_VALUE_MODE_UNCHANGED << 4);
      recsT[4].value_off = 0U;
      recsT[4].value_cu = 0U;
      recsT[4].value_total_cu = 5U;
      recsT[5].label_off = nb_test_pool_append_str(poolT, @"FieldB", &recsT[5].label_cu);
      int32_t n0 = g_nb_test_ax_notifications_posted;
      NSMutableData *pktT = nb_test_build_nbax(33U, 4, 2U, recsT, 6U, poolT);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pktT.bytes, (int32_t)pktT.length) == 1);
      assert(g_nb_test_ax_notifications_posted == n0 + 1); // TitleChanged posted!

      // (b) Selection-only change on FieldA (sel_start 1 -> 2)
      recsT[4].sel_start = 2;
      int32_t n1 = g_nb_test_ax_notifications_posted;
      NSMutableData *pktS = nb_test_build_nbax(34U, 4, 3U, recsT, 6U, poolT);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pktS.bytes, (int32_t)pktS.length) == 1);
      assert(g_nb_test_ax_notifications_posted == n1 + 1); // SelectedTextChanged posted!

      // (c) Sibling reorder (swap recsT[1] and recsT[2])
      NbAxNodeRecord tmp = recsT[1];
      recsT[1] = recsT[2];
      recsT[2] = tmp;
      int32_t n2 = g_nb_test_ax_notifications_posted;
      NSMutableData *pktR = nb_test_build_nbax(35U, 4, 4U, recsT, 6U, poolT);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pktR.bytes, (int32_t)pktR.length) == 1);
      assert(g_nb_test_ax_notifications_posted == n2 + 1); // LayoutChanged posted!
    }

    // 12. Strict focus-flag consistency & lone UTF-16 surrogate -> U+FFFD parity (Codex P2-2 & P2-3)
    {
      // Header focused_idx = 5 while node 4 has NB_AX_NODE_FLAG_FOCUSED -> MUST be rejected!
      NSMutableData *badFoc = nb_test_build_nbax(36U, 5, 5U, recs1, 6U, pool1);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)badFoc.bytes, (int32_t)badFoc.length) == 0);

      // Isolated high surrogate 0xD83D in label MUST decode to U+FFFD (matching MoonBit)!
      uint16_t lone[2] = {0xD83DU, (uint16_t)'!'};
      NSMutableData *lonePool = [NSMutableData dataWithBytes:lone length:4U];
      NbAxNodeRecord loneRec = nb_test_make_rec(700ULL, -1, 2U, 0, 0, 20, 20, NB_AX_NODE_FLAG_ENABLED);
      loneRec.label_off = 0U;
      loneRec.label_cu = 2U;
      NSMutableData *lonePkt = nb_test_build_nbax(37U, -1, 6U, &loneRec, 1U, lonePool);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)lonePkt.bytes, (int32_t)lonePkt.length) == 1);
      NbAxElement *loneEl = [view accessibilityChildren][0];
      assert([[loneEl accessibilityTitle] characterAtIndex:0] == 0xFFFDU);
      assert([[loneEl accessibilityTitle] characterAtIndex:1] == (unichar)'!');
    }

    // 13. Reject invalid NBAX versions, roles, and flags without changing the published tree.
    {
      const struct {
        uint16_t version;
        uint32_t role;
        uint32_t flags;
        uint32_t count;
      } invalid[] = {
          {1U, 11U, 0U, 1U},
          {1U, 2U, 0x40U, 1U},
          {1U, 2U, 0x80U, 1U},
          {2U, 12U, 0x40U, 1U},
          {2U, 2U, 0x40U, 1U},
          {2U, 11U, 0x80U, 1U},
          {2U, 15U, 0U, 1U},
          {2U, 0U, 0U, 1U},
          {3U, 21U, 0U, 1U},
          {3U, NB_AX_ROLE_TAB_LIST, NB_AX_NODE_FLAG_SELECTED, 1U},
          {3U, NB_AX_ROLE_TAB, NB_AX_NODE_FLAG_EXPANDED, 1U},
          {3U, NB_AX_ROLE_COMBO_BOX, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_ACTIVE, 1U},
          {3U, NB_AX_ROLE_LIST_OPTION, NB_AX_NODE_FLAG_ACTIVE, 1U},
          {3U, NB_AX_ROLE_TAB_LIST, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSABLE, 1U},
          {3U, NB_AX_ROLE_TAB_PANEL, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSABLE, 1U},
          {3U, NB_AX_ROLE_LIST_BOX, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSABLE, 1U},
          {3U, NB_AX_ROLE_LIST_OPTION, NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_FOCUSABLE, 1U},
          {3U, NB_AX_ROLE_TAB, NB_AX_NODE_FLAG_CHECKED, 1U},
          {3U, NB_AX_ROLE_TAB_LIST, 0x800U, 1U},
          {6U, 0U, 0U, 0U},
          {0U, 0U, 0U, 0U},
      };
      NSArray *publishedRoots = [view accessibilityChildren];
      NbAxElement *publishedEl = publishedRoots[0];
      NSDictionary *publishedValues = ctx.axCommittedValues;
      int32_t posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      for (size_t i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        NbAxNodeRecord rec = nb_test_make_rec(700ULL, -1, invalid[i].role, 0, 0, 20, 20, invalid[i].flags);
        NSData *pkt = nb_test_build_nbax_version(invalid[i].version, 38U, -1, 7U, &rec, invalid[i].count, nil);
        assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pkt.bytes, (int32_t)pkt.length) == 0);
        assert(ctx.axSnapshotRev == 6U);
        assert([view accessibilityChildren] == publishedRoots);
        assert(ctx.axCommittedValues == publishedValues);
        assert(!publishedEl.invalidated && [[publishedEl accessibilityTitle] isEqualToString:@"\uFFFD!"]);
        assert(g_nb_test_ax_notifications_posted == posted);
        assert(ctx.axPendingNotifications.count == 0U);
      }
      ctx.inLiveResize = NO;
    }

    // 14. Compare NBAX v2 roles, subroles, and numeric values with AppKit controls.
    uint32_t pressFlags = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS;
    uint32_t checkedPressFlags = pressFlags | NB_AX_NODE_FLAG_CHECKED;
    NbAxNodeRecord checks[] = {
        nb_test_make_rec(801ULL, -1, 11U, 0, 0, 20, 20, checkedPressFlags),
        nb_test_make_rec(802ULL, -1, 12U, 0, 20, 20, 40, NB_AX_NODE_FLAG_ENABLED),
        nb_test_make_rec(803ULL, 1, 13U, 0, 20, 20, 20, checkedPressFlags),
        nb_test_make_rec(804ULL, -1, 14U, 0, 60, 20, 20, checkedPressFlags),
    };
    NSData *checkedPkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, 38U, -1, 7U, checks, 4U, nil);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)checkedPkt.bytes, (int32_t)checkedPkt.length) == 1);
    NSArray *checkRoots = [view accessibilityChildren];
    assert(checkRoots.count == 3U);
    NbAxElement *checkboxEl = checkRoots[0];
    nb_test_assert_v3_selectors(checkboxEl, NB_AX_ROLE_CHECK_BOX, NO);
    NbAxElement *radioGroupEl = checkRoots[1];
    NbAxElement *switchEl = checkRoots[2];
    assert([[radioGroupEl accessibilityRole] isEqualToString:NSAccessibilityRadioGroupRole]);
    assert([radioGroupEl accessibilityValue] == nil);
    NSArray *radioChildren = [radioGroupEl accessibilityChildren];
    assert(radioChildren.count == 1U);
    NbAxElement *radioEl = radioChildren[0];
    assert([[radioEl accessibilityRole] isEqualToString:NSAccessibilityRadioButtonRole]);

    NSButton *nativeCheckbox = [NSButton checkboxWithTitle:@"Checkbox" target:nil action:NULL];
    id nativeCheckboxAX = nativeCheckbox.cell;
    NSSwitch *nativeSwitch = [[NSSwitch alloc] initWithFrame:NSMakeRect(0, 0, 40, 20)];
    assert([[checkboxEl accessibilityRole] isEqualToString:[nativeCheckboxAX accessibilityRole]]);
    assert([nativeCheckboxAX accessibilitySubrole] == nil && [checkboxEl accessibilitySubrole] == nil);
    assert([[switchEl accessibilityRole] isEqualToString:[nativeSwitch accessibilityRole]]);
    assert([[switchEl accessibilitySubrole] isEqualToString:[nativeSwitch accessibilitySubrole]]);
    assert([[switchEl accessibilityRoleDescription] isEqualToString:[nativeSwitch accessibilityRoleDescription]]);
    NSArray<NbAxElement *> *checkableEls = @[checkboxEl, radioEl, switchEl];
    for (NSInteger state = 1; state >= 0; state--) {
      NSNumber *expected = @(state);
      nativeCheckbox.state = state;
      nativeSwitch.state = state;
      for (id nativeEl in @[nativeCheckboxAX, nativeSwitch]) {
        id value = [nativeEl accessibilityValue];
        assert([value isKindOfClass:[NSNumber class]] && [value isEqualToNumber:expected]);
      }
      if (state == 0) {
        checks[0].flags = checks[2].flags = checks[3].flags = pressFlags;
        NSData *uncheckedPkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, 39U, -1, 8U, checks, 4U, nil);
        assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)uncheckedPkt.bytes, (int32_t)uncheckedPkt.length) == 1);
      }
      for (NbAxElement *el in checkableEls) {
        id value = [el accessibilityValue];
        assert([value isKindOfClass:[NSNumber class]] && [value isEqualToNumber:expected]);
      }
    }

    // 15. A CHECKED-only change on a surviving checkbox posts ValueChanged exactly once.
    {
      int32_t posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      checks[0].flags = checkedPressFlags;
      NSData *toggledPkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, 40U, -1, 9U, checks, 4U, nil);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)toggledPkt.bytes, (int32_t)toggledPkt.length) == 1);
      assert([view accessibilityChildren][0] == checkboxEl);
      assert(ctx.axPendingNotifications.count == 1U);
      assert(ctx.axPendingNotifications[0][0] == checkboxEl);
      assert([ctx.axPendingNotifications[0][1] isEqualToString:NSAccessibilityValueChangedNotification]);
      ctx.inLiveResize = NO;
      nb_ax_flush_deferred_notifications(ctx);
      assert(g_nb_test_ax_notifications_posted == posted + 1);

      NSData *unchangedPkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, 41U, -1, 10U, checks, 4U, nil);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)unchangedPkt.bytes, (int32_t)unchangedPkt.length) == 1);
      assert(g_nb_test_ax_notifications_posted == posted + 1);
    }

    // 16. Press reaches the action ledger for enabled checkables and is rejected when disabled.
    {
      const uint64_t expectedIds[] = {801ULL, 803ULL, 804ULL};
      for (NSUInteger i = 0; i < checkableEls.count; i++) {
        assert([checkableEls[i] accessibilityPerformPress] == YES);
        assert(nb_host_peek_dispatch(appH, 0, entries, 8) == 1);
        NbDispatchEntry entry = entries[0];
        assert(entry.channel == NB_DISPATCH_CHAN_AX_ACTION);
        assert(nb_host_take_ax_action(appH, entry.payload_handle, meta3, &pkOut, utf8Buf, 64, &utf8Len) == 1);
        assert(meta3[0] == NB_AX_ACTION_PRESS && pkOut == expectedIds[i]);
        nb_host_consume_dispatch_entry(appH, NB_DISPATCH_CHAN_AX_ACTION, entry.payload_handle);
        nb_host_ack_barrier(appH, entry.barrier_serial);
      }
      checks[0].flags &= ~NB_AX_NODE_FLAG_ENABLED;
      checks[2].flags &= ~NB_AX_NODE_FLAG_ENABLED;
      checks[3].flags &= ~NB_AX_NODE_FLAG_ENABLED;
      NSData *disabledPkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, 42U, -1, 11U, checks, 4U, nil);
      assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)disabledPkt.bytes, (int32_t)disabledPkt.length) == 1);
      for (NbAxElement *el in checkableEls) {
        assert(!el.invalidated);
        assert([el accessibilityPerformPress] == NO);
      }
      assert(nb_host_peek_dispatch(appH, 0, entries, 8) == 0);
      assert(app.axActions.count == 0U);
    }

    // 17. NBAX v3 roles, state, and relationships match the AppKit accessibility surface.
    enum { TAB_LIST, TAB_A, TAB_B, PANEL, COMBO, EMPTY_COMBO, LIST_BOX, OPTION_A, OPTION_B, OPTION_C };
    const uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
    const uint32_t selected = NB_AX_NODE_FLAG_SELECTED;
    const uint32_t expanded = NB_AX_NODE_FLAG_EXPANDED;
    const uint32_t active = NB_AX_NODE_FLAG_ACTIVE;
    const uint32_t focusablePress = pressFlags | NB_AX_NODE_FLAG_FOCUSABLE;
    NbAxNodeRecord controls[] = {
        [TAB_LIST] = nb_test_make_rec(901ULL, -1, NB_AX_ROLE_TAB_LIST, 0, 0, 60, 20, enabled),
        [TAB_A] = nb_test_make_rec(902ULL, TAB_LIST, NB_AX_ROLE_TAB, 0, 0, 30, 20, focusablePress | selected),
        [TAB_B] = nb_test_make_rec(903ULL, TAB_LIST, NB_AX_ROLE_TAB, 30, 0, 30, 20, focusablePress),
        [PANEL] = nb_test_make_rec(904ULL, -1, NB_AX_ROLE_TAB_PANEL, 0, 20, 60, 40, enabled),
        [COMBO] = nb_test_make_rec(905ULL, -1, NB_AX_ROLE_COMBO_BOX, 0, 60, 60, 20, focusablePress | expanded),
        [EMPTY_COMBO] = nb_test_make_rec(906ULL, -1, NB_AX_ROLE_COMBO_BOX, 60, 60, 60, 20, pressFlags),
        [LIST_BOX] = nb_test_make_rec(907ULL, -1, NB_AX_ROLE_LIST_BOX, 0, 80, 60, 60, enabled),
        [OPTION_A] = nb_test_make_rec(908ULL, LIST_BOX, NB_AX_ROLE_LIST_OPTION, 0, 80, 60, 20, pressFlags | selected),
        [OPTION_B] = nb_test_make_rec(909ULL, LIST_BOX, NB_AX_ROLE_LIST_OPTION, 0, 100, 60, 20, pressFlags),
        [OPTION_C] = nb_test_make_rec(910ULL, LIST_BOX, NB_AX_ROLE_LIST_OPTION, 0, 120, 60, 20, pressFlags | active),
    };
    uint32_t controlCount = OPTION_C;
    controls[PANEL].row_index = TAB_A;
    controls[LIST_BOX].row_index = COMBO;
    NSMutableData *controlPool = [NSMutableData data];
    controls[COMBO].label_off = nb_test_pool_append_str(controlPool, @"Color", &controls[COMBO].label_cu);
    controls[COMBO].value_off = nb_test_pool_append_str(controlPool, @"Red", &controls[COMBO].value_cu);
    controls[COMBO].value_total_cu = controls[COMBO].value_cu;
    controls[COMBO].flags |= NB_AX_VALUE_MODE_INLINE << 4;
    controls[OPTION_A].label_off = nb_test_pool_append_str(controlPool, @"Red", &controls[OPTION_A].label_cu);
    controls[OPTION_B].label_off = nb_test_pool_append_str(controlPool, @"Blue", &controls[OPTION_B].label_cu);
    controls[OPTION_B].value_off = nb_test_pool_append_str(controlPool, @"Azure", &controls[OPTION_B].value_cu);
    controls[OPTION_B].value_total_cu = controls[OPTION_B].value_cu;
    controls[OPTION_B].flags |= NB_AX_VALUE_MODE_INLINE << 4;

    uint32_t axSerial = 43U;
    int32_t posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    NSArray *controlRoots = [view accessibilityChildren];
    assert(controlRoots.count == 5U);
    NbAxElement *tabListEl = controlRoots[0];
    NbAxElement *panelEl = controlRoots[1];
    NbAxElement *comboEl = controlRoots[2];
    NbAxElement *emptyComboEl = controlRoots[3];
    NbAxElement *listBoxEl = controlRoots[4];
    NSArray *tabChildren = [tabListEl accessibilityChildren];
    NSArray *optionChildren = [listBoxEl accessibilityChildren];
    assert(tabChildren.count == 2U && optionChildren.count == 2U);
    NbAxElement *tabAEl = tabChildren[0];
    NbAxElement *tabBEl = tabChildren[1];
    NbAxElement *optionAEl = optionChildren[0];
    NbAxElement *optionBEl = optionChildren[1];
    nb_test_expect_ax_notifications(ctx, posted, @[
        @[view, NSAccessibilityLayoutChangedNotification],
        @[listBoxEl, NSAccessibilitySelectedChildrenChangedNotification],
    ]);

    NSTabView *nativeTabView = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 120, 80)];
    for (NSString *label in @[@"First", @"Second"]) {
      NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:label];
      item.label = label;
      [nativeTabView addTabViewItem:item];
    }
    [nativeTabView selectTabViewItemAtIndex:0];
    NSArray *nativeTabs = [nativeTabView accessibilityTabs];
    assert(nativeTabs.count == 2U && [nativeTabView accessibilityValue] == nativeTabs[0]);
    assert([[tabListEl accessibilityRole] isEqualToString:NSAccessibilityTabGroupRole]);
    assert([[tabListEl accessibilityRole] isEqualToString:[nativeTabView accessibilityRole]]);
    for (NSUInteger i = 0; i < nativeTabs.count; i++) {
      NbAxElement *tab = tabChildren[i];
      id nativeTab = nativeTabs[i];
      // NSTabViewItem exposes its AX attributes through AppKit's informal protocol.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
      assert([[tab accessibilityRole] isEqualToString:[nativeTab accessibilityAttributeValue:NSAccessibilityRoleAttribute]]);
      assert([[tab accessibilitySubrole] isEqualToString:[nativeTab accessibilityAttributeValue:NSAccessibilitySubroleAttribute]]);
      assert([[tab accessibilityValue] isEqual:[nativeTab accessibilityAttributeValue:NSAccessibilityValueAttribute]]);
#pragma clang diagnostic pop
      assert([[tab accessibilityRole] isEqualToString:NSAccessibilityRadioButtonRole]);
      assert([[tab accessibilitySubrole] isEqualToString:NSAccessibilityTabButtonSubrole]);
      assert([[tab accessibilityValue] isEqualToNumber:@(i == 0U ? 1 : 0)]);
    }
    NSPopUpButton *nativePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 60, 20) pullsDown:NO];
    assert([[comboEl accessibilityRole] isEqualToString:NSAccessibilityPopUpButtonRole]);
    assert([[comboEl accessibilityRole] isEqualToString:[(id)nativePopup.cell accessibilityRole]]);
    assert([[panelEl accessibilityRole] isEqualToString:NSAccessibilityGroupRole]);
    assert([[listBoxEl accessibilityRole] isEqualToString:NSAccessibilityListRole]);
    assert([[optionAEl accessibilityRole] isEqualToString:NSAccessibilityStaticTextRole]);
    assert([[comboEl accessibilityTitle] isEqualToString:@"Color"]);
    assert([[comboEl accessibilityValue] isEqualToString:@"Red"]);
    assert([[emptyComboEl accessibilityValue] isEqualToString:@""]);
    assert([comboEl isAccessibilityExpanded] && ![emptyComboEl isAccessibilityExpanded]);
    assert([[optionAEl accessibilityValue] isEqualToString:@"Red"]);
    assert([[optionBEl accessibilityValue] isEqualToString:@"Azure"]);
    assert([optionAEl isAccessibilitySelected] && ![optionBEl isAccessibilitySelected]);
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionAEl]]);
    assert([tabListEl accessibilityValue] == tabAEl);
    assert([[tabListEl accessibilityTabs] isEqualToArray:tabChildren]);
    assert([[tabListEl accessibilityContents] isEqualToArray:@[panelEl]]);
    assert([[tabAEl accessibilityLinkedUIElements] isEqualToArray:@[panelEl]]);
    assert([tabBEl accessibilityLinkedUIElements].count == 0U);
    assert([panelEl accessibilityTitleUIElement] == tabAEl);
    assert([[comboEl accessibilityLinkedUIElements] isEqualToArray:@[listBoxEl]]);
    assert([panelEl accessibilityIndex] == NSNotFound && [listBoxEl accessibilityIndex] == NSNotFound);

    // 18. Bad v3 relationships leave the committed tree and notification queue untouched.
    {
      const struct {
        uint32_t source;
        int32_t target;
      } badLinks[] = {
          {PANEL, -2}, {PANEL, PANEL}, {PANEL, COMBO}, {PANEL, TAB_LIST}, {PANEL, TAB_B},
          {LIST_BOX, -2}, {LIST_BOX, LIST_BOX}, {LIST_BOX, OPTION_A}, {LIST_BOX, TAB_A}, {LIST_BOX, EMPTY_COMBO},
      };
      NSDictionary *publishedValues = ctx.axCommittedValues;
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      for (size_t i = 0; i < sizeof(badLinks) / sizeof(badLinks[0]); i++) {
        NbAxNodeRecord badControls[sizeof(controls) / sizeof(controls[0])];
        memcpy(badControls, controls, sizeof(controls));
        badControls[badLinks[i].source].row_index = badLinks[i].target;
        assert(nb_test_publish_nbax_v3(winH, axSerial, badControls, controlCount, controlPool) == 0);
        assert(ctx.axSnapshotRev == axSerial - 1U);
        assert([view accessibilityChildren] == controlRoots && ctx.axCommittedValues == publishedValues);
        assert(!panelEl.invalidated && [panelEl accessibilityTitleUIElement] == tabAEl);
        assert(!listBoxEl.invalidated && [[comboEl accessibilityLinkedUIElements] isEqualToArray:@[listBoxEl]]);
        assert(ctx.axPendingNotifications.count == 0U && g_nb_test_ax_notifications_posted == posted);
      }
      ctx.inLiveResize = NO;
    }

    // 19. Each v3 role advertises its own selectors, including actions on writable ComboBoxes.
    NSArray<NbAxElement *> *controlEls = @[tabListEl, tabAEl, tabBEl, panelEl, comboEl, emptyComboEl, listBoxEl, optionAEl, optionBEl];
    assert(controlEls.count == controlCount);
    for (NSUInteger i = 0; i < controlEls.count; i++) {
      nb_test_assert_v3_selectors(controlEls[i], controls[i].role, i == COMBO || i == EMPTY_COMBO);
    }

    // 20. Both surviving tabs and their TabList notify once. Relinking also changes layout.
    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[TAB_A].flags &= ~selected;
    controls[TAB_B].flags |= selected;
    controls[PANEL].row_index = TAB_B;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([tabListEl accessibilityValue] == tabBEl && [panelEl accessibilityTitleUIElement] == tabBEl);
    assert([tabAEl accessibilityLinkedUIElements].count == 0U);
    assert([[tabBEl accessibilityLinkedUIElements] isEqualToArray:@[panelEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[
        @[tabAEl, NSAccessibilityValueChangedNotification],
        @[tabBEl, NSAccessibilityValueChangedNotification],
        @[tabListEl, NSAccessibilityValueChangedNotification],
        @[view, NSAccessibilityLayoutChangedNotification],
    ]);

    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[PANEL].row_index = -1;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([panelEl accessibilityTitleUIElement] == nil && [tabListEl accessibilityContents].count == 0U);
    nb_test_expect_ax_notifications(ctx, posted, @[@[view, NSAccessibilityLayoutChangedNotification]]);

    posted = g_nb_test_ax_notifications_posted;
    controls[TAB_B].flags &= ~selected;
    controls[TAB_A].flags |= selected;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert(g_nb_test_ax_notifications_posted == posted + 3);

    // 21. A relation-only change posts LayoutChanged. Each EXPANDED flip posts AXExpandedChanged.
    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[LIST_BOX].row_index = -1;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([comboEl accessibilityLinkedUIElements].count == 0U);
    nb_test_expect_ax_notifications(ctx, posted, @[@[view, NSAccessibilityLayoutChangedNotification]]);
    for (NSInteger state = 0; state <= 1; state++) {
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      controls[COMBO].flags ^= expanded;
      assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
      assert([comboEl isAccessibilityExpanded] == (state == 1));
      nb_test_expect_ax_notifications(ctx, posted, @[@[comboEl, @"AXExpandedChanged"]]);
    }

    // 22. A change to the reported option IDs notifies the ListBox once per frame.
    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[OPTION_A].flags &= ~selected;
    controls[OPTION_B].flags |= selected;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionBEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[@[listBoxEl, NSAccessibilitySelectedChildrenChangedNotification]]);

    posted = g_nb_test_ax_notifications_posted;
    controls[OPTION_B].flags &= ~selected;
    controls[OPTION_A].flags |= selected;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionAEl]]);
    assert(g_nb_test_ax_notifications_posted == posted + 1);

    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[OPTION_B].flags |= active;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([optionAEl isAccessibilitySelected] && ![optionBEl isAccessibilitySelected]);
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionBEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[@[listBoxEl, NSAccessibilitySelectedChildrenChangedNotification]]);

    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[OPTION_B].flags &= ~active;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionAEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[@[listBoxEl, NSAccessibilitySelectedChildrenChangedNotification]]);

    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controlCount++;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    NbAxElement *optionCEl = [listBoxEl accessibilityChildren][2];
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionCEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[
        @[listBoxEl, NSAccessibilitySelectedChildrenChangedNotification],
        @[view, NSAccessibilityLayoutChangedNotification],
    ]);

    posted = g_nb_test_ax_notifications_posted;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert(g_nb_test_ax_notifications_posted == posted);

    // 23. Reverse actions carry explicit target state and reject ineligible elements.
    assert([comboEl isAccessibilityExpanded]);
    [comboEl setAccessibilityExpanded:YES];
    nb_test_expect_ax_action(appH, 4U, controls[COMBO].packed_id);
    [comboEl setAccessibilityExpanded:NO];
    nb_test_expect_ax_action(appH, 5U, controls[COMBO].packed_id);
    assert([comboEl accessibilityPerformShowMenu] == YES);
    nb_test_expect_ax_action(appH, 4U, controls[COMBO].packed_id);
    assert(![emptyComboEl isAccessibilityExpanded]);
    [emptyComboEl setAccessibilityExpanded:NO];
    nb_test_expect_ax_action(appH, 5U, controls[EMPTY_COMBO].packed_id);

    assert([tabAEl accessibilityPerformPress] == YES);
    nb_test_expect_ax_action(appH, NB_AX_ACTION_PRESS, controls[TAB_A].packed_id);
    assert([comboEl accessibilityPerformPress] == YES);
    nb_test_expect_ax_action(appH, NB_AX_ACTION_PRESS, controls[COMBO].packed_id);
    assert([optionAEl accessibilityPerformPress] == YES);
    nb_test_expect_ax_action(appH, NB_AX_ACTION_PRESS, controls[OPTION_A].packed_id);

    [tabAEl setAccessibilityExpanded:YES];
    [tabAEl setAccessibilityExpanded:NO];
    assert([tabAEl accessibilityPerformShowMenu] == NO);
    assert(nb_host_peek_dispatch(appH, 0, entries, 8) == 0 && app.axActions.count == 0U);

    const uint32_t readOnlyFlags = controls[COMBO].flags & ~(pressFlags | NB_AX_NODE_FLAG_FOCUSABLE);
    const uint32_t ineligibleActionFlags[] = {enabled, NB_AX_NODE_FLAG_PRESS, 0U};
    for (size_t i = 0; i < sizeof(ineligibleActionFlags) / sizeof(ineligibleActionFlags[0]); i++) {
      controls[COMBO].flags = readOnlyFlags | ineligibleActionFlags[i];
      assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
      nb_test_assert_v3_selectors(comboEl, NB_AX_ROLE_COMBO_BOX, NO);
      assert([comboEl isAccessibilityExpanded]);
      [comboEl setAccessibilityExpanded:YES];
      [comboEl setAccessibilityExpanded:NO];
      assert([comboEl accessibilityPerformShowMenu] == NO);
      assert(nb_host_peek_dispatch(appH, 0, entries, 8) == 0 && app.axActions.count == 0U);
    }

    // 24. Replacing the selected Tab changes the surviving TabList's reported value.
    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    assert([tabListEl accessibilityValue] == tabAEl);
    controls[TAB_A].packed_id = 911ULL;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([view accessibilityChildren][0] == tabListEl && tabAEl.invalidated);
    NbAxElement *replacementTabEl = [tabListEl accessibilityChildren][0];
    assert(replacementTabEl.packedId == 911ULL && [tabListEl accessibilityValue] == replacementTabEl);
    nb_test_expect_ax_notifications(ctx, posted, @[
        @[tabListEl, NSAccessibilityValueChangedNotification],
        @[view, NSAccessibilityLayoutChangedNotification],
    ]);

    // 25. Removing the active option reports the surviving selection. Giving that same
    // option ACTIVE preserves the reported ID across the flag change and the next frame.
    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionCEl]]);
    controlCount--;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert(optionCEl.invalidated && [[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionAEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[
        @[listBoxEl, NSAccessibilitySelectedChildrenChangedNotification],
        @[view, NSAccessibilityLayoutChangedNotification],
    ]);

    posted = g_nb_test_ax_notifications_posted;
    controls[OPTION_A].flags |= active;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert([[listBoxEl accessibilitySelectedChildren] isEqualToArray:@[optionAEl]]);
    assert(g_nb_test_ax_notifications_posted == posted);
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    assert(g_nb_test_ax_notifications_posted == posted);

    // 26. A new ListBox announces its active option; a new TabList relies on layout.
    posted = g_nb_test_ax_notifications_posted;
    ctx.inLiveResize = YES;
    controls[TAB_LIST].packed_id = 912ULL;
    controls[TAB_A].packed_id = 913ULL;
    controls[LIST_BOX].packed_id = 914ULL;
    controls[OPTION_A].flags &= ~active;
    controlCount++;
    assert(nb_test_publish_nbax_v3(winH, axSerial++, controls, controlCount, controlPool) == 1);
    NSArray *newControlRoots = [view accessibilityChildren];
    NbAxElement *newTabListEl = newControlRoots[0];
    NbAxElement *newListBoxEl = newControlRoots[4];
    assert(tabListEl.invalidated && listBoxEl.invalidated);
    assert([newTabListEl accessibilityValue] == [newTabListEl accessibilityChildren][0]);
    NbAxElement *activeOnlyEl = [newListBoxEl accessibilityChildren][2];
    assert(![activeOnlyEl isAccessibilitySelected]);
    assert([[newListBoxEl accessibilitySelectedChildren] isEqualToArray:@[activeOnlyEl]]);
    nb_test_expect_ax_notifications(ctx, posted, @[
        @[newListBoxEl, NSAccessibilitySelectedChildrenChangedNotification],
        @[view, NSAccessibilityLayoutChangedNotification],
    ]);

    // 27. All four NBAX versions accept empty trees.
    uint32_t emptySerial = axSerial++;
    assert(nb_test_publish_nbax_v3(winH, emptySerial, NULL, 0U, nil) == 1);
    assert([view accessibilityChildren].count == 0U);
    emptySerial = axSerial++;
    NSData *emptyV2 = nb_test_build_nbax_version(NB_AX_VERSION_V7, emptySerial, -1, emptySerial, NULL, 0U, nil);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)emptyV2.bytes, (int32_t)emptyV2.length) == 1);
    assert([view accessibilityChildren].count == 0U);
    emptySerial = axSerial++;
    NSData *emptyV1 = nb_test_build_nbax(emptySerial, -1, emptySerial, NULL, 0U, nil);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)emptyV1.bytes, (int32_t)emptyV1.length) == 1);
    assert([view accessibilityChildren].count == 0U);
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, NULL, 0U, nil, 0);
    assert([view accessibilityChildren].count == 0U);

    uint32_t axCaps = NB_SHELLCAP_NBAX_V7;






    assert((nb_host_shell_caps(appH) & axCaps) == axCaps);
    uint32_t versions[6] = {0};
    assert(nb_host_protocol_versions(versions) == 1);
    for (size_t i = 0; i < sizeof(versions) / sizeof(versions[0]); i++) {
      assert(versions[i] == 1U);
    }

    // 29. v3 → v4 → v3 adds and removes overlays while preserving legacy roles and links.
    {
      enum {
        DIALOG_NODE = 9,
        TAB_LIST_NODE = NB_AX_ROLE_TAB_LIST - 1U,
        TAB_NODE = NB_AX_ROLE_TAB - 1U,
        PANEL_NODE = NB_AX_ROLE_TAB_PANEL - 1U,
        COMBO_NODE = NB_AX_ROLE_COMBO_BOX - 1U,
        LIST_BOX_NODE = NB_AX_ROLE_LIST_BOX - 1U,
        TAB_TIP = NB_AX_ROLE_TOOLTIP - 1U,
        STATUS_NODE = NB_AX_ROLE_STATUS - 1U,
        MODAL_NODE = NB_AX_ROLE_MODAL_DIALOG - 1U,
        COMBO_TIP, UNOWNED_TIP, OVERLAY_NODE_COUNT,
      };
      NbAxNodeRecord overlays[OVERLAY_NODE_COUNT];
      for (uint32_t role = 1U; role <= NB_AX_ROLE_MAX_V4; role++) {
        overlays[role - 1U] = nb_test_make_rec(1000ULL + role, -1, role, 0, 0, 20, 20, enabled);
      }
      overlays[TAB_NODE].parent_idx = TAB_LIST_NODE;
      overlays[TAB_NODE].flags |= selected;
      overlays[PANEL_NODE].row_index = TAB_NODE;
      overlays[COMBO_NODE].flags |= expanded | NB_AX_NODE_FLAG_PRESS;
      overlays[LIST_BOX_NODE].row_index = COMBO_NODE;
      overlays[COMBO_TIP] = nb_test_make_rec(1024ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 0, 20, 20, enabled);
      overlays[UNOWNED_TIP] = nb_test_make_rec(1025ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 0, 20, 20, 0U);
      overlays[TAB_TIP].row_index = TAB_NODE;
      overlays[COMBO_TIP].row_index = COMBO_NODE;
      NSMutableData *overlayPool = [NSMutableData data];
      overlays[DIALOG_NODE].label_off = nb_test_pool_append_str(overlayPool, @"Inspector", &overlays[DIALOG_NODE].label_cu);
      overlays[TAB_TIP].label_off = nb_test_pool_append_str(overlayPool, @"Open files", &overlays[TAB_TIP].label_cu);
      overlays[COMBO_TIP].label_off = nb_test_pool_append_str(overlayPool, @"Pick a color", &overlays[COMBO_TIP].label_cu);
      overlays[STATUS_NODE].label_off = nb_test_pool_append_str(overlayPool, @"Ready", &overlays[STATUS_NODE].label_cu);
      overlays[MODAL_NODE].label_off = nb_test_pool_append_str(overlayPool, @"Confirm save", &overlays[MODAL_NODE].label_cu);

      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, overlays, NB_AX_ROLE_MAX_V3, overlayPool, 1);
      NbAxElement *tab = ctx.axElementsById[@(overlays[TAB_NODE].packed_id)];
      NbAxElement *combo = ctx.axElementsById[@(overlays[COMBO_NODE].packed_id)];
      NbAxElement *dialog = ctx.axElementsById[@(overlays[DIALOG_NODE].packed_id)];
      assert([tab accessibilityHelp] == nil && [combo accessibilityHelp] == nil);
      BOOL tabHelpAllowed = [tab isAccessibilitySelectorAllowed:@selector(accessibilityHelp)];
      BOOL comboHelpAllowed = [combo isAccessibilitySelectorAllowed:@selector(accessibilityHelp)];
      nb_test_expect_overlay_attributes(dialog, @"Inspector", NSAccessibilityDialogSubrole, @"dialog");
      assert(![dialog isAccessibilityModal]);
      assert(![dialog isAccessibilitySelectorAllowed:@selector(isAccessibilityModal)]);

      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, overlays, OVERLAY_NODE_COUNT, overlayPool, 1);
      assert(ctx.axLastAnnouncement == 0U); // A baseline snapshot has no live announcement.
      NbAxElement *tip = ctx.axElementsById[@(overlays[TAB_TIP].packed_id)];
      NbAxElement *comboTip = ctx.axElementsById[@(overlays[COMBO_TIP].packed_id)];
      NbAxElement *unownedTip = ctx.axElementsById[@(overlays[UNOWNED_TIP].packed_id)];
      NbAxElement *status = ctx.axElementsById[@(overlays[STATUS_NODE].packed_id)];
      NbAxElement *modal = ctx.axElementsById[@(overlays[MODAL_NODE].packed_id)];
      nb_test_expect_overlay_attributes(tip, @"Open files", @"AXUserInterfaceTooltip", @"tooltip");
      nb_test_expect_overlay_attributes(comboTip, @"Pick a color", @"AXUserInterfaceTooltip", @"tooltip");
      nb_test_expect_overlay_attributes(status, @"Ready", @"AXApplicationStatus", @"status");
      nb_test_expect_overlay_attributes(modal, @"Confirm save", NSAccessibilityDialogSubrole, @"dialog");
      nb_test_expect_overlay_attributes(dialog, @"Inspector", NSAccessibilityDialogSubrole, @"dialog");
      assert([[tab accessibilityHelp] isEqualToString:@"Open files"]);
      assert([[combo accessibilityHelp] isEqualToString:@"Pick a color"]);
      for (NbAxElement *tooltip in @[tip, comboTip, unownedTip]) {
        assert([tooltip accessibilityIndex] == NSNotFound);
      }
      NbAxElement *tabList = ctx.axElementsById[@(overlays[TAB_LIST_NODE].packed_id)];
      NbAxElement *panel = ctx.axElementsById[@(overlays[PANEL_NODE].packed_id)];
      NbAxElement *listBox = ctx.axElementsById[@(overlays[LIST_BOX_NODE].packed_id)];
      assert([[tab accessibilityLinkedUIElements] isEqualToArray:@[panel]]);
      assert([[combo accessibilityLinkedUIElements] isEqualToArray:@[listBox]]);
      assert([[tabList accessibilityContents] isEqualToArray:@[panel]]);
      for (uint32_t role = 1U; role <= NB_AX_ROLE_MAX_V4; role++) {
        NbAxElement *el = ctx.axElementsById[@(overlays[role - 1U].packed_id)];
        assert(el != nil && [el isAccessibilityElement]);
        assert([el isAccessibilityModal] == (role == NB_AX_ROLE_MODAL_DIALOG));
        assert([el isAccessibilitySelectorAllowed:@selector(isAccessibilityModal)] == (role == NB_AX_ROLE_MODAL_DIALOG));
        BOOL hasTooltip = role == NB_AX_ROLE_TAB || role == NB_AX_ROLE_COMBO_BOX;
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityHelp)] ==
               (hasTooltip || nb_test_super_allows_help(el)));
        if (!hasTooltip) assert([el accessibilityHelp] == nil);
        nb_test_assert_v3_selectors(el, role, role == NB_AX_ROLE_COMBO_BOX);
      }

      overlays[TAB_TIP].flags = overlays[STATUS_NODE].flags = overlays[MODAL_NODE].flags = 0U;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, overlays, OVERLAY_NODE_COUNT, overlayPool, 0);
      assert(![tip isAccessibilityEnabled] && ![status isAccessibilityEnabled] && ![modal isAccessibilityEnabled]);
      assert([modal isAccessibilityModal] && [[tab accessibilityHelp] isEqualToString:@"Open files"]);

      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, overlays, NB_AX_ROLE_MAX_V3, overlayPool, 1);
      assert(!tab.invalidated && !combo.invalidated && !dialog.invalidated);
      assert([tab accessibilityHelp] == nil && [combo accessibilityHelp] == nil);
      assert([tab isAccessibilitySelectorAllowed:@selector(accessibilityHelp)] == tabHelpAllowed);
      assert([combo isAccessibilitySelectorAllowed:@selector(accessibilityHelp)] == comboHelpAllowed);
      assert(tip.invalidated && comboTip.invalidated && unownedTip.invalidated && status.invalidated);
      assert(modal.invalidated && ![modal isAccessibilityElement] && ![modal isAccessibilityModal]);
      assert(ctx.axElementsById[@(overlays[MODAL_NODE].packed_id)] == nil);
    }

    // 30. Status announces once per new ID or text, with the normal layout and title notifications.
    enum { STATUS_VALUE_FIELD, STATUS_ONLY, STATUS_RECORD_COUNT };
    NbAxNodeRecord statusRecords[] = {
        nb_test_make_rec(1101ULL, -1, 3U, 0, 0, 80, 20, enabled | (NB_AX_VALUE_MODE_INLINE << 4)),
        nb_test_make_rec(1102ULL, -1, NB_AX_ROLE_STATUS, 0, 20, 80, 20, enabled),
    };
    NSMutableData *statusPool = [NSMutableData data];
    NbAxNodeRecord *valueField = &statusRecords[STATUS_VALUE_FIELD];
    NbAxNodeRecord *statusRecord = &statusRecords[STATUS_ONLY];
    valueField->value_off = nb_test_pool_append_str(statusPool, @"Saved draft", &valueField->value_cu);
    valueField->value_total_cu = valueField->value_cu;
    statusRecord->label_off = nb_test_pool_append_str(statusPool, @"Saving", &statusRecord->label_cu);
    statusRecord->row_count = 1;
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 2);
    NSDictionary *savingAnnouncement = g_nb_test_last_ax_announcement;
    assert([savingAnnouncement isEqualToDictionary:nb_test_announcement_info(@"Saving")]);
      assert(ctx.axLastAnnouncement == 1U);

    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
    assert(g_nb_test_last_ax_announcement == savingAnnouncement);

    statusRecord->packed_id = 1103ULL;
    statusRecord->row_count = 2;
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 2);
    assert(g_nb_test_last_ax_announcement != savingAnnouncement);
    assert([g_nb_test_last_ax_announcement isEqualToDictionary:savingAnnouncement]);
      assert(ctx.axLastAnnouncement == 2U);

    statusRecord->label_off = nb_test_pool_append_str(statusPool, @"Saved", &statusRecord->label_cu);
    statusRecord->row_count = 3;
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 2);
    NSDictionary *savedAnnouncement = g_nb_test_last_ax_announcement;
    assert([savedAnnouncement isEqualToDictionary:nb_test_announcement_info(@"Saved")]);
      assert(ctx.axLastAnnouncement == 3U);
    assert([ctx.axCommittedValues[@(valueField->packed_id)] isEqualToString:@"Saved draft"]);

    // 31. Older versions and forbidden overlay flags leave the published snapshot untouched.
    {
      const uint32_t badFlags[] = {
          NB_AX_NODE_FLAG_FOCUSED, NB_AX_NODE_FLAG_PRESS, NB_AX_NODE_FLAG_SETTABLE,
          NB_AX_NODE_FLAG_FOCUSABLE, NB_AX_NODE_FLAG_CHECKED, NB_AX_NODE_FLAG_SELECTED,
          NB_AX_NODE_FLAG_EXPANDED, NB_AX_NODE_FLAG_ACTIVE,
          NB_AX_VALUE_MODE_INLINE << 4, NB_AX_VALUE_MODE_UNCHANGED << 4, NB_AX_VALUE_MODE_EXTERNAL << 4,
      };
      const uint16_t stagedValue[] = {'N', 'e', 'w'};
      const uint32_t stagedCu = sizeof(stagedValue) / sizeof(stagedValue[0]);
      assert(nb_host_window_ax_stage_value_chunk(
          winH, axSerial, valueField->packed_id, 0U, stagedValue, stagedCu, stagedCu) == 1);
      for (uint32_t role = NB_AX_ROLE_TOOLTIP; role <= NB_AX_ROLE_MODAL_DIALOG; role++) {
        NbAxNodeRecord bad = *valueField;
        bad.role = role;
        bad.flags = enabled;
        bad.value_off = bad.value_cu = bad.value_total_cu = 0U;
        bad.label_off = statusRecord->label_off;
        bad.label_cu = statusRecord->label_cu;
        for (uint16_t version = NB_AX_VERSION; version <= NB_AX_VERSION_V3; version++) {
          NSData *pkt = nb_test_build_nbax_version(version, axSerial, -1, axSerial, &bad, 1U, statusPool);
          nb_test_expect_rejected_snapshot(winH, ctx, pkt);
        }
        for (size_t i = 0; i < sizeof(badFlags) / sizeof(badFlags[0]); i++) {
          NbAxNodeRecord flagged = bad;
          flagged.flags |= badFlags[i];
          int32_t focused = badFlags[i] == NB_AX_NODE_FLAG_FOCUSED ? 0 : -1;
          // Supply valid value data so the flag check is the only rejection reason.
          uint32_t mode = (badFlags[i] >> 4) & 3U;
          if (mode == NB_AX_VALUE_MODE_INLINE) {
            flagged.value_off = valueField->value_off;
            flagged.value_cu = flagged.value_total_cu = valueField->value_cu;
          } else if (mode == NB_AX_VALUE_MODE_UNCHANGED) {
            flagged.value_total_cu = valueField->value_total_cu;
          } else if (mode == NB_AX_VALUE_MODE_EXTERNAL) {
            flagged.value_total_cu = stagedCu;
          }
          NSData *pkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, axSerial, focused, axSerial, &flagged, 1U, statusPool);
          nb_test_expect_rejected_snapshot(winH, ctx, pkt);
        }
      }
    }

    // 32. Tooltips on overlay roles or later nodes reject atomically.
    {
      NbAxNodeRecord owner = nb_test_make_rec(1201ULL, -1, 2U, 0, 0, 20, 20, enabled);
      NbAxNodeRecord firstTip = nb_test_make_rec(1202ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 0, 20, 20, enabled);
      NbAxNodeRecord secondTip = nb_test_make_rec(1203ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 0, 20, 20, enabled);
      secondTip.row_index = 0;
      for (uint32_t role = NB_AX_ROLE_TOOLTIP; role <= NB_AX_ROLE_MODAL_DIALOG; role++) {
        owner.role = role;
        NbAxNodeRecord bad[] = {owner, secondTip};
        NSData *pkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, 2U, nil);
        nb_test_expect_rejected_snapshot(winH, ctx, pkt);
      }
      owner.role = 2U;
      NbAxNodeRecord forwardLink[] = {firstTip, owner};
      forwardLink[0].row_index = 1;
      NSData *pkt = nb_test_build_nbax_version(NB_AX_VERSION_V7, axSerial, -1, axSerial, forwardLink, 2U, nil);
      nb_test_expect_rejected_snapshot(winH, ctx, pkt);
    }

    // 33. Hiding a status or resetting an inactive window preserves announcement history.
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, 1U, statusPool, 1);
    assert(ctx.axElementsById[@(statusRecord->packed_id)] == nil);
      assert(ctx.axLastAnnouncement == 3U);
    assert(g_nb_test_last_ax_announcement == savedAnnouncement);
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 1);
    savedAnnouncement = g_nb_test_last_ax_announcement;

    NbAxNodeRecord savedStatus = *statusRecord;
    statusRecord->label_off = statusRecord->label_cu = 0U;
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 1);
    // An empty label keeps the last real announcement, so restoring the same id and text is silent.
      assert(ctx.axLastAnnouncement == 3U);

    assert(g_nb_test_last_ax_announcement == savedAnnouncement);

    *statusRecord = savedStatus;
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 1);
    savedAnnouncement = g_nb_test_last_ax_announcement;

    assert([view accessibilityChildren].count == STATUS_RECORD_COUNT);
    posted = g_nb_test_ax_notifications_posted;
    assert(nb_host_window_ax_check_inactivity(winH, ctx.axLastQueryNs + 30000000000ULL) == 1);
    assert(g_nb_test_ax_notifications_posted == posted && g_nb_test_last_ax_announcement == savedAnnouncement);
    assert(ctx.axSnapshotRev == 0U && nb_host_window_ax_is_active(winH) == 0);
      assert(ctx.axLastAnnouncement == 3U);
    assert([view accessibilityChildren].count == 0U);
    nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 1);
    savedAnnouncement = g_nb_test_last_ax_announcement;

    // 34. Live resize queues no announcement; the flush compares the latest committed status with
    // the last real announcement.
    {
      NbAxElement *status = ctx.axElementsById[@(statusRecord->packed_id)];
      NSArray *titlePair = @[status, NSAccessibilityTitleChangedNotification];
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
    statusRecord->row_count = 4;
      statusRecord->label_off = nb_test_pool_append_str(statusPool, @"Syncing", &statusRecord->label_cu);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      assert([ctx.axPendingNotifications isEqualToArray:(@[titlePair])]);
    statusRecord->row_count = 5;
      statusRecord->label_off = nb_test_pool_append_str(statusPool, @"Synced", &statusRecord->label_cu);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      assert([ctx.axPendingNotifications isEqualToArray:(@[titlePair])]);
      assert(g_nb_test_last_ax_announcement == savedAnnouncement);
      assert(ctx.axLastAnnouncement == 3U);
      ctx.inLiveResize = NO;
      nb_ax_flush_deferred_notifications(ctx);
      assert(g_nb_test_ax_notifications_posted == posted + 2 && ctx.axPendingNotifications.count == 0U);
      assert([g_nb_test_last_ax_announcement isEqualToDictionary:nb_test_announcement_info(@"Synced")]);
      assert(ctx.axLastAnnouncement == 5U);
      NSDictionary *syncedAnnouncement = g_nb_test_last_ax_announcement;
      nb_ax_flush_deferred_notifications(ctx);
      assert(g_nb_test_ax_notifications_posted == posted + 2);
      NbAxNodeRecord synced = *statusRecord;

      // A -> [B, A]: back to the announced status before the flush, so nothing is replayed.
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
    statusRecord->row_count = 6;
      statusRecord->label_off = nb_test_pool_append_str(statusPool, @"Offline", &statusRecord->label_cu);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      *statusRecord = synced;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      ctx.inLiveResize = NO;
      nb_ax_flush_deferred_notifications(ctx);
      assert(g_nb_test_ax_notifications_posted == posted + 1);
      assert(g_nb_test_last_ax_announcement == syncedAnnouncement);

      // Saving -> empty tree: the hidden status cancels the pending toast and keeps the record.
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
    statusRecord->row_count = 7;
      statusRecord->label_off = nb_test_pool_append_str(statusPool, @"Saving", &statusRecord->label_cu);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, NULL, 0U, nil, 0);
      ctx.inLiveResize = NO;
      nb_ax_flush_deferred_notifications(ctx);
      assert(g_nb_test_ax_notifications_posted == posted + 1); // LayoutChanged only
      assert(g_nb_test_last_ax_announcement == syncedAnnouncement);
      assert(ctx.axLastAnnouncement == 5U);

      *statusRecord = synced;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 1);
      syncedAnnouncement = g_nb_test_last_ax_announcement;

      // Empty label during the resize, then the same id and text again: still silent.
      status = ctx.axElementsById[@(statusRecord->packed_id)];
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      statusRecord->label_off = statusRecord->label_cu = 0U;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      *statusRecord = synced;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, statusRecords, STATUS_RECORD_COUNT, statusPool, 0);
      assert([ctx.axPendingNotifications isEqualToArray:(@[@[status, NSAccessibilityTitleChangedNotification]])]);
      ctx.inLiveResize = NO;
      nb_ax_flush_deferred_notifications(ctx);
      assert(g_nb_test_ax_notifications_posted == posted + 1);
      assert(g_nb_test_last_ax_announcement == syncedAnnouncement);
      assert(ctx.axLastAnnouncement == 5U);
    }

    // 35. Duplicate tooltips and statuses are accepted; the first in packet order wins.
    {
      NSMutableData *dupPool = [NSMutableData data];
      NbAxNodeRecord dup[5];
      dup[0] = nb_test_make_rec(1301ULL, -1, 2U, 0, 0, 20, 20, enabled);
      dup[0].label_off = nb_test_pool_append_str(dupPool, @"Owner", &dup[0].label_cu);
      dup[1] = nb_test_make_rec(1302ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 20, 20, 20, enabled);
      dup[1].row_index = 0;
      dup[1].label_off = nb_test_pool_append_str(dupPool, @"First tip", &dup[1].label_cu);
      dup[2] = nb_test_make_rec(1303ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 40, 20, 20, enabled);
      dup[2].row_index = 0;
      dup[2].label_off = nb_test_pool_append_str(dupPool, @"Second tip", &dup[2].label_cu);
      dup[3] = nb_test_make_rec(1304ULL, -1, NB_AX_ROLE_STATUS, 0, 60, 20, 20, enabled);
      dup[3].label_off = nb_test_pool_append_str(dupPool, @"Alpha", &dup[3].label_cu);
      dup[4] = nb_test_make_rec(1305ULL, -1, NB_AX_ROLE_STATUS, 0, 80, 20, 20, enabled);
      dup[4].label_off = nb_test_pool_append_str(dupPool, @"Beta", &dup[4].label_cu);
      dup[3].row_count = 6; dup[4].row_count = 7;

      // Layout change followed by both announcements in tree order.
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, dup, 5U, dupPool, 3);
      assert([view accessibilityChildren].count == 5U);
      NbAxElement *dupOwner = ctx.axElementsById[@(1301ULL)];
      NbAxElement *secondTipEl = ctx.axElementsById[@(1303ULL)];
      assert(secondTipEl != nil && !secondTipEl.invalidated);
      assert([[dupOwner accessibilityHelp] isEqualToString:@"First tip"]);
      assert([dupOwner isAccessibilitySelectorAllowed:@selector(accessibilityHelp)]);
      assert([secondTipEl accessibilityIndex] == NSNotFound);
      assert([g_nb_test_last_ax_announcement isEqualToDictionary:nb_test_announcement_info(@"Beta")]);
      assert(ctx.axLastAnnouncement == 7U);

      // Dropping the first tooltip hands AXHelp to the remaining one; the first status is unchanged.
      NbAxNodeRecord withoutFirstTip[] = {dup[0], dup[2], dup[3], dup[4]};
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, withoutFirstTip, 4U, dupPool, 1);
      assert([[dupOwner accessibilityHelp] isEqualToString:@"Second tip"]);
      assert(ctx.axLastAnnouncement == 7U);

      // Reordering alone does not announce either status.
      NbAxNodeRecord reordered[] = {dup[0], dup[2], dup[4], dup[3]};
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, reordered, 4U, dupPool, 1);
      assert([g_nb_test_last_ax_announcement isEqualToDictionary:nb_test_announcement_info(@"Beta")]);
      assert(ctx.axLastAnnouncement == 7U);
      reordered[3].label_off = nb_test_pool_append_str(dupPool, @"Second", &reordered[3].label_cu);
      reordered[3].row_count = 8;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, reordered, 4U, dupPool, 2);
      assert([g_nb_test_last_ax_announcement isEqualToDictionary:nb_test_announcement_info(@"Second")]);
      reordered[2].label_off = nb_test_pool_append_str(dupPool, @"New first", &reordered[2].label_cu);
      reordered[2].row_count = 9;
      reordered[3].label_off = nb_test_pool_append_str(dupPool, @"New second", &reordered[3].label_cu);
      reordered[3].row_count = 10;
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, reordered, 4U, dupPool, 4);
      assert([g_nb_test_last_ax_announcement isEqualToDictionary:nb_test_announcement_info(@"New second")]);
      for (int frame = 0; frame < 30; ++frame)
        nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, reordered, 4U, dupPool, 0);
    }

    {
      enum { FIELD, TIP, ERROR, DUPLICATE_ERROR, LATER_FIELD, ERROR_RECORD_COUNT };
      const uint32_t invalid = NB_AX_NODE_FLAG_INVALID;
      NSMutableData *errorPool = [NSMutableData data];
      NbAxNodeRecord records[ERROR_RECORD_COUNT];
      records[FIELD] = nb_test_make_rec(1401ULL, -1, NB_AX_ROLE_TEXT_FIELD, 0, 0, 80, 20,
                                       enabled | invalid | (NB_AX_VALUE_MODE_INLINE << 4));
      records[FIELD].value_off = nb_test_pool_append_str(errorPool, @"2026", &records[FIELD].value_cu);
      records[FIELD].value_total_cu = records[FIELD].value_cu;
      records[TIP] = nb_test_make_rec(1402ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 20, 80, 20, enabled);
      records[TIP].row_index = FIELD;
      records[TIP].label_off = nb_test_pool_append_str(errorPool, @"Use YYYY-MM-DD.", &records[TIP].label_cu);
      records[ERROR] = nb_test_make_rec(1403ULL, -1, NB_AX_ROLE_ERROR_MESSAGE, 0, 40, 80, 20, enabled);
      records[ERROR].row_index = FIELD;
      records[ERROR].label_off = nb_test_pool_append_str(errorPool, @"Date is incomplete.", &records[ERROR].label_cu);
      records[DUPLICATE_ERROR] = nb_test_make_rec(1404ULL, -1, NB_AX_ROLE_ERROR_MESSAGE, 0, 60, 80, 20, enabled);
      records[DUPLICATE_ERROR].row_index = FIELD;
      records[DUPLICATE_ERROR].label_off =
          nb_test_pool_append_str(errorPool, @"Enter a complete date.", &records[DUPLICATE_ERROR].label_cu);
      records[LATER_FIELD] = nb_test_make_rec(1405ULL, -1, NB_AX_ROLE_TEXT_AREA, 0, 80, 80, 20, enabled | invalid);

      // 36. Malformed v5 packets leave the published tree, values, and notifications intact.
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, records, ERROR_RECORD_COUNT, errorPool, 1);
      NbAxElement *field = ctx.axElementsById[@(records[FIELD].packed_id)];
      NbAxElement *error = ctx.axElementsById[@(records[ERROR].packed_id)];
      NbAxElement *duplicate = ctx.axElementsById[@(records[DUPLICATE_ERROR].packed_id)];
      NbAxElement *laterField = ctx.axElementsById[@(records[LATER_FIELD].packed_id)];
      assert(field != nil && error != nil && duplicate != nil && laterField != nil);
      assert(field.axErrorMessage == error);

      const int32_t badOwners[] = {-2, TIP, ERROR, LATER_FIELD, ERROR_RECORD_COUNT};
      for (size_t i = 0; i < sizeof(badOwners) / sizeof(badOwners[0]); i++) {
        NbAxNodeRecord bad[ERROR_RECORD_COUNT];
        memcpy(bad, records, sizeof(bad));
        bad[ERROR].row_index = badOwners[i];
        NSData *pkt = nb_test_build_nbax_version(
            NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, ERROR_RECORD_COUNT, errorPool);
        nb_test_expect_rejected_snapshot(winH, ctx, pkt);
      }

      NbAxNodeRecord bad[ERROR_RECORD_COUNT];
      memcpy(bad, records, sizeof(bad));
      bad[FIELD].flags &= ~invalid;
      nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
          NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, ERROR_RECORD_COUNT, errorPool));
      memcpy(bad, records, sizeof(bad));
      bad[FIELD].role = 5U; // StaticText cannot carry INVALID.
      nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
          NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, ERROR_RECORD_COUNT, errorPool));
      memcpy(bad, records, sizeof(bad));
      bad[ERROR].role = 25U;
      nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
          NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, ERROR_RECORD_COUNT, errorPool));
      nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
          8U, axSerial, -1, axSerial, records, ERROR_RECORD_COUNT, errorPool));

      // Isolate the v5-only bit and role from the rest of the v5 packet.
      for (uint16_t version = NB_AX_VERSION_V3; version <= NB_AX_VERSION_V4; version++) {
        nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
            version, axSerial, -1, axSerial, &records[FIELD], 1U, errorPool));
      }
      NbAxNodeRecord unowned = records[ERROR];
      unowned.row_index = -1;
      nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
          NB_AX_VERSION_V4, axSerial, -1, axSerial, &unowned, 1U, errorPool));

      for (uint32_t bit = 1U; bit <= 12U; bit++) {
        NbAxNodeRecord flagged = unowned;
        uint32_t flag = 1U << bit;
        flagged.flags |= flag;
        int32_t focusedIdx = flag == NB_AX_NODE_FLAG_FOCUSED ? 0 : -1;
        // Give value modes well-formed value fields, so the role must reject the flags.
        if ((flag & 0x30U) != 0U) {
          flagged.value_total_cu = records[FIELD].value_total_cu;
          if (flag == (NB_AX_VALUE_MODE_INLINE << 4)) {
            flagged.value_off = records[FIELD].value_off;
            flagged.value_cu = records[FIELD].value_cu;
          }
        }
        nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
            NB_AX_VERSION_V7, axSerial, focusedIdx, axSerial, &flagged, 1U, errorPool));
      }
      assert(ctx.axElementsById[@(records[FIELD].packed_id)] == field);
      assert(field.axErrorMessage == error && !error.invalidated);

      // 37. Error help, links, and selector availability follow the current invalid owner.
      SEL helpSelector = @selector(accessibilityHelp);
      SEL linkedSelector = @selector(accessibilityLinkedUIElements);
      assert([field isAccessibilitySelectorAllowed:helpSelector]);
      assert([field isAccessibilitySelectorAllowed:linkedSelector]);
      assert([error isAccessibilitySelectorAllowed:linkedSelector]);
      assert(![laterField isAccessibilitySelectorAllowed:linkedSelector]);
      assert([[field accessibilityHelp] isEqualToString:@"Use YYYY-MM-DD. Date is incomplete."]);
      assert([[field accessibilityValue] isEqualToString:@"2026"]);
      assert([[field accessibilityLinkedUIElements] isEqualToArray:@[error]]);
      assert([[error accessibilityLinkedUIElements] isEqualToArray:@[field]]);
      assert([[error accessibilityRole] isEqualToString:NSAccessibilityStaticTextRole]);
      assert([[error accessibilityRoleDescription] isEqualToString:@"error message"]);
      assert([[error accessibilityValue] isEqualToString:@"Date is incomplete."]);
      // The losing duplicate feeds no AXHelp, so it exposes no back link either: every link the
      // bridge publishes is answered in both directions.
      assert([duplicate accessibilityLinkedUIElements].count == 0U);
      assert(![duplicate isAccessibilitySelectorAllowed:linkedSelector]);
      assert([[duplicate accessibilityValue] isEqualToString:@"Enter a complete date."]);

      // 38. An invalid control with no error message to read still announces the state.
      assert([[laterField accessibilityHelp] isEqualToString:@"Invalid value"]);
      assert([laterField isAccessibilitySelectorAllowed:helpSelector]);
      assert(![laterField isAccessibilitySelectorAllowed:linkedSelector]);
      NbAxNodeRecord validLater[ERROR_RECORD_COUNT];
      memcpy(validLater, records, sizeof(validLater));
      validLater[LATER_FIELD].flags &= ~invalid;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, validLater, ERROR_RECORD_COUNT, errorPool, 1);
      assert([laterField accessibilityHelp] == nil);
      assert([laterField isAccessibilitySelectorAllowed:helpSelector] ==
             nb_test_super_allows_help(laterField));
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, records, ERROR_RECORD_COUNT, errorPool, 1);
      assert([[laterField accessibilityHelp] isEqualToString:@"Invalid value"]);
      assert([[field accessibilityHelp] isEqualToString:@"Use YYYY-MM-DD. Date is incomplete."]);

      NbAxNodeRecord reordered[] = {records[FIELD], records[TIP], records[DUPLICATE_ERROR],
                                    records[ERROR], records[LATER_FIELD]};
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, reordered, ERROR_RECORD_COUNT, errorPool, 1);
      assert(field.axErrorMessage == duplicate);
      assert([[field accessibilityHelp] isEqualToString:@"Use YYYY-MM-DD. Enter a complete date."]);
      assert([[field accessibilityLinkedUIElements] isEqualToArray:@[duplicate]]);
      assert([[duplicate accessibilityLinkedUIElements] isEqualToArray:@[field]]);
      assert([error accessibilityLinkedUIElements].count == 0U);
      assert(![error isAccessibilitySelectorAllowed:linkedSelector]);

      // 39. Dropping the winning error message hands the control to the one left behind.
      NbAxNodeRecord soleDuplicate[] = {records[FIELD], records[TIP], records[DUPLICATE_ERROR],
                                        records[LATER_FIELD]};
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, soleDuplicate, 4U, errorPool, 1);
      assert(error.invalidated && [error accessibilityLinkedUIElements].count == 0U);
      assert(field.axErrorMessage == duplicate);
      assert([[field accessibilityHelp] isEqualToString:@"Use YYYY-MM-DD. Enter a complete date."]);
      assert([[field accessibilityLinkedUIElements] isEqualToArray:@[duplicate]]);
      assert([[duplicate accessibilityLinkedUIElements] isEqualToArray:@[field]]);
      // Restore both messages for the notification checks below; 1403 gets a fresh wrapper.
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, reordered, ERROR_RECORD_COUNT, errorPool, 1);
      error = ctx.axElementsById[@(records[ERROR].packed_id)];
      assert(error != nil && !error.invalidated && field.axErrorMessage == duplicate);

      NSAccessibilityNotificationName invalidChanged =
          (__bridge NSAccessibilityNotificationName)kAXInvalidStatusChangedNotification;
      NbAxNodeRecord cleared[ERROR_RECORD_COUNT];
      memcpy(cleared, reordered, sizeof(cleared));
      cleared[FIELD].flags &= ~invalid;
      cleared[ERROR].row_index = cleared[DUPLICATE_ERROR].row_index = -1;
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, cleared, ERROR_RECORD_COUNT, errorPool, 0);
      assert(field.axErrorMessage == nil);
      assert([[field accessibilityHelp] isEqualToString:@"Use YYYY-MM-DD."]);
      assert([field isAccessibilitySelectorAllowed:helpSelector]);
      assert(![field isAccessibilitySelectorAllowed:linkedSelector]);
      assert(![error isAccessibilitySelectorAllowed:linkedSelector]);
      assert([field accessibilityLinkedUIElements].count == 0U);
      assert([error accessibilityLinkedUIElements].count == 0U);
      assert([[field accessibilityValue] isEqualToString:@"2026"]);
      nb_test_expect_ax_notifications(ctx, posted, @[
          @[view, NSAccessibilityLayoutChangedNotification], @[field, invalidChanged],
      ]);

      // A text field links to the list of its completions while there is one.
      enum { LIST = ERROR_RECORD_COUNT, FIRST, SECOND, COMPLETED_COUNT };
      NbAxNodeRecord completed[COMPLETED_COUNT];
      memcpy(completed, cleared, sizeof(cleared));
      const uint32_t option = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS;
      completed[LIST] =
          nb_test_make_rec(1099ULL, -1, NB_AX_ROLE_LIST_BOX, 0, 0, 20, 20, NB_AX_NODE_FLAG_ENABLED);
      completed[LIST].row_index = FIELD;
      completed[FIRST] = nb_test_make_rec(1100ULL, LIST, NB_AX_ROLE_LIST_OPTION, 0, 0, 20, 10,
                                          option | NB_AX_NODE_FLAG_ACTIVE);
      completed[SECOND] = nb_test_make_rec(1101ULL, LIST, NB_AX_ROLE_LIST_OPTION, 0, 10, 20, 10, option);
      assert(nb_test_publish_nbax_v3(winH, axSerial++, completed, COMPLETED_COUNT, errorPool) == 1);
      NbAxElement *completions = ctx.axElementsById[@1099ULL];
      assert([field isAccessibilitySelectorAllowed:linkedSelector]);
      assert([[field accessibilityLinkedUIElements] isEqualToArray:@[completions]]);
      // VoiceOver hears of another active option from the list, with the focus left in the field.
      completed[FIRST].flags = option;
      completed[SECOND].flags = option | NB_AX_NODE_FLAG_ACTIVE;
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, completed, COMPLETED_COUNT, errorPool, 0);
      assert([[completions accessibilitySelectedChildren] isEqualToArray:@[ctx.axElementsById[@1101ULL]]]);
      nb_test_expect_ax_notifications(
          ctx, posted, @[@[completions, NSAccessibilitySelectedChildrenChangedNotification]]);
      // The rows are slots. Another entry in the active one is told as another row is, whether the
      // list scrolled or has other entries. One in another row is not.
      NSMutableData *entryPool = [errorPool mutableCopy];
      const struct {
        int slot, position;
        __unsafe_unretained NSString *label;
        BOOL told;
      } entries[] = {{SECOND, 2, @"Quote", YES}, {SECOND, 3, @"Code block", YES}, {SECOND, 3, @"Code", YES},
                     {SECOND, 3, @"Code", NO},   {FIRST, 1, @"Text", NO}};
      for (size_t i = 0U; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        NbAxNodeRecord *rec = &completed[entries[i].slot];
        rec->row_index = entries[i].position;
        rec->row_count = 9;
        rec->label_off = nb_test_pool_append_str(entryPool, entries[i].label, &rec->label_cu);
        ctx.inLiveResize = YES;
        nb_test_publish_and_expect_notifications(
            winH, NB_AX_VERSION_V7, axSerial++, completed, COMPLETED_COUNT, entryPool, 0);
        NbAxElement *row = ctx.axElementsById[@(rec->packed_id)];
        assert([[row accessibilityLabel] isEqualToString:entries[i].label]);
        // The row itself says that its label changed.
        NSArray *told = @[completions, NSAccessibilitySelectedChildrenChangedNotification];
        assert([ctx.axPendingNotifications containsObject:told] == entries[i].told);
        ctx.inLiveResize = NO;
        nb_ax_flush_deferred_notifications(ctx);
      }
      assert(nb_test_publish_nbax_v3(winH, axSerial++, cleared, ERROR_RECORD_COUNT, errorPool) == 1);
      assert(![field isAccessibilitySelectorAllowed:linkedSelector]);

      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, cleared, ERROR_RECORD_COUNT, errorPool, 0);
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, reordered, ERROR_RECORD_COUNT, errorPool, 0);
      assert(field.axErrorMessage == duplicate);
      nb_test_expect_ax_notifications(ctx, posted, @[
          @[view, NSAccessibilityLayoutChangedNotification], @[field, invalidChanged],
      ]);

      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, NULL, 0U, nil, 1);
      assert(field.invalidated && field.axErrorMessage == nil);
      assert(error.invalidated && error.axRelTarget == nil);
    }

    {
      enum { LINK, TOGGLE, DISCLOSURE, SLIDER, PROGRESS, SEPARATOR, TOOLBAR, MENU_BAR, IMAGE,
             HEADING, TREE, GROUP, SRC, MAIN, LIB, DOCS, V6_RECORD_COUNT };
      const uint32_t control = enabled | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_FOCUSABLE;
      const uint32_t open = NB_AX_NODE_FLAG_EXPANDABLE | NB_AX_NODE_FLAG_EXPANDED;
      const struct {
        uint32_t role, flags;
        int32_t parent, row;
        __unsafe_unretained NSString *label;
      } specs[V6_RECORD_COUNT] = {
          [LINK] = {NB_AX_ROLE_LINK, control, -1, -1, @"Docs"},
          [TOGGLE] = {NB_AX_ROLE_TOGGLE_BUTTON, control | NB_AX_NODE_FLAG_CHECKED, -1, -1, @"Bold"},
          [DISCLOSURE] = {NB_AX_ROLE_DISCLOSURE, control, -1, -1, @"Details"},
          [SLIDER] = {NB_AX_ROLE_SLIDER, enabled | NB_AX_NODE_FLAG_FOCUSABLE | NB_AX_NODE_FLAG_STEPPABLE,
                      -1, 3050, @"Volume"},
          [PROGRESS] = {NB_AX_ROLE_PROGRESS_BAR, enabled, -1, 4200, @"Upload"},
          [SEPARATOR] = {NB_AX_ROLE_SEPARATOR, enabled, -1, -1, @""},
          [TOOLBAR] = {NB_AX_ROLE_TOOLBAR, enabled, -1, -1, @"Format"},
          [MENU_BAR] = {NB_AX_ROLE_MENU_BAR, enabled, -1, -1, @"Main menu"},
          [IMAGE] = {NB_AX_ROLE_IMAGE, enabled, -1, -1, @"Logo"},
          [HEADING] = {NB_AX_ROLE_HEADING, enabled, -1, 2, @"Title"},
          [TREE] = {NB_AX_ROLE_TREE, enabled | NB_AX_NODE_FLAG_FOCUSABLE, -1, -1, @"Files"},
          // Rows below a group still belong to the tree.
          [GROUP] = {1U, enabled, TREE, -1, @""},
          [SRC] = {NB_AX_ROLE_TREE_ITEM, control | open, GROUP, 1, @"src"},
          [MAIN] = {NB_AX_ROLE_TREE_ITEM, control | NB_AX_NODE_FLAG_SELECTED, GROUP, 2, @"main"},
          [LIB] = {NB_AX_ROLE_TREE_ITEM, control, GROUP, 2, @"lib"},
          [DOCS] = {NB_AX_ROLE_TREE_ITEM, control | NB_AX_NODE_FLAG_EXPANDABLE, GROUP, 1, @"docs"},
      };
      NSMutableData *v6Pool = [NSMutableData data];
      NbAxNodeRecord records[V6_RECORD_COUNT];
      for (uint32_t i = 0U; i < V6_RECORD_COUNT; i++) {
        records[i] = nb_test_make_rec(1501ULL + i, specs[i].parent, specs[i].role, 0, 10.0f * i, 80, 10, specs[i].flags);
        records[i].row_index = specs[i].row;
        records[i].label_off = nb_test_pool_append_str(v6Pool, specs[i].label, &records[i].label_cu);
      }
      NSString *const values[] = {@"Volume 3 of 10", @"42%"};
      for (uint32_t i = SLIDER; i <= PROGRESS; i++) {
        records[i].flags |= NB_AX_VALUE_MODE_INLINE << 4;
        records[i].value_off = nb_test_pool_append_str(v6Pool, values[i - SLIDER], &records[i].value_cu);
        records[i].value_total_cu = records[i].value_cu;
      }

      // 40. v6 roles need a v6 packet, a legal flag set and a row_index in range.
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, records, V6_RECORD_COUNT, v6Pool, 1);
      NbAxElement *els[V6_RECORD_COUNT];
      for (uint32_t i = 0U; i < V6_RECORD_COUNT; i++) {
        els[i] = ctx.axElementsById[@(records[i].packed_id)];
        assert(els[i] != nil && els[i].axRole == records[i].role);
      }
      nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
          NB_AX_VERSION_V5, axSerial, -1, axSerial, records, V6_RECORD_COUNT, v6Pool));
      const struct {
        uint32_t index, flags;
        int32_t row;
      } malformed[] = {
          {LINK, NB_AX_NODE_FLAG_CHECKED, -1},   {SLIDER, NB_AX_NODE_FLAG_PRESS, 0},
          {SLIDER, 0U, -1},                      {SLIDER, 0U, NB_AX_RANGE_MAX + 1},
          {PROGRESS, NB_AX_NODE_FLAG_FOCUSABLE, 0}, {HEADING, 0U, 0},
          {TREE, NB_AX_NODE_FLAG_PRESS, -1},     {LIB, NB_AX_NODE_FLAG_EXPANDED, 2},
          {LIB, NB_AX_NODE_FLAG_INVALID, 2},     {TOOLBAR, 0U, 3},
      };
      for (size_t i = 0; i < sizeof(malformed) / sizeof(malformed[0]); i++) {
        NbAxNodeRecord bad[V6_RECORD_COUNT];
        memcpy(bad, records, sizeof(bad));
        bad[malformed[i].index].flags |= malformed[i].flags;
        bad[malformed[i].index].row_index = malformed[i].row;
        nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
            NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, V6_RECORD_COUNT, v6Pool));
      }
      const int32_t badSteps[] = {NB_AX_RANGE_MAX + 1, (NB_AX_RANGE_MAX + 1) << 16, -1};
      for (size_t i = 0; i < sizeof(badSteps) / sizeof(badSteps[0]); i++) {
        NbAxNodeRecord bad[V6_RECORD_COUNT];
        memcpy(bad, records, sizeof(bad));
        bad[SLIDER].row_count = badSteps[i];
        nb_test_expect_rejected_snapshot(winH, ctx, nb_test_build_nbax_version(
            NB_AX_VERSION_V7, axSerial, -1, axSerial, bad, V6_RECORD_COUNT, v6Pool));
      }

      // 41. Roles, values and advertised attributes.
      const struct {
        __unsafe_unretained NSString *role, *subrole;
      } expected[] = {
          [LINK] = {NSAccessibilityLinkRole, nil},
          [TOGGLE] = {NSAccessibilityCheckBoxRole, NSAccessibilityToggleSubrole},
          [DISCLOSURE] = {NSAccessibilityButtonRole, nil},
          [SLIDER] = {NSAccessibilitySliderRole, nil},
          [PROGRESS] = {NSAccessibilityProgressIndicatorRole, nil},
          [SEPARATOR] = {NSAccessibilitySplitterRole, @"AXContentSeparator"},
          [TOOLBAR] = {NSAccessibilityToolbarRole, nil},
          [MENU_BAR] = {NSAccessibilityMenuBarRole, nil},
          [IMAGE] = {NSAccessibilityImageRole, nil},
          [HEADING] = {@"AXHeading", nil},
          [TREE] = {NSAccessibilityOutlineRole, nil},
          [GROUP] = {NSAccessibilityGroupRole, nil},
          [SRC] = {NSAccessibilityRowRole, NSAccessibilityOutlineRowSubrole},
          [MAIN] = {NSAccessibilityRowRole, NSAccessibilityOutlineRowSubrole},
          [LIB] = {NSAccessibilityRowRole, NSAccessibilityOutlineRowSubrole},
          [DOCS] = {NSAccessibilityRowRole, NSAccessibilityOutlineRowSubrole},
      };
      for (uint32_t i = 0U; i < V6_RECORD_COUNT; i++) {
        NbAxElement *el = els[i];
        NSString *subrole = [el accessibilitySubrole];
        assert([[el accessibilityRole] isEqualToString:expected[i].role]);
        assert(subrole == expected[i].subrole || [subrole isEqualToString:expected[i].subrole]);
        assert([[el accessibilityLabel] isEqualToString:specs[i].label]);
        assert([el accessibilityRoleDescription].length > 0U);
        BOOL range = i == SLIDER || i == PROGRESS;
        BOOL item = i >= SRC;
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityMinValue)] == range);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityMaxValue)] == range);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityValueDescription)] == range);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityPerformIncrement)] == (i == SLIDER));
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityPerformDecrement)] == (i == SLIDER));
        assert([el isAccessibilitySelectorAllowed:@selector(isAccessibilityExpanded)] == (i == DISCLOSURE));
        assert([el isAccessibilitySelectorAllowed:@selector(setAccessibilityExpanded:)] == (i == DISCLOSURE));
        assert(![el isAccessibilitySelectorAllowed:@selector(accessibilityPerformShowMenu)]);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityRows)] == (i == TREE));
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityVisibleRows)] == (i == TREE));
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilitySelectedRows)] == (i == TREE));
        assert([el isAccessibilitySelectorAllowed:@selector(isAccessibilitySelected)] == item);
        assert([el isAccessibilitySelectorAllowed:@selector(isAccessibilityDisclosed)] == item);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityDisclosureLevel)] == item);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityDisclosedRows)] == item);
        assert([el isAccessibilitySelectorAllowed:@selector(accessibilityDisclosedByRow)] == item);
        assert([el isAccessibilitySelectorAllowed:@selector(setAccessibilityDisclosed:)] ==
               (i == SRC || i == DOCS));
        if (i != GROUP) {
          assert(![el isAccessibilitySelectorAllowed:@selector(setAccessibilityValue:)]);
        }
        // A level or position is no row number.
        assert([el accessibilityIndex] == (item ? (NSInteger)(i - SRC) : NSNotFound));
      }
      assert([[els[SEPARATOR] accessibilityRoleDescription] isEqualToString:@"separator"]);
      assert([[els[HEADING] accessibilityRoleDescription] isEqualToString:@"heading"]);
      assert([[els[TOGGLE] accessibilityValue] isEqual:@1]);
      assert(![els[DISCLOSURE] isAccessibilityExpanded]);
      assert([[els[SLIDER] accessibilityValue] isEqual:@30.5]);
      assert([[els[SLIDER] accessibilityMinValue] isEqual:@0] && [[els[SLIDER] accessibilityMaxValue] isEqual:@100]);
      assert([[els[SLIDER] accessibilityValueDescription] isEqualToString:@"Volume 3 of 10"]);
      assert([[els[PROGRESS] accessibilityValue] isEqual:@42]);
      assert([[els[PROGRESS] accessibilityValueDescription] isEqualToString:@"42%"]);
      assert([[els[HEADING] accessibilityValue] isEqual:@2]);

      NSArray *rows = @[els[SRC], els[MAIN], els[LIB], els[DOCS]];
      assert([[els[TREE] accessibilityRows] isEqualToArray:rows]);
      assert([[els[TREE] accessibilityVisibleRows] isEqualToArray:rows]);
      assert([[els[TREE] accessibilitySelectedRows] isEqualToArray:@[els[MAIN]]]);
      assert([els[MAIN] isAccessibilitySelected] && ![els[SRC] isAccessibilitySelected]);
      assert([els[SRC] isAccessibilityDisclosed] && ![els[DOCS] isAccessibilityDisclosed]);
      assert([els[SRC] accessibilityDisclosureLevel] == 0 && [els[MAIN] accessibilityDisclosureLevel] == 1);
      assert([[els[SRC] accessibilityDisclosedRows] isEqualToArray:(@[els[MAIN], els[LIB]])]);
      assert([[els[LIB] accessibilityDisclosedRows] count] == 0U && [[els[DOCS] accessibilityDisclosedRows] count] == 0U);
      assert([els[LIB] accessibilityDisclosedByRow] == els[SRC]);
      assert([els[SRC] accessibilityDisclosedByRow] == nil && [els[DOCS] accessibilityDisclosedByRow] == nil);

      // 42. Actions name their target state or direction and stop where the role has none.
      [els[DISCLOSURE] setAccessibilityExpanded:YES];
      nb_test_expect_ax_action(appH, NB_AX_ACTION_EXPAND, records[DISCLOSURE].packed_id);
      [els[DISCLOSURE] setAccessibilityExpanded:NO];
      nb_test_expect_ax_action(appH, NB_AX_ACTION_COLLAPSE, records[DISCLOSURE].packed_id);
      [els[DOCS] setAccessibilityDisclosed:YES];
      nb_test_expect_ax_action(appH, NB_AX_ACTION_EXPAND, records[DOCS].packed_id);
      [els[SRC] setAccessibilityDisclosed:NO];
      nb_test_expect_ax_action(appH, NB_AX_ACTION_COLLAPSE, records[SRC].packed_id);
      assert([els[SLIDER] accessibilityPerformIncrement]);
      nb_test_expect_ax_action(appH, NB_AX_ACTION_INCREMENT, records[SLIDER].packed_id);
      assert([els[SLIDER] accessibilityPerformDecrement]);
      nb_test_expect_ax_action(appH, NB_AX_ACTION_DECREMENT, records[SLIDER].packed_id);
      const uint32_t pressable[] = {LINK, TOGGLE, DISCLOSURE, SRC};
      for (size_t i = 0; i < sizeof(pressable) / sizeof(pressable[0]); i++) {
        assert([els[pressable[i]] accessibilityPerformPress]);
        nb_test_expect_ax_action(appH, NB_AX_ACTION_PRESS, records[pressable[i]].packed_id);
      }
      [els[LIB] setAccessibilityDisclosed:YES];
      [els[DISCLOSURE] setAccessibilityDisclosed:YES];
      [els[DOCS] setAccessibilityExpanded:YES];
      assert(![els[PROGRESS] accessibilityPerformIncrement] && ![els[SLIDER] accessibilityPerformPress]);
      assert(![els[DISCLOSURE] accessibilityPerformShowMenu]);
      [els[SLIDER] setAccessibilityValue:@40];
      assert(app.axActions.count == 0U);

      // Setting the value and stepping are separate abilities of a slider. The value is a target
      // on the scale the element reports.
      NbAxNodeRecord changed[V6_RECORD_COUNT];
      memcpy(changed, records, sizeof(changed));
      changed[SLIDER].flags ^= NB_AX_NODE_FLAG_STEPPABLE | NB_AX_NODE_FLAG_SETTABLE;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, changed, V6_RECORD_COUNT, v6Pool, 0);
      assert([els[SLIDER] isAccessibilitySelectorAllowed:@selector(setAccessibilityValue:)]);
      assert(![els[SLIDER] isAccessibilitySelectorAllowed:@selector(accessibilityPerformIncrement)]);
      assert(![els[SLIDER] accessibilityPerformIncrement]);
      const struct {
        double percent;
        __unsafe_unretained NSString *target;
      } settable[] = {{40.0, @"4000"}, {0.0, @"0"}, {100.0, @"10000"}, {33.337, @"3334"}};
      for (size_t i = 0; i < sizeof(settable) / sizeof(settable[0]); i++) {
        [els[SLIDER] setAccessibilityValue:@(settable[i].percent)];
        nb_test_expect_ax_action_text(appH, NB_AX_ACTION_SET_RANGE, records[SLIDER].packed_id,
                                      ctx.axSnapshotRev, settable[i].target);
      }
      [els[SLIDER] setAccessibilityValue:@"40"];
      nb_test_expect_ax_action_text(appH, NB_AX_ACTION_SET_RANGE, records[SLIDER].packed_id,
                                    ctx.axSnapshotRev, @"4000");
      for (id refused in @[@(-0.01), @100.01, @(NAN), @(INFINITY), @"40x"]) {
        [els[SLIDER] setAccessibilityValue:refused];
      }
      assert(app.axActions.count == 0U);

      // An action names the tree it was requested against, not the one shown when it is taken.
      uint32_t requestedRev = ctx.axSnapshotRev;
      assert([els[LINK] accessibilityPerformPress]);
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, records, V6_RECORD_COUNT, v6Pool, 0);
      assert(ctx.axSnapshotRev != requestedRev);
      nb_test_expect_ax_action_text(
          appH, NB_AX_ACTION_PRESS, records[LINK].packed_id, requestedRev, @"");

      // A disclosure nothing presses cannot be opened either.
      changed[DISCLOSURE].flags &= ~NB_AX_NODE_FLAG_PRESS;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, changed, V6_RECORD_COUNT, v6Pool, 0);
      assert(![els[DISCLOSURE] isAccessibilitySelectorAllowed:@selector(setAccessibilityExpanded:)]);
      [els[DISCLOSURE] setAccessibilityExpanded:YES];
      assert(app.axActions.count == 0U);
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, records, V6_RECORD_COUNT, v6Pool, 0);

      // 43. Each state change posts its own notification, on the element AppKit expects.
      memcpy(changed, records, sizeof(changed));
      changed[TOGGLE].flags &= ~NB_AX_NODE_FLAG_CHECKED;
      changed[DISCLOSURE].flags |= NB_AX_NODE_FLAG_EXPANDED;
      changed[SLIDER].row_index = 4000;
      changed[HEADING].row_index = 3;
      changed[SRC].flags &= ~NB_AX_NODE_FLAG_EXPANDED;
      changed[DOCS].flags |= NB_AX_NODE_FLAG_EXPANDED | NB_AX_NODE_FLAG_ACTIVE;
      posted = g_nb_test_ax_notifications_posted;
      ctx.inLiveResize = YES;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, changed, V6_RECORD_COUNT, v6Pool, 0);
      // An active row is not selected by being active.
      assert([[els[TREE] accessibilitySelectedRows] isEqualToArray:@[els[MAIN]]]);
      assert([els[MAIN] isAccessibilitySelected] && ![els[DOCS] isAccessibilitySelected]);
      nb_test_expect_ax_notifications(ctx, posted, @[
          @[els[TOGGLE], NSAccessibilityValueChangedNotification],
          @[els[SLIDER], NSAccessibilityValueChangedNotification],
          @[els[HEADING], NSAccessibilityValueChangedNotification],
          @[els[DISCLOSURE], (__bridge NSAccessibilityNotificationName)kAXExpandedChangedNotification],
          @[els[SRC], NSAccessibilityRowCollapsedNotification],
          @[els[DOCS], NSAccessibilityRowExpandedNotification],
      ]);

      // The active row of a focused tree is the focused element; the selection moves on its own.
      NSArray *focusChanged = @[view, NSAccessibilityFocusedUIElementChangedNotification];
      NSArray *rowsChanged = @[els[TREE], NSAccessibilitySelectedRowsChangedNotification];
      assert([view accessibilityFocusedUIElement] == view && ![els[DOCS] isAccessibilityFocused]);
      posted = g_nb_test_ax_notifications_posted;
      nb_test_publish_v6_in_resize(winH, ctx, axSerial++, TREE, changed, V6_RECORD_COUNT, v6Pool, @[focusChanged]);
      nb_test_expect_ax_notifications(ctx, posted, @[focusChanged]);
      assert([view accessibilityFocusedUIElement] == els[DOCS]);
      assert([els[DOCS] isAccessibilityFocused] && ![els[TREE] isAccessibilityFocused]);

      changed[MAIN].flags &= ~NB_AX_NODE_FLAG_SELECTED;
      changed[LIB].flags |= NB_AX_NODE_FLAG_SELECTED;
      posted = g_nb_test_ax_notifications_posted;
      nb_test_publish_v6_in_resize(winH, ctx, axSerial++, TREE, changed, V6_RECORD_COUNT, v6Pool, @[rowsChanged]);
      nb_test_expect_ax_notifications(ctx, posted, @[rowsChanged]);
      assert([[els[TREE] accessibilitySelectedRows] isEqualToArray:@[els[LIB]]]);
      assert([view accessibilityFocusedUIElement] == els[DOCS]);

      changed[DOCS].flags &= ~NB_AX_NODE_FLAG_ACTIVE;
      changed[SRC].flags |= NB_AX_NODE_FLAG_ACTIVE | NB_AX_NODE_FLAG_SELECTED;
      posted = g_nb_test_ax_notifications_posted;
      nb_test_publish_v6_in_resize(
          winH, ctx, axSerial++, TREE, changed, V6_RECORD_COUNT, v6Pool, @[focusChanged, rowsChanged]);
      nb_test_expect_ax_notifications(ctx, posted, @[focusChanged, rowsChanged]);
      assert([[els[TREE] accessibilitySelectedRows] isEqualToArray:(@[els[SRC], els[LIB]])]);
      assert([view accessibilityFocusedUIElement] == els[SRC]);

      changed[SRC].flags &= ~NB_AX_NODE_FLAG_ACTIVE;
      posted = g_nb_test_ax_notifications_posted;
      nb_test_publish_v6_in_resize(winH, ctx, axSerial++, TREE, changed, V6_RECORD_COUNT, v6Pool, @[focusChanged]);
      nb_test_expect_ax_notifications(ctx, posted, @[focusChanged]);
      assert([view accessibilityFocusedUIElement] == els[TREE] && [els[TREE] isAccessibilityFocused]);
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, changed, V6_RECORD_COUNT, v6Pool, 1);

      // A row toggled during a resize reports only the direction it ends on.
      NSArray *collapsed = @[els[DOCS], NSAccessibilityRowCollapsedNotification];
      NSArray *expandedAgain = @[els[DOCS], NSAccessibilityRowExpandedNotification];
      posted = g_nb_test_ax_notifications_posted;
      for (NSArray *direction in @[collapsed, expandedAgain, collapsed]) {
        changed[DOCS].flags ^= NB_AX_NODE_FLAG_EXPANDED;
        nb_test_publish_v6_in_resize(winH, ctx, axSerial++, -1, changed, V6_RECORD_COUNT, v6Pool, @[direction]);
      }
      nb_test_expect_ax_notifications(ctx, posted, @[collapsed]);

      // Losing its position turns a progress bar into a busy indicator; a disabled slider stops.
      changed[PROGRESS].row_index = -1;
      changed[PROGRESS].flags = enabled;
      changed[PROGRESS].value_off = changed[PROGRESS].value_cu = changed[PROGRESS].value_total_cu = 0U;
      changed[SLIDER].flags = NB_AX_VALUE_MODE_INLINE << 4;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, changed, V6_RECORD_COUNT, v6Pool, 2);
      assert([[els[PROGRESS] accessibilityRole] isEqualToString:NSAccessibilityBusyIndicatorRole]);
      assert([els[PROGRESS] accessibilityValue] == nil && [els[PROGRESS] accessibilityValueDescription] == nil);
      assert(![els[SLIDER] accessibilityPerformIncrement]);
      assert(![els[SLIDER] isAccessibilitySelectorAllowed:@selector(accessibilityPerformIncrement)]);

      // A new level reshapes the tree.
      changed[LIB].row_index = 3;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, changed, V6_RECORD_COUNT, v6Pool, 1);
      assert([[els[SRC] accessibilityDisclosedRows] isEqualToArray:@[els[MAIN]]]);
      assert([els[LIB] accessibilityDisclosedByRow] == els[MAIN]);

      // A v5 frame of the same nodes falls back to the older roles.
      records[LINK].role = 2U;
      records[LINK].flags = enabled | NB_AX_NODE_FLAG_PRESS;
      nb_test_publish_and_expect_notifications(
          winH, NB_AX_VERSION_V7, axSerial++, records, 1U, v6Pool, 1);
      assert([[els[LINK] accessibilityRole] isEqualToString:NSAccessibilityButtonRole]);
      assert(els[TREE].invalidated && [els[TREE] accessibilityRows].count == 0U);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, NULL, 0U, nil, 1);
    }
    {
      uint8_t bytes[NB_TEST_AX_SIZE+2] = {0};
      for (int fault = 1; fault <= NB_TEST_AX_BAD; ++fault) {
        nb_test_ax_packet(bytes,axSerial,fault);
        nb_test_expect_rejected_snapshot(winH,ctx,[NSData dataWithBytes:bytes length:NB_TEST_AX_SIZE+(fault==3 ? 2 : 0)]);
      }
      nb_test_ax_packet(bytes,axSerial++,0);
      assert(nb_host_window_publish_ax_snapshot(winH,bytes,NB_TEST_AX_SIZE)==1);
      NbAxElement *grid = ctx.axElementsById[@9000];
      assert(grid.accessibilityRowCount == 10000 && grid.accessibilityColumnCount == 3);
      assert(grid.accessibilityColumnHeaderUIElements.count == 1);
      NbAxElement *header = ctx.axElementsById[@9002];
      assert(header.accessibilitySortDirection == NSAccessibilitySortDirectionAscending);
      NbAxElement *cell = ctx.axElementsById[@9003];
      assert(NSEqualRanges(cell.accessibilityColumnIndexRange,NSMakeRange(1,2)));
      NbAxElement *spin = ctx.axElementsById[@9004];
      assert([spin isAccessibilitySelectorAllowed:@selector(setAccessibilityValue:)]);
      for (id value in @[@7, @"7"]) {
        [spin setAccessibilityValue:value];
        nb_test_expect_ax_action_text(appH, NB_AX_ACTION_SET_VALUE, 9004ULL, ctx.axSnapshotRev, @"7");
      }
      assert([cell isAccessibilitySelected] && [cell isAccessibilitySelectorAllowed:@selector(isAccessibilitySelected)]);
      assert([[grid accessibilitySelectedRows] isEqualToArray:@[ctx.axElementsById[@9001]]]);
      assert([spin.accessibilityValue isEqual:@4.5] && [spin.accessibilityMinValue isEqual:@(-5)]);
      NbAxElement *item = ctx.axElementsById[@9005];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
      assert([[item accessibilityAttributeNames] containsObject:@"AXARIAPosInSet"]);
      assert([[item accessibilityAttributeValue:@"AXARIAPosInSet"] isEqual:@5000]);
      assert([[item accessibilityAttributeValue:@"AXARIASetSize"] isEqual:@10000]);
      assert([[ctx.axElementsById[@9006] accessibilityAttributeValue:@"AXMenuItemMarkChar"] isEqual:@"–"]);
      assert([[ctx.axElementsById[@9007] accessibilityAttributeValue:@"AXARIACurrent"] isEqual:@"page"]);
#pragma clang diagnostic pop
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, NULL, 0U, nil, 1);
    }


    {
      NbAxNodeRecord inbox[] = {
        nb_test_make_rec(71, -1, 1, 0, 0, 100, 30, 1 | NB_AX_NODE_SHORTCUT),
        nb_test_make_rec(72, 0, 2, 0, 0, 0, 0, 5 | NB_AX_NODE_NAMED)
      };
      inbox[0].label_cu = 5;
      inbox[1].label_off = 10;
      inbox[1].label_cu = 3;
      NSMutableData *pkt = nb_test_build_nbax(axSerial, -1, axSerial, inbox, 2, nil);
      axSerial++;
      uint32_t chord[] = {16, 9};
      [pkt appendBytes:chord length:8];
      [pkt appendData:[@"InboxPinControl+P" dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
      NbAxHeader *header = pkt.mutableBytes;
      header->str_pool_off += 8;
      header->total_bytes = (uint32_t)pkt.length;
      assert(nb_host_window_publish_ax_snapshot(winH,pkt.bytes,(int32_t)pkt.length));
      NbAxElement *owner = ctx.axElementsById[@71];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
      assert([[owner accessibilityAttributeNames] containsObject:@"AXKeyShortcuts"]);
      assert([[owner accessibilityAttributeValue:@"AXKeyShortcuts"] isEqual:@"Control+P"]);
#pragma clang diagnostic pop
      NSAccessibilityCustomAction *pin = owner.accessibilityCustomActions.firstObject;
      assert(!owner.axChildren.count && [pin.name isEqual:@"Pin"] && pin.handler());
      nb_test_expect_ax_action(appH, NB_AX_ACTION_PRESS, 72);
      nb_test_publish_and_expect_notifications(winH, NB_AX_VERSION_V7, axSerial++, NULL, 0U, nil, 1);
      assert(!pin.handler());
    }

    // 44. Window destroy invalidates all retained NbAxElements and purges pending AX actions!
    NSMutableData *pktFinal = nb_test_build_nbax(axSerial, 4, axSerial, recs1, 6U, pool1);
    assert(nb_host_window_publish_ax_snapshot(winH, (const uint8_t *)pktFinal.bytes, (int32_t)pktFinal.length) == 1);
    NbAxElement *finalBtn = [[view accessibilityChildren][0] accessibilityChildren][0];
    assert([finalBtn accessibilityPerformPress] == YES);
    assert(app.axActions.count == 1U);
    nb_host_window_destroy(winH);
    assert(finalBtn.invalidated == YES);
    assert([finalBtn isAccessibilityElement] == NO);
    assert(NSIsEmptyRect([finalBtn accessibilityFrame]));
    assert([finalBtn accessibilityPerformPress] == NO);
    assert(app.axActions.count == 0U);
    assert(app.barrierPendingSerial == 0ULL);

    nb_host_app_destroy(appH);
    printf("P35_AX_BRIDGE_TEST_PASS (44/44)\n");
    return 0;
  }
}
