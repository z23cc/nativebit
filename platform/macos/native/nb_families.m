#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#include "../../common/nb_families.h"
__asm__(".linker_option \"-lc++\"");

namespace nb_families {
static void enumerate(List &out) {
  @autoreleasepool {
    NSArray *names = CFBridgingRelease(CTFontManagerCopyAvailableFontFamilyNames());
    for (NSString *name in names) {
      NSDictionary *a = @{(__bridge NSString *)kCTFontFamilyNameAttribute:name};
      CTFontDescriptorRef d = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)a);
      NSString *label = CFBridgingRelease(CTFontDescriptorCopyLocalizedAttribute(d,
          kCTFontFamilyNameAttribute, NULL));
      CFRelease(d);
      out.add(name.UTF8String, (label ?: name).UTF8String);
    }
  }
}
static void observe(bool start) {
  static id tokens[2];
  int i = 0;
  for (NSNotificationCenter *c in @[NSNotificationCenter.defaultCenter,
                                    NSDistributedNotificationCenter.defaultCenter]) {
    if (start) tokens[i] = [c addObserverForName:(__bridge NSString *)kCTFontManagerRegisteredFontsChangedNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *) { changed(); }];
    else { [c removeObserver:tokens[i]]; tokens[i] = nil; }
    ++i;
  }
}
}
