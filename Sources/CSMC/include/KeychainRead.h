#ifndef HALCYON_KEYCHAIN_READ_H
#define HALCYON_KEYCHAIN_READ_H

#include <Security/SecBase.h>

/* Runs `body` (one or more SecItem calls) with keychain user interaction turned off, so an item
   whose access list does not trust this build, or a locked keychain, fails (typically
   errSecAuthFailed or errSecInteractionNotAllowed) instead of showing a prompt. The file-based
   login keychain ignores LAContext.interactionNotAllowed and kSecUseAuthenticationUIFail; only this
   process-wide switch suppresses its prompts, and it is restored before returning. Call from one
   thread only. Returns the switch's own error if it cannot be changed, otherwise `body`'s status. */
OSStatus CSMCWithoutKeychainUI(OSStatus (^ _Nonnull __attribute__((noescape)) body)(void));

#endif
