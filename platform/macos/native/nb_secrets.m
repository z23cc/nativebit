@import Security;
#import <Foundation/Foundation.h>

int nb_secret(int op, const unichar *key, int n, const uint8_t *data, int size, uint8_t *out) {
  @autoreleasepool {
    NSString *path = [[NSString alloc] initWithCharacters:key length:n];
    NSArray *parts = [path componentsSeparatedByString:@"/"];
    NSMutableDictionary *q = [@{(id)kSecClass:(id)kSecClassGenericPassword,
      (id)kSecAttrService:parts[0], (id)kSecAttrAccount:parts[1]} mutableCopy];
#ifdef NB_TEST_KEYCHAIN
    if (!NB_TEST_KEYCHAIN) return -3;
    q[(id)kSecMatchSearchList] = @[(__bridge id)NB_TEST_KEYCHAIN];
#endif
    OSStatus status;
    if (op == 0) {
      q[(id)kSecReturnData] = @YES;
      CFTypeRef result = NULL;
      status = SecItemCopyMatching((__bridge CFDictionaryRef)q, &result);
      NSData *value = CFBridgingRelease(result);
      if (!status) {
        if (value.length > 2560) return -5;
        [value getBytes:out length:value.length];
        return (int)value.length;
      }
    } else if (op == 1) {
      NSDictionary *attr = @{(id)kSecValueData:[NSData dataWithBytes:data length:size]};
      status = SecItemUpdate((__bridge CFDictionaryRef)q, (__bridge CFDictionaryRef)attr);
      if (status == errSecItemNotFound) {
#ifdef NB_TEST_KEYCHAIN
        [q removeObjectForKey:(id)kSecMatchSearchList];
        q[(id)kSecUseKeychain] = (__bridge id)NB_TEST_KEYCHAIN;
#endif
        [q addEntriesFromDictionary:attr];
        status = SecItemAdd((__bridge CFDictionaryRef)q, NULL);
      }
    } else status = SecItemDelete((__bridge CFDictionaryRef)q);
    if (!status || (op != 1 && status == errSecItemNotFound)) return -1;
    if (status == errSecInteractionNotAllowed || status == errSecNotAvailable) return -2;
    if (status == errSecAuthFailed || status == errSecMissingEntitlement) return -3;
    return status == errSecUserCanceled ? -4 : (int)status;
  }
}
