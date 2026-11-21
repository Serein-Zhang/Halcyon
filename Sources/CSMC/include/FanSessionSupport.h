#ifndef MISTWHISPER_FAN_SESSION_SUPPORT_H
#define MISTWHISPER_FAN_SESSION_SUPPORT_H

#include <Security/Authorization.h>
#include <stdio.h>

OSStatus CSMCFanValidateExecutable(const char * _Nonnull path);
OSStatus CSMCFanAuthorize(const char * _Nonnull path, const char * _Nonnull prompt,
                         AuthorizationRef _Nullable * _Nonnull authorization);
OSStatus CSMCFanLaunchWorker(AuthorizationRef _Nonnull authorization, const char * _Nonnull path,
                            FILE * _Nullable * _Nonnull channel);
OSStatus CSMCFanVerifyWorker(void);

// Return a POSIX error number on failure, or zero on success.
int CSMCFanPrepareChannel(int descriptor);
int CSMCFanInstallSignalHandlers(void);
int CSMCFanStopSignal(void);

#endif
