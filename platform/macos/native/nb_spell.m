#import <AppKit/AppKit.h>
#import "../../common/nb_services.h"

@interface NbSpell : NSObject
@property(atomic, copy) NSData *answer;
@end
@implementation NbSpell
@end

int64_t nb_spell_start(int32_t op, const uint16_t *p, int32_t n, const uint16_t *l, int32_t m) {
  NSString *text = [NSString stringWithCharacters:p length:n];
  NSString *lang = m ? [NSString stringWithCharacters:l length:m] : nil;
  NSSpellChecker *checker = NSSpellChecker.sharedSpellChecker;
  if (op == 2) { [checker learnWord:text]; return 0; }
  NbSpell *job = [NbSpell new];
  NSRange all = NSMakeRange(0, n);
  if (op == 1) {
    NSArray *words = [checker guessesForWordRange:all inString:text language:lang inSpellDocumentWithTag:0];
    words = [words subarrayWithRange:NSMakeRange(0, MIN(words.count, 6))];
    job.answer = [[words componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF16LittleEndianStringEncoding] ?: NSData.data;
  } else {
    NSDictionary *opts = lang ? @{NSTextCheckingOrthographyKey:
      [NSOrthography defaultOrthographyForLanguage:lang]} : nil;
    [checker requestCheckingOfString:text range:all types:NSTextCheckingTypeSpelling
      options:opts inSpellDocumentWithTag:0 completionHandler:
      ^(NSInteger seq, NSArray<NSTextCheckingResult *> *hits, NSOrthography *orth, NSInteger count) {
        (void)seq; (void)orth; (void)count;
        NSMutableData *data = [NSMutableData data];
        for (NSTextCheckingResult *hit in hits) {
          uint16_t pair[] = {(uint16_t)hit.range.location, (uint16_t)NSMaxRange(hit.range)};
          [data appendBytes:pair length:4];
          if (data.length == 4096) break;
        }
        job.answer = data;
      }];
  }
  return (int64_t)CFBridgingRetain(job);
}

int32_t nb_spell_poll(int64_t h, void *out) {
  if (!h) return 0;
  NSData *data = ((__bridge NbSpell *)(void *)h).answer;
  if (!data) return -1;
  if (data.length > 4096) return 0;
  [data getBytes:out length:data.length];
  return (int32_t)data.length;
}

void nb_spell_drop(int64_t h) { if (h) CFRelease((CFTypeRef)h); }

int32_t nb_mac_replacement(const uint16_t *text, int32_t n, void *out, int32_t capacity) {
  @autoreleasepool {
    NSString *word = [NSString stringWithCharacters:text length:n];
    NSString *replacement = NSSpellChecker.sharedSpellChecker.userReplacementsDictionary[word];
    NSData *data = [replacement dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > (NSUInteger)capacity) return 0;
    [data getBytes:out length:data.length];
    return (int32_t)data.length;
  }
}
