// Helper installation, direct (website) edition only; App Store builds (-DAPP_STORE) compile
// none of it.
#ifndef APP_STORE
#include "PrivilegedLaunch.h"

#include <Security/AuthorizationTags.h>
#include <Security/SecBase.h>
#include <Security/SecCode.h>
#include <Security/SecStaticCode.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

OSStatus CSMCValidateExecutable(const char *path) {
    // Bind the pathname to the kernel's running executable, never argv or the environment.
    char runningPath[PROC_PIDPATHINFO_MAXSIZE];
    char canonicalPath[PATH_MAX];
    if (path[0] != '/' || proc_pidpath(getpid(), runningPath, sizeof(runningPath)) <= 0 ||
        !realpath(runningPath, canonicalPath) || strcmp(path, canonicalPath) != 0) {
        return errSecCSNoSuchCode;
    }
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) {
        return errSecCSNoSuchCode;
    }
    struct stat file;
    uint32_t magic = 0;
    bool executable = fstat(fd, &file) == 0 && S_ISREG(file.st_mode) &&
        (file.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH)) != 0 &&
        pread(fd, &magic, sizeof(magic), 0) == sizeof(magic);
    close(fd);
    if (!executable || (magic != MH_MAGIC_64 && magic != MH_CIGAM_64 &&
                        magic != FAT_MAGIC && magic != FAT_CIGAM &&
                        magic != FAT_MAGIC_64 && magic != FAT_CIGAM_64)) {
        return errSecCSBadObjectFormat;
    }

    SecCodeRef running = NULL;
    OSStatus status = SecCodeCopySelf(kSecCSDefaultFlags, &running);
    if (status != errSecSuccess) {
        return status;
    }
    status = SecCodeCheckValidity(running, kSecCSDefaultFlags, NULL);
    CFRelease(running);
    if (status != errSecSuccess) {
        return status;
    }
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), false);
    if (!url) {
        return errSecParam;
    }
    SecStaticCodeRef candidate = NULL;
    status = SecStaticCodeCreateWithPath(url, kSecCSDefaultFlags, &candidate);
    CFRelease(url);
    if (status != errSecSuccess) {
        return status;
    }
    status = SecStaticCodeCheckValidity(candidate, kSecCSStrictValidate, NULL);
    CFRelease(candidate);
    return status;
}

OSStatus CSMCAuthorize(AuthorizationRef authorization, const char *path, const char *prompt) {
    AuthorizationItem execute = { kAuthorizationRightExecute, strlen(path), (void *)path, 0 };
    AuthorizationRights rights = { 1, &execute };
    AuthorizationItem text = { kAuthorizationEnvironmentPrompt, strlen(prompt), (void *)prompt, 0 };
    AuthorizationEnvironment environment = { 1, &text };
    return AuthorizationCopyRights(authorization, &rights, &environment,
                                   kAuthorizationFlagInteractionAllowed | kAuthorizationFlagExtendRights,
                                   NULL);
}

// The authorized one-shot launch has no registered service. These APIs are deprecated;
// their failures must reach the caller, not cause a fallback to a shell or other elevation path.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
OSStatus CSMCLaunchPrivileged(AuthorizationRef authorization, const char *path, const char *argument,
                              FILE **output) {
    *output = NULL;
    char *arguments[] = { (char *)argument, NULL };
    return AuthorizationExecuteWithPrivileges(authorization, path, kAuthorizationFlagDefaults,
                                              arguments, output);
}

OSStatus CSMCVerifyPrivilegedLaunch(void) {
    if (geteuid() != 0) {
        return errAuthorizationDenied;
    }
    AuthorizationRef authorization = NULL;
    OSStatus status = AuthorizationCopyPrivilegedReference(&authorization, kAuthorizationFlagDefaults);
    if (status != errAuthorizationSuccess) {
        return status;
    }
    if (!authorization) {
        return errAuthorizationInvalidRef;
    }
    AuthorizationFree(authorization, kAuthorizationFlagDefaults);
    return errAuthorizationSuccess;
}
#pragma clang diagnostic pop
#endif
