// Only compiled and run by the GitHub-hosted service probe.
@import Security;
#import <Foundation/Foundation.h>
static SecKeychainRef isolated;
#define NB_TEST_KEYCHAIN isolated
#include "../../platform/macos/native/nb_secrets.m"
#include <assert.h>
int main(void) {
  @autoreleasepool {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    assert([env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]);
    NSString *password = NSUUID.UUID.UUIDString;
    assert(SecKeychainCreate("ci.keychain", (UInt32)password.length, password.UTF8String,
                            false, NULL, &isolated) == errSecSuccess);
    assert(isolated);
    @try {
      NSString *name = [@"org.nativebit.ci/" stringByAppendingString:NSUUID.UUID.UUIDString];
      unichar key[128]; [name getCharacters:key range:NSMakeRange(0,name.length)];
      uint8_t value[2560]={}, out[2560]={};
      arc4random_buf(value,sizeof value);
      int n = (int)name.length;
      assert(nb_secret(0,key,n,NULL,0,out)==-1);
      assert(nb_secret(1,key,n,value,1,out)==-1);
      assert(nb_secret(1,key,n,value,2560,out)==-1);
      assert(nb_secret(0,key,n,NULL,0,out)==2560 && !memcmp(value,out,2560));
      assert(nb_secret(2,key,n,NULL,0,out)==-1);
      assert(nb_secret(0,key,n,NULL,0,out)==-1);
    } @finally {
      assert(SecKeychainDelete(isolated) == errSecSuccess);
      CFRelease(isolated);
    }
    puts("TEMP_KEYCHAIN_PASS");
  }
}
