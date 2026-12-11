// Mac Catalyst host-smoke entry for `scripts/build_ios_probe.py`: runs the identical self-test core
// (MoonBit WorkbenchApp -> CoreText -> UIKit SF Symbols -> shared Metal offscreen) on the build Mac.
// UIKit-on-macOS evidence for the shared chain only, never for iOS itself.

#include "platform/ios_probe/nb_ios_probe.h"

int main(void) {
  return nb_ios_probe_selftest_main();
}
