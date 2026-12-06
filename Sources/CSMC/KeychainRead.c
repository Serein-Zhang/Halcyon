#include "KeychainRead.h"

#include <Security/SecKeychain.h>
#include <pthread.h>

// The interaction flag is process-wide; overlapping calls would restore each
// other's "disabled" value and leave keychain prompts off for the rest of the
// process.
static pthread_mutex_t keychainInteractionLock = PTHREAD_MUTEX_INITIALIZER;

OSStatus CSMCWithoutKeychainUI(OSStatus (^body)(void)) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  pthread_mutex_lock(&keychainInteractionLock);
  Boolean previous = true;
  OSStatus status = SecKeychainGetUserInteractionAllowed(&previous);
  if (status == errSecSuccess) {
    status = SecKeychainSetUserInteractionAllowed(false);
  }
  if (status == errSecSuccess) {
    status = body();
    SecKeychainSetUserInteractionAllowed(previous);
  }
  pthread_mutex_unlock(&keychainInteractionLock);
#pragma clang diagnostic pop
  return status;
}
