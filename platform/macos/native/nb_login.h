#pragma once
#import <ServiceManagement/ServiceManagement.h>

// A bundled main app may be missing from the database until the first registration.
API_AVAILABLE(macos(13.0))
static inline SMAppServiceStatus nb_login_state(SMAppServiceStatus status) {
  return status == SMAppServiceStatusNotFound ? SMAppServiceStatusNotRegistered : status;
}
