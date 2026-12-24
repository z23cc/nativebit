#include <stdint.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#include <bcrypt.h>
#pragma comment(lib, "bcrypt.lib")

int32_t nb_update_verify(BYTE *key, BYTE *data, int32_t len, BYTE *sig) {
    struct { BCRYPT_ECCKEY_BLOB header; BYTE point[64]; } pub =
        { { BCRYPT_ECDSA_PUBLIC_P256_MAGIC, 32 }, {0} };
    memcpy(pub.point, key + 1, 64);
    BCRYPT_ALG_HANDLE sha = NULL, alg = NULL;
    BCRYPT_KEY_HANDLE handle = NULL;
    BYTE digest[32];
    int ok = BCryptOpenAlgorithmProvider(&sha, BCRYPT_SHA256_ALGORITHM, NULL, 0) == 0 &&
        BCryptHash(sha, NULL, 0, data, (ULONG)len, digest, sizeof digest) == 0 &&
        BCryptOpenAlgorithmProvider(&alg, BCRYPT_ECDSA_P256_ALGORITHM, NULL, 0) == 0 &&
        BCryptImportKeyPair(alg, NULL, BCRYPT_ECCPUBLIC_BLOB, &handle,
                            (BYTE *)&pub, sizeof pub, 0) == 0 &&
        BCryptVerifySignature(handle, NULL, digest, sizeof digest, sig, 64, 0) == 0;
    if (handle) BCryptDestroyKey(handle);
    if (alg) BCryptCloseAlgorithmProvider(alg, 0);
    if (sha) BCryptCloseAlgorithmProvider(sha, 0);
    return ok;
}
#elif defined(__APPLE__)
#include <TargetConditionals.h>
#if TARGET_OS_OSX
#include <Security/Security.h>
#include <CommonCrypto/CommonDigest.h>
// This optional native stub carries its own framework dependencies.
__asm__(".linker_option \"-framework\", \"Security\"\n"
        ".linker_option \"-framework\", \"CoreFoundation\"");

int32_t nb_update_verify(uint8_t *key, uint8_t *data, int32_t len, uint8_t *sig) {
    const void *keys[] = { kSecAttrKeyType, kSecAttrKeyClass };
    const void *values[] = { kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClassPublic };
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, values, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDataRef bytes = CFDataCreate(NULL, key, 65);
    SecKeyRef pub = SecKeyCreateWithData(bytes, attrs, NULL);
    CFRelease(bytes);
    CFRelease(attrs);
    if (!pub) return 0;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data, (CC_LONG)len, digest);
    CFDataRef hash = CFDataCreate(NULL, digest, sizeof digest);
    CFDataRef signature = CFDataCreate(NULL, sig, 64);
    SecKeyAlgorithm alg;
#if __MAC_OS_X_VERSION_MIN_REQUIRED < 140000
    if (!__builtin_available(macOS 14, *))
        alg = kSecKeyAlgorithmECDSASignatureRFC4754;
    else
#endif
        alg = kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA256;
    int ok = SecKeyVerifySignature(pub, alg, hash, signature, NULL);
    CFRelease(signature);
    CFRelease(hash);
    CFRelease(pub);
    return ok;
}
#endif
#endif

#if !defined(_WIN32) && (!defined(__APPLE__) || !TARGET_OS_OSX)
int32_t nb_update_verify(uint8_t *key, uint8_t *data, int32_t len, uint8_t *sig) {
    return -1;
}
#endif

int32_t nb_update_read(uint8_t *out) {
#if defined(_WIN32)
    HRSRC r = FindResourceW(NULL, MAKEINTRESOURCEW(30002), MAKEINTRESOURCEW(10));
    if (!r) return 0;
    DWORD size = SizeofResource(NULL, r);
    const void *p = LockResource(LoadResource(NULL, r));
    if (!p || size > 16384) return 0;
    memcpy(out, p, size);
    return (int32_t)size;
#elif defined(__APPLE__) && TARGET_OS_OSX
    CFBundleRef app = CFBundleGetMainBundle();
    if (!app) return 0;
    CFURLRef url = CFBundleCopyResourceURL(app, CFSTR("nativebit"), CFSTR("update"), NULL);
    if (!url) return 0;
    UInt8 path[4096];
    Boolean valid = CFURLGetFileSystemRepresentation(url, true, path, sizeof path);
    CFRelease(url);
    if (!valid) return 0;
    FILE *f = fopen((const char *)path, "rb");
    if (!f) return 0;
    size_t n = fread(out, 1, 16384, f);
    int ok = fgetc(f) == EOF && !ferror(f);
    fclose(f);
    return ok ? (int32_t)n : 0;
#else
    return -1;
#endif
}
