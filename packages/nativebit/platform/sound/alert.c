#include <stdint.h>
#ifdef _WIN32
#include <windows.h>
#elif defined(__APPLE__)
#include <dlfcn.h>
#endif

int32_t nb_sound_alert(void) {
#ifdef _WIN32
  return MessageBeep(MB_OK) ? 1 : 0;
#elif defined(__APPLE__)
  void (*bell)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "NSBeep");
  if (!bell) return 0;
  bell();
  return 1;
#else
  return 0;
#endif
}
