#if defined(__linux__) && !defined(__ANDROID__)
#define LINUX_APP
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#endif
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

#ifdef LINUX_APP
#include <dlfcn.h>
#include <unistd.h>
// GnuTLS comes with glib-networking, which HTTPS needs anyway. It is loaded
// by name, so an app without updates has no new library to link or ship.
typedef struct { unsigned char *data; unsigned size; } Datum;
enum { SHA256=6, ECDSA_SHA256=14, SECP256R1=2 };

static void *tls(const char *name) {
    static _Atomic(void *) kept;
    void *lib=kept;
    if (!lib) kept=lib=dlopen("libgnutls.so.30",RTLD_NOW|RTLD_LOCAL);
    return lib ? dlsym(lib,name) : NULL;
}

int nb_update_sha256(const void *data, size_t size, uint8_t *out) {
    int (*hash)(int,const void *,size_t,void *)=tls("gnutls_hash_fast");
    return hash && hash(SHA256,data,size,out)==0;
}

int32_t nb_update_verify(uint8_t *key, uint8_t *data, int32_t len, uint8_t *sig) {
    int (*init)(void **)=tls("gnutls_pubkey_init");
    void (*deinit)(void *)=tls("gnutls_pubkey_deinit");
    int (*import)(void *,int,const Datum *,const Datum *)=tls("gnutls_pubkey_import_ecc_raw");
    int (*encode)(Datum *,const Datum *,const Datum *)=tls("gnutls_encode_rs_value");
    int (*verify)(void *,int,unsigned,const Datum *,const Datum *)=tls("gnutls_pubkey_verify_data2");
    void (**release)(void *)=tls("gnutls_free");
    void *pub=NULL;
    if (!init || !deinit || !import || !encode || !verify || !release || init(&pub)) return -1;
    Datum x={key+1,32}, y={key+33,32}, r={sig,32}, s={sig+32,32}, bytes={data,(unsigned)len}, der={0};
    int ok=!import(pub,SECP256R1,&x,&y) && !encode(&der,&r,&s) &&
        verify(pub,ECDSA_SHA256,0,&bytes,&der)>=0;
    if (der.data) (*release)(der.data);
    deinit(pub);
    return ok;
}
#endif

#if !defined(_WIN32) && !defined(LINUX_APP) && (!defined(__APPLE__) || !TARGET_OS_OSX)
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
#elif defined(LINUX_APP)
    char path[4096];
    ssize_t end=readlink("/proc/self/exe",path,sizeof path-32);
    if (end<=0 || end>=(ssize_t)sizeof path-32) return 0;
    path[end]=0;
    strcpy(strrchr(path,'/'),"/nativebit.update");
    FILE *f=fopen(path,"rbe");
    if (!f) return 0;
    size_t n=fread(out,1,16384,f);
    int ok=fgetc(f)==EOF && !ferror(f);
    fclose(f);
    return ok ? (int32_t)n : 0;
#else
    return -1;
#endif
}
