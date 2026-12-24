// The fonts of the resvg suite, for this process only.
#include <CoreText/CoreText.h>

void suite_fonts(const char *path) {
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), false);
  CTFontManagerRegisterFontsForURL(url, kCTFontManagerScopeProcess, NULL);
  CFRelease(url);
}
