#import <Foundation/Foundation.h>
#include "../../common/nb_outline.h"

#include <CoreText/CoreText.h>
#include <math.h>

typedef struct {
  double *out;
  int32_t capacity;
  int32_t count;
  int32_t commands;
} NbNumbers;

static void nb_put(NbNumbers *n, double v) {
  if (n->count < n->capacity) {
    n->out[n->count] = isfinite(v) ? v : 0.0;
  }
  if (n->count < INT32_MAX) {
    n->count++;
  }
}

static void nb_put_element(void *info, const CGPathElement *e) {
  static const int points[] = {1, 1, 2, 3, 0};
  NbNumbers *n = info;
  n->commands++;
  nb_put(n, e->type);
  for (int i = 0; i < points[e->type]; i++) {
    nb_put(n, e->points[i].x);
    nb_put(n, -e->points[i].y);
  }
}

static double nb_trait(CTFontDescriptorRef d, CFStringRef key) {
  double v = 0.0;
  CFDictionaryRef traits = CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute);
  if (traits) {
    CFNumberRef number = CFDictionaryGetValue(traits, key);
    if (number) {
      CFNumberGetValue(number, kCFNumberDoubleType, &v);
    }
    CFRelease(traits);
  }
  return v;
}

// The CSS weight of a CoreText weight.
static double nb_css_weight(double trait) {
  static const double from[] = {-0.8, -0.6, -0.4, 0.0, 0.23, 0.3, 0.4, 0.56, 0.62};
  for (int i = 1; i < 9; i++) {
    if (trait <= from[i]) {
      double t = (trait - from[i - 1]) / (from[i] - from[i - 1]);
      return 100.0 * i + 100.0 * fmax(t, 0.0);
    }
  }
  return 900.0;
}

// How far a font is from the wanted one. A light or bold font goes on in its direction first.
static double nb_distance(CTFontDescriptorRef d, int32_t weight, bool italic) {
  double has = nb_css_weight(nb_trait(d, kCTFontWeightTrait));
  double off = has - weight;
  bool other_way = weight > 500 ? off < -1.0 : weight < 400 ? off > 1.0 : off < -1.0 || has > 550.0;
  double distance = fabs(off) + (other_way ? 1000.0 : 0.0);
  distance += fabs(nb_trait(d, kCTFontWidthTrait)) * 10000.0;
  return distance + ((nb_trait(d, kCTFontSlantTrait) != 0.0) != italic ? 5000.0 : 0.0);
}

