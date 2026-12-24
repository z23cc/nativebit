#include <stdint.h>
#if defined(_WIN32)
#include <windows.h>
#include <bcrypt.h>
#pragma comment(lib, "bcrypt.lib")
#elif defined(__APPLE__)
#include <stdlib.h>
#else
#include <stdio.h>
#endif

int32_t nb_entropy(uint8_t *out, int32_t size) {
#if defined(_WIN32)
    return BCryptGenRandom(NULL, out, (ULONG)size, BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0;
#elif defined(__APPLE__)
    arc4random_buf(out, (size_t)size);
    return 1;
#else
    FILE *fp = fopen("/dev/urandom", "rb");
    if (!fp) return 0;
    int ok = fread(out, 1, (size_t)size, fp) == (size_t)size;
    fclose(fp);
    return ok;
#endif
}
