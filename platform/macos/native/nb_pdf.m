@import Quartz;
#include "../../common/nb_pdf_worker.h"

namespace {
struct NativePdf {
  PDFDocument *doc = nil;
  static CGAffineTransform mapping(PDFPage *p) {
    CGRect r = [p boundsForBox:kPDFDisplayBoxCropBox];
    bool turn = p.rotation % 180 != 0;
    auto t = CGPDFPageGetDrawingTransform(
        p.pageRef, kCGPDFCropBox,
        CGRectMake(0, 0, turn ? r.size.height : r.size.width, turn ? r.size.width : r.size.height), 0,
        true);
    return CGAffineTransformConcat(
        t, CGAffineTransformMake(1, 0, 0, -1, 0, turn ? r.size.width : r.size.height));
  }
  int destination(PDFDestination *d) {
    if (!d.page) return 0;
    NSUInteger i = [doc indexForPage:d.page];
    return i < doc.pageCount ? int(i + 1) : 0;
  }
  void outline(Answer &a, PDFOutline *o, int depth, int &remaining) {
    if (depth > 32) return;
    for (NSUInteger i = 0; remaining > 0 && i < o.numberOfChildren; i++) {
      --remaining;
      PDFOutline *item = [o childAtIndex:i];
      int n = destination(item.destination);
      if (n && item.label.length && item.label.length <= 512) {
        a.number(n);
        a.number(depth);
        a.text(item.label.UTF8String ?: "");
      }
      outline(a, item, depth + 1, remaining);
    }
  }
  void open(Answer &a, std::vector<uint8_t> &bytes, const std::string &secret) {
    @autoreleasepool {
      doc = [[PDFDocument alloc] initWithData:[NSData dataWithBytesNoCopy:bytes.data()
                                                                   length:bytes.size()
                                                             freeWhenDone:NO]];
      if (!doc) throw -2;
      if (doc.isLocked && (secret.empty() || ![doc unlockWithPassword:@(secret.c_str())])) throw -1;
      if (!doc.pageCount) throw -2;
      if (doc.pageCount > 10000) throw -3;
      a.header(int(doc.pageCount), 4 | (doc.allowsCopying ? 1 : 0) | (doc.allowsPrinting ? 2 : 0));
      for (NSUInteger i = 0; i < doc.pageCount; i++) @autoreleasepool {
          if (a.cancelled) throw -2;
          PDFPage *p = [doc pageAtIndex:i];
          if (!p.pageRef) throw -2;
          CGSize s = [p boundsForBox:kPDFDisplayBoxCropBox].size;
          if (p.rotation % 180) std::swap(s.width, s.height);
          a.size(s.width, s.height);
        }
      int remaining = 10000;
      outline(a, doc.outlineRoot, 0, remaining);
    }
  }
  void draw(int index, int w, int h, uint8_t *pixels) {
    @autoreleasepool {
      PDFPage *p = [doc pageAtIndex:index];
      CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
      auto ctx = CGBitmapContextCreate(pixels, w, h, 8, w * 4, cs,
                                       uint32_t(kCGImageAlphaPremultipliedFirst) |
                                           uint32_t(kCGBitmapByteOrder32Little));
      CGColorSpaceRelease(cs);
      if (!ctx) throw -2;
      @try {
        CGContextConcatCTM(
            ctx, CGPDFPageGetDrawingTransform(p.pageRef, kCGPDFCropBox, CGRectMake(0, 0, w, h), 0, false));
        CGContextDrawPDFPage(ctx, p.pageRef);
      } @finally {
        CGContextRelease(ctx);
      }
    }
  }
  void layer(int index, Answer &a) {
    @autoreleasepool {
      PDFPage *p = [doc pageAtIndex:index];
      auto t = mapping(p);
      if (doc.allowsCopying) {
        NSString *s = p.string;
        if (s.length > 65536) throw -3;
        bool line = false;
        for (NSUInteger i = 0; i < s.length && !a.cancelled;) @autoreleasepool {
          auto range = [s rangeOfComposedCharacterSequenceAtIndex:i];
          NSString *ch = [s substringWithRange:range];
          i = NSMaxRange(range);
          if ([ch rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) {
            line = true;
            continue;
          }
          // Selection ranges use the same UTF-16 offsets as p.string, including synthetic breaks
          // and multi-unit glyphs. characterBoundsAtIndex: uses a different index space.
          PDFSelection *selection = [p selectionForRange:range];
          if (!selection) continue;
          auto r = CGRectApplyAffineTransform([selection boundsForPage:p], t);
          std::string text = ch.UTF8String ?: "";
          a.box(0, r.origin.x, r.origin.y, r.size.width, r.size.height, line ? "\n" + text : text);
          line = false;
        }
      }
      int left = 1024;
      for (PDFAnnotation *link in p.annotations) {
        if (--left < 0) break;
        auto r = CGRectApplyAffineTransform(link.bounds, t);
        int n = destination(link.destination);
        NSString *url = link.URL.absoluteString;
        if (n || (url.length && url.length <= 4096))
          a.box(n ? n : -1, r.origin.x, r.origin.y, r.size.width, r.size.height, url.UTF8String ?: "");
      }
    }
  }
};
} // namespace

extern "C" int64_t nb_pdf_open(const uint8_t *data, int32_t n, const uint8_t *secret, int32_t length) {
  return start_pdf<NativePdf>(data, n, secret, length);
}