static CTFontRef nb_family_font(CFStringRef name, double size, int32_t weight, bool italic) {
  const void *key = kCTFontFamilyNameAttribute;
  const void *value = name;
  CFDictionaryRef attrs = CFDictionaryCreate(
      NULL, &key, &value, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CTFontDescriptorRef want = CTFontDescriptorCreateWithAttributes(attrs);
  CFSetRef must = CFSetCreate(NULL, &key, 1, &kCFTypeSetCallBacks);
  CFArrayRef found = CTFontDescriptorCreateMatchingFontDescriptors(want, must);
  CTFontRef font = NULL;
  if (found && CFArrayGetCount(found) > 0) {
    CTFontDescriptorRef best = CFArrayGetValueAtIndex(found, 0);
    double least = INFINITY;
    for (CFIndex i = 0; i < CFArrayGetCount(found); i++) {
      CTFontDescriptorRef d = CFArrayGetValueAtIndex(found, i);
      double distance = nb_distance(d, weight, italic);
      if (distance < least) {
        least = distance;
        best = d;
      }
    }
    CGAffineTransform slant = CGAffineTransformMake(1.0, 0.0, 0.25, 1.0, 0.0, 0.0);
    bool slanted = nb_trait(best, kCTFontSlantTrait) != 0.0;
    font = CTFontCreateWithFontDescriptor(best, size, italic && !slanted ? &slant : NULL);
  }
  if (found) {
    CFRelease(found);
  }
  CFRelease(must);
  CFRelease(want);
  CFRelease(attrs);
  return font;
}

CTFontRef nb_named_font(const uint16_t *family, int32_t len, double size, int32_t weight,
                               bool italic) {
  if (len > 0 && family[0] == 31) {
    CTFontRef base = NULL;
    NSMutableArray *list = [NSMutableArray array];
    for (int i = 1, start = 1; i <= len; ++i) {
      if (i < len && family[i] != 31) continue;
      CTFontRef f = i > start ? nb_named_font(family + start, i - start, size, weight, italic) : NULL;
      start = i + 1;
      if (!f) continue;
      if (!base) { base = f; continue; }
      [list addObject:CFBridgingRelease(CTFontCopyFontDescriptor(f))];
      CFRelease(f);
    }
    if (!base) return CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size, NULL);
    if (!list.count) return base;
    NSArray *tail = CFBridgingRelease(CTFontCopyDefaultCascadeListForLanguages(base, NULL));
    if (tail) [list addObjectsFromArray:tail];
    NSDictionary *attrs = @{(__bridge NSString *)kCTFontCascadeListAttribute:list};
    CTFontDescriptorRef d = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)attrs);
    CTFontRef result = CTFontCreateCopyWithAttributes(base, size, NULL, d);
    CFRelease(d);
    CFRelease(base);
    return result;
  }
  static const CFStringRef generic[][2] = {
      {CFSTR("serif"), CFSTR("Times")},         {CFSTR("sans-serif"), CFSTR("Helvetica")},
      {CFSTR("monospace"), CFSTR("Menlo")},     {CFSTR("cursive"), CFSTR("Apple Chancery")},
      {CFSTR("fantasy"), CFSTR("Papyrus")},     {CFSTR("ui-sans-serif"), CFSTR("system-ui")},
      {CFSTR("-apple-system"), CFSTR("system-ui")},
      {CFSTR("BlinkMacSystemFont"), CFSTR("system-ui")},
  };
  CFStringRef own = CFStringCreateWithCharacters(NULL, family, len);
  CFStringRef name = own;
  for (size_t i = 0; i < sizeof(generic) / sizeof(generic[0]); i++) {
    if (CFEqual(own, generic[i][0])) {
      name = generic[i][1];
    }
  }
  bool system = CFEqual(name, CFSTR("system-ui"));
  CTFontRef font = system ? NULL : nb_family_font(name, size, weight, italic);
  CFRelease(own);
  if (!system) {
    return font;
  }
  // The family of the interface font cannot be looked up by its name.
  font = CTFontCreateUIFontForLanguage(
      weight >= 600 ? kCTFontUIFontEmphasizedSystem : kCTFontUIFontSystem, size, NULL);
  if (font && italic) {
    CTFontRef slanted =
        CTFontCreateCopyWithSymbolicTraits(font, size, NULL, kCTFontItalicTrait, kCTFontItalicTrait);
    if (slanted) {
      CFRelease(font);
      font = slanted;
    }
  }
  return font;
}

static double nb_be16(const uint8_t *p) { return (int16_t)(p[0] << 8 | p[1]); }

static void nb_put_metrics(NbNumbers *n, CTFontRef font, double size) {
  double x_height = CTFontGetXHeight(font);
  double thickness = fmax(CTFontGetUnderlineThickness(font), size / 100.0);
  double strike = x_height / 2.0, sub = size * 0.14, up = size * 0.4;
  CFDataRef os2 = CTFontCopyTable(font, kCTFontTableOS2, kCTFontTableOptionNoOptions);
  if (os2) {
    if (CFDataGetLength(os2) >= 30) {
      const uint8_t *p = CFDataGetBytePtr(os2);
      double k = size / CTFontGetUnitsPerEm(font);
      sub = nb_be16(p + 16) * k;
      up = nb_be16(p + 24) * k;
      strike = nb_be16(p + 28) * k;
    }
    CFRelease(os2);
  }
  nb_put(n, CTFontGetAscent(font));
  nb_put(n, CTFontGetDescent(font));
  nb_put(n, x_height);
  nb_put(n, -CTFontGetUnderlinePosition(font));
  nb_put(n, strike);
  nb_put(n, thickness);
  nb_put(n, sub);
  nb_put(n, up);
}

static void nb_put_run(NbNumbers *n, CTRunRef run) {
  CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
  bool colored = (CTFontGetSymbolicTraits(font) & kCTFontTraitColorGlyphs) != 0;
  CFIndex count = CTRunGetGlyphCount(run);
  for (CFIndex i = 0; i < count; i++) {
    CGGlyph glyph;
    CGPoint at;
    CFIndex cluster;
    CTRunGetGlyphs(run, CFRangeMake(i, 1), &glyph);
    CTRunGetPositions(run, CFRangeMake(i, 1), &at);
    CTRunGetStringIndices(run, CFRangeMake(i, 1), &cluster);
    nb_put(n, cluster);
    nb_put(n, at.x);
    nb_put(n, -at.y);
    nb_put(n, colored);
    int32_t slot = n->count;
    nb_put(n, 0.0);
    CGPathRef path = colored ? NULL : CTFontCreatePathForGlyph(font, glyph, NULL);
    if (path) {
      n->commands = 0;
      CGPathApply(path, n, nb_put_element);
      if (slot < n->capacity) {
        n->out[slot] = n->commands;
      }
      CGPathRelease(path);
    }
  }
}

