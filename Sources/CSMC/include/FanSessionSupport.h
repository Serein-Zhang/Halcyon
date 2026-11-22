#ifndef MISTWHISPER_FAN_SESSION_SUPPORT_H
#define MISTWHISPER_FAN_SESSION_SUPPORT_H

#include <Security/Authorization.h>
#include <stdio.h>
#include <stdint.h>

#define CSMC_FAN_CODE_IDENTITY_MAX_SIZE 64

OSStatus CSMCFanValidateExecutable(const char * _Nonnull path, uint8_t * _Nonnull codeIdentity,
                                  size_t capacity, size_t * _Nonnull identityLength);
OSStatus CSMCFanAuthorize(AuthorizationRef _Nonnull authorization, const char * _Nonnull path,
                         const char * _Nonnull prompt);
OSStatus CSMCFanLaunchWorker(AuthorizationRef _Nonnull authorization, const char * _Nonnull path,
                            FILE * _Nullable * _Nonnull channel);
OSStatus CSMCFanVerifyWorker(void);

// Return a POSIX error number on failure, or zero on success.
int CSMCFanPrepareChannel(int descriptor);
int CSMCFanInstallSignalHandlers(void);
int CSMCFanStopSignal(void);

#endif
