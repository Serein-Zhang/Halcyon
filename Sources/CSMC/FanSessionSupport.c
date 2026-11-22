#include "FanSessionSupport.h"

#include <Security/AuthorizationTags.h>
#include <Security/SecBase.h>
#include <Security/SecCode.h>
#include <Security/SecStaticCode.h>
#include <stdbool.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

OSStatus CSMCFanValidateExecutable(const char *path, uint8_t *codeIdentity,
                                  size_t capacity, size_t *identityLength) {
    *identityLength = 0;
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
    if (status == errSecSuccess) {
        CFDictionaryRef information = NULL;
        status = SecCodeCopySigningInformation(candidate, kSecCSDefaultFlags, &information);
        if (status == errSecSuccess) {
            CFTypeRef value = information ? CFDictionaryGetValue(information, kSecCodeInfoUnique) : NULL;
            if (!value || CFGetTypeID(value) != CFDataGetTypeID()) {
                status = errSecCSBadObjectFormat;
            } else {
                CFDataRef hash = (CFDataRef)value;
                CFIndex length = CFDataGetLength(hash);
                if (length <= 0 || (size_t)length > capacity) {
                    status = errSecCSBadObjectFormat;
                } else {
                    CFDataGetBytes(hash, CFRangeMake(0, length), codeIdentity);
                    *identityLength = (size_t)length;
                }
            }
        }
        if (information) {
            CFRelease(information);
        }
    }
    CFRelease(candidate);
    return status;
}

OSStatus CSMCFanAuthorize(AuthorizationRef authorization, const char *path, const char *prompt) {

    AuthorizationItem execute = { kAuthorizationRightExecute, strlen(path), (void *)path, 0 };
    AuthorizationRights rights = { 1, &execute };
    AuthorizationItem text = { kAuthorizationEnvironmentPrompt, strlen(prompt), (void *)prompt, 0 };
    AuthorizationEnvironment environment = { 1, &text };
    return AuthorizationCopyRights(authorization, &rights, &environment,
                                   kAuthorizationFlagInteractionAllowed | kAuthorizationFlagExtendRights,
                                   NULL);
}

// The explicitly authorized one-shot launch has no registered service. These APIs are deprecated;
// their failures must reach the caller, not cause a fallback to a shell or other elevation path.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
OSStatus CSMCFanLaunchWorker(AuthorizationRef authorization, const char *path, FILE **channel) {
    *channel = NULL;
    char workerArgument[] = "--fan-worker";
    char *arguments[] = { workerArgument, NULL };
    return AuthorizationExecuteWithPrivileges(authorization, path, kAuthorizationFlagDefaults,
                                               arguments, channel);
}

OSStatus CSMCFanVerifyWorker(void) {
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

int CSMCFanPrepareChannel(int fd) {
    // Authorization Services supplies a connected, anonymous UNIX stream socket, not a listener.
    struct sockaddr_un peer = { 0 };
    socklen_t peerLength = sizeof(peer);
    if (getpeername(fd, (struct sockaddr *)&peer, &peerLength) < 0) {
        return errno;
    }
    int type = 0;
    socklen_t typeLength = sizeof(type);
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &typeLength) < 0) {
        return errno;
    }
    if (peer.sun_family != AF_UNIX || peer.sun_path[0] != '\0' || type != SOCK_STREAM) {
        return EPROTOTYPE;
    }
    int flags = fcntl(fd, F_GETFL);
    const int noSignal = 1;
    if (flags < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 ||
        fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 ||
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, sizeof(noSignal)) < 0) {
        return errno;
    }
    return 0;
}

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "The signal flag must be lock-free");
static _Atomic int stopSignal;

static void recordStopSignal(int signalNumber) {
    atomic_store_explicit(&stopSignal, signalNumber, memory_order_relaxed);
}

int CSMCFanInstallSignalHandlers(void) {
    const int signals[] = { SIGTERM, SIGINT, SIGHUP };
    struct sigaction action = { .sa_handler = recordStopSignal };
    if (sigemptyset(&action.sa_mask) < 0) {
        return errno;
    }
    for (size_t index = 0; index < sizeof(signals) / sizeof(*signals); index++) {
        if (sigaddset(&action.sa_mask, signals[index]) < 0) {
            return errno;
        }
    }
    for (size_t index = 0; index < sizeof(signals) / sizeof(*signals); index++) {
        if (sigaction(signals[index], &action, NULL) < 0) {
            return errno;
        }
    }
    return pthread_sigmask(SIG_UNBLOCK, &action.sa_mask, NULL);
}

int CSMCFanStopSignal(void) {
    return atomic_load_explicit(&stopSignal, memory_order_relaxed);
}