static void nb_style_span(CFMutableAttributedStringRef line, CFRange range, CTFontRef font,
                          int32_t ligatures) {
  CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt32Type, &ligatures);
  CFAttributedStringSetAttribute(line, range, kCTFontAttributeName, font);
  CFAttributedStringSetAttribute(line, range, kCTLigatureAttributeName, number);
  CFRelease(number);
}

int32_t nb_outline_resolved(
    void *context, CTFontRef (*resolve)(void *, const uint16_t *, int32_t, double, int32_t, bool),
    const uint16_t *text, int32_t len, const uint16_t *families, int32_t families_len,
    const double *spans, int32_t spans_len, int32_t rtl, double *out, int32_t capacity) {
  if (len == 0 && families && families_len > 0) {
    CTFontRef font = resolve(context, families, families_len, 16.0, 400, false);
    if (font) {
      CFRelease(font);
    }
    return font != NULL;
  }
  if (!text || len <= 0 || !nb_outline_spans_fit(spans, spans_len, len, families_len)) {
    return 0;
  }
  CFStringRef string = CFStringCreateWithCharacters(NULL, text, len);
  CFMutableAttributedStringRef styled = CFAttributedStringCreateMutable(NULL, len);
  CFAttributedStringReplaceString(styled, CFRangeMake(0, 0), string);
  CTWritingDirection direction =
      rtl ? kCTWritingDirectionRightToLeft : kCTWritingDirectionLeftToRight;
  CTParagraphStyleSetting setting = {
      kCTParagraphStyleSpecifierBaseWritingDirection, sizeof(direction), &direction};
  CTParagraphStyleRef paragraph = CTParagraphStyleCreate(&setting, 1);
  CFAttributedStringSetAttribute(
      styled, CFRangeMake(0, len), kCTParagraphStyleAttributeName, paragraph);
  NbNumbers n = {out, capacity, 0, 0};
  nb_put(&n, 0.0);
  int32_t start = 0, names_start = 0;
  bool found = true;
  for (int32_t i = 0; found && i < spans_len; i += NB_OUTLINE_SPAN) {
    int32_t end = (int32_t)spans[i], names_end = (int32_t)spans[i + 1];
    double size = spans[i + 2];
    int32_t flags = (int32_t)spans[i + 4];
    int32_t weight = (int32_t)spans[i + 3];
    bool italic = (flags & NB_OUTLINE_ITALIC) != 0;
    CTFontRef font =
        resolve(context, families + names_start, names_end - names_start, size, weight, italic);
    found = font != NULL;
    if (found) {
      nb_put_metrics(&n, font, size);
      nb_style_span(styled, CFRangeMake(start, end - start), font,
                    flags & NB_OUTLINE_NO_LIGATURES ? 0 : 1);
      CFRelease(font);
    }
    start = end;
    names_start = names_end;
  }
  CTLineRef line = found ? CTLineCreateWithAttributedString(styled) : NULL;
  if (line) {
    if (capacity > 0) {
      out[0] = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    }
    nb_put(&n, CTLineGetGlyphCount(line));
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    for (CFIndex i = 0; i < CFArrayGetCount(runs); i++) {
      nb_put_run(&n, CFArrayGetValueAtIndex(runs, i));
    }
    CFRelease(line);
  }
  CFRelease(paragraph);
  CFRelease(styled);
  CFRelease(string);
  return line ? n.count : 0;
}

static CTFontRef nb_system_font(void *context, const uint16_t *name, int32_t len, double size,
                               int32_t weight, bool italic) {
  (void)context;
  return nb_named_font(name, len, size, weight, italic);
}

int32_t nb_host_text_outline(
    const uint16_t *text, int32_t len, const uint16_t *families, int32_t families_len,
    const double *spans, int32_t spans_len, int32_t rtl, double *out, int32_t capacity) {
  return nb_outline_resolved(NULL, nb_system_font, text, len, families, families_len, spans,
                             spans_len, rtl, out, capacity);
}
