#import <AppKit/AppKit.h>
#import <Sparkle/Sparkle.h>
#import <dispatch/dispatch.h>
#include <unistd.h>

@class SmokeAppDelegate;

static NSString *SmokeStatePath(void)
{
    id path = NSBundle.mainBundle.infoDictionary[@"SmokeStatePath"];
    return [path isKindOfClass:NSString.class] ? path : nil;
}

static void SmokeLog(NSString *message)
{
    NSString *path = SmokeStatePath();
    if (path == nil) {
        return;
    }

    NSString *line = [[message stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByAppendingString:@"\n"];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    @synchronized (NSFileHandle.class) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:@{NSFilePosixPermissions: @0600}];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (handle != nil) {
            [handle seekToEndOfFile];
            [handle writeData:data];
            [handle closeFile];
        }
    }
}

@interface SmokeUserDriver : NSObject <SPUUserDriver>
@property(nonatomic, weak) SmokeAppDelegate *delegate;
@end

@interface SmokeAppDelegate : NSObject <NSApplicationDelegate, SPUUpdaterDelegate>
@property(nonatomic, strong) SPUUpdater *updater;
@property(nonatomic, strong) SmokeUserDriver *userDriver;
- (void)recordFailure:(NSError *)error acknowledgement:(void (^)(void))acknowledgement;
@end

@implementation SmokeUserDriver

- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply
{
    (void)request;
    reply([[SUUpdatePermissionResponse alloc] initWithAutomaticUpdateChecks:NO sendSystemProfile:NO]);
}

- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancellation
{
    (void)cancellation;
    SmokeLog(@"user-initiated-check");
}

- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)appcastItem state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply
{
    (void)appcastItem;
    (void)state;
    SmokeLog(@"update-found; auto-approving temporary fixture update");
    reply(SPUUserUpdateChoiceInstall);
}

- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)downloadData
{
    (void)downloadData;
}

- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error
{
    SmokeLog([NSString stringWithFormat:@"release-notes-error: %@", error.localizedDescription]);
}

- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))acknowledgement
{
    [self.delegate recordFailure:error acknowledgement:acknowledgement];
}

- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))acknowledgement
{
    [self.delegate recordFailure:error acknowledgement:acknowledgement];
}

- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancellation
{
    (void)cancellation;
    SmokeLog(@"download-started");
}

- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)expectedContentLength
{
    SmokeLog([NSString stringWithFormat:@"download-length: %llu", expectedContentLength]);
}

- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length
{
    (void)length;
}

- (void)showDownloadDidStartExtractingUpdate
{
    SmokeLog(@"extraction-started");
}

- (void)showExtractionReceivedProgress:(double)progress
{
    (void)progress;
}

- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))installUpdateHandler
{
    SmokeLog(@"install-and-relaunch-approved");
    installUpdateHandler(SPUUserUpdateChoiceInstall);
}

- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)applicationTerminated retryTerminatingApplication:(void (^)(void))retryTerminatingApplication
{
    (void)applicationTerminated;
    (void)retryTerminatingApplication;
    SmokeLog(@"installer-started");
}

- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))acknowledgement
{
    SmokeLog([NSString stringWithFormat:@"update-installed; relaunched=%@", relaunched ? @"yes" : @"no"]);
    acknowledgement();
}

- (void)dismissUpdateInstallation
{
    SmokeLog(@"update-installation-dismissed");
}

@end

@implementation SmokeAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    (void)notification;
    NSString *build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"];
    SmokeLog([NSString stringWithFormat:@"launch build=%@ pid=%d bundle=%@", build, getpid(), NSBundle.mainBundle.bundleURL.path]);

    if ([build isEqualToString:@"2"]) {
        SmokeLog(@"restarted-from-installed-build-2");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [NSApp terminate:nil];
        });
        return;
    }
    if (![build isEqualToString:@"1"]) {
        SmokeLog([NSString stringWithFormat:@"unexpected-build: %@", build]);
        [NSApp terminate:nil];
        return;
    }

    self.userDriver = [[SmokeUserDriver alloc] init];
    self.userDriver.delegate = self;
    self.updater = [[SPUUpdater alloc] initWithHostBundle:NSBundle.mainBundle applicationBundle:NSBundle.mainBundle userDriver:self.userDriver delegate:self];
    self.updater.sendsSystemProfile = NO;

    NSError *error = nil;
    if (![self.updater startUpdater:&error]) {
        SmokeLog([NSString stringWithFormat:@"start-updater-failed: %@", error.localizedDescription]);
        [NSApp terminate:nil];
        return;
    }
    [self.updater checkForUpdates];
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
    (void)notification;
    SmokeLog([NSString stringWithFormat:@"terminate build=%@ pid=%d", NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"], getpid()]);
}

- (void)recordFailure:(NSError *)error acknowledgement:(void (^)(void))acknowledgement
{
    SmokeLog([NSString stringWithFormat:@"update-failure domain=%@ code=%ld message=%@", error.domain, (long)error.code, error.localizedDescription]);
    acknowledgement();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSApp terminate:nil];
    });
}

- (BOOL)updater:(SPUUpdater *)updater mayPerformUpdateCheck:(SPUUpdateCheck)updateCheck error:(NSError * _Nullable __autoreleasing *)error
{
    (void)updater;
    (void)updateCheck;
    (void)error;
    return YES;
}

- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error
{
    (void)updater;
    SmokeLog([NSString stringWithFormat:@"delegate-abort domain=%@ code=%ld message=%@", error.domain, (long)error.code, error.localizedDescription]);
}

- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)updateCheck error:(NSError *)error
{
    (void)updater;
    (void)updateCheck;
    if (error != nil) {
        SmokeLog([NSString stringWithFormat:@"delegate-cycle-error domain=%@ code=%ld message=%@", error.domain, (long)error.code, error.localizedDescription]);
    } else {
        SmokeLog(@"delegate-cycle-finished");
    }
}

@end

int main(void)
{
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyProhibited];
        SmokeAppDelegate *delegate = [[SmokeAppDelegate alloc] init];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}
