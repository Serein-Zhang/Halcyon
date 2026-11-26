#ifndef FANFOLD_PRIVILEGED_LAUNCH_H
#define FANFOLD_PRIVILEGED_LAUNCH_H

/* Helper installation, direct (website) edition only: App Store builds (-DAPP_STORE) declare none
 * of it. */
#ifndef APP_STORE
#include <Security/Authorization.h>
#include <stdio.h>

/* `path` must be the canonical path of this process's running, validly signed Mach-O executable. */
OSStatus CSMCValidateExecutable(const char * _Nonnull path);
/* Requests the right to execute `path` with administrator privileges, showing `prompt`. */
OSStatus CSMCAuthorize(AuthorizationRef _Nonnull authorization, const char * _Nonnull path,
                       const char * _Nonnull prompt);
/* In the launched process: succeeds only for root launched through an authorized one-shot launch. */
OSStatus CSMCVerifyPrivilegedLaunch(void);
/* Runs `path argument` as root; `output` receives the child's standard output. */
OSStatus CSMCLaunchPrivileged(AuthorizationRef _Nonnull authorization, const char * _Nonnull path,
                              const char * _Nonnull argument, FILE * _Nullable * _Nonnull output);
#endif

#endif
