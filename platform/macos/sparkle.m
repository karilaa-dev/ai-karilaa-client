// The framework lives inside the signed app. Load it by absolute bundle URL,
// never via a system installation or a search path. The standalone Blood UI
// tests don't link Sparkle or perform network requests.
#import <AppKit/AppKit.h>

@protocol KAUpdater
- (instancetype)initWithHostBundle:(NSBundle *)host applicationBundle:(NSBundle *)app userDriver:(id)driver delegate:(id)delegate;
- (BOOL)startUpdater:(NSError **)error;
- (void)checkForUpdateInformation;
- (void)checkForUpdates;
@property (readonly) BOOL sessionInProgress;
@end

@protocol KAStandardDriver
- (instancetype)initWithHostBundle:(NSBundle *)host delegate:(id)delegate;
@end

// SPUUserDriver callbacks run on the main thread. The user has already
// approved this install at startup or on the paired website. Sparkle still
// selects and verifies the release and manages installation and relaunch.
enum { KAInstall = 1 }; // SPUUserUpdateChoiceInstall in Sparkle 2.x
@interface KAApprovedDriver : NSObject
@end

@implementation KAApprovedDriver
- (void)showUpdateFoundWithAppcastItem:(id)item state:(id)state reply:(void (^)(NSInteger))reply { reply(KAInstall); }
- (void)showReadyToInstallAndRelaunch:(void (^)(NSInteger))reply { reply(KAInstall); }
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))done { done(); }
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))done { done(); }
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))done { done(); }
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancel {}
- (void)showUpdateReleaseNotesWithDownloadData:(id)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)size {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {}
- (void)showDownloadDidStartExtractingUpdate {}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {}
- (void)dismissUpdateInstallation {}
@end

// Sparkle supports a single updater per bundle. Route callbacks to the
// standard driver except for an update approved at startup or on the website.
@interface KADriver : NSObject
@property (strong) id target;
@end

@implementation KADriver
- (BOOL)respondsToSelector:(SEL)sel { return [super respondsToSelector:sel] || [self.target respondsToSelector:sel]; }
- (id)forwardingTargetForSelector:(SEL)sel { return self.target; }
@end

@interface KAUpdates : NSObject
@property (strong) id<KAUpdater> updater;
@property (strong) KADriver *driver;
@property uint8_t result;
@end

@implementation KAUpdates
- (void)updater:(id)updater didFindValidUpdate:(id)item { self.result = 10; }
- (void)updaterDidNotFindUpdate:(id)updater error:(NSError *)error { self.result = 0; }
- (void)updater:(id)updater didFinishUpdateCycleForUpdateCheck:(NSInteger)check error:(NSError *)error {
    // SUNoUpdateError is a successful check for the latest version.
    if (error && error.code != 1001) self.result = 12;
}
@end

static KAUpdates *updates;

bool ka_sparkle_start(void) {
    NSURL *url = [NSBundle.mainBundle.privateFrameworksURL URLByAppendingPathComponent:@"Sparkle.framework"];
    NSBundle *framework = [NSBundle bundleWithURL:url];
    if (![framework load]) return false;
    NSBundle *host = NSBundle.mainBundle;
    Class standard = [framework classNamed:@"SPUStandardUserDriver"];
    Class updater = [framework classNamed:@"SPUUpdater"];
    if (!standard || !updater) return false;
    updates = [KAUpdates new];
    updates.driver = [KADriver new];
    updates.driver.target = [(id<KAStandardDriver>)[standard alloc] initWithHostBundle:host delegate:nil];
    updates.updater = [(id<KAUpdater>)[updater alloc] initWithHostBundle:host applicationBundle:host
                                                          userDriver:updates.driver delegate:updates];
    if (updates.driver.target && [updates.updater startUpdater:NULL]) return true;
    updates = nil;
    return false;
}

uint8_t ka_sparkle_check(bool start) {
    id<KAUpdater> updater = updates.updater;
    if (!updater) return 12;
    if (start && !updater.sessionInProgress) {
        updates.result = 12;
        [updater checkForUpdateInformation];
    }
    return updater.sessionInProgress ? 1 : updates.result;
}

// Called only with the worker stopped. Keep pumping AppKit until Sparkle
// terminates us for relaunch, or the user cancels and the worker can resume.
void ka_sparkle_install(bool approved) {
    id<KAUpdater> updater = updates.updater;
    if (!approved) [NSApp activateIgnoringOtherApps:YES];
    while (updater.sessionInProgress) {
        @autoreleasepool { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]]; }
    }
    id standard = updates.driver.target;
    if (approved) {
        NSURL *parent = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
        if (![NSFileManager.defaultManager isWritableFileAtPath:parent.path]) return;
        updates.driver.target = [KAApprovedDriver new];
    }
    [updater checkForUpdates];
    while (updater.sessionInProgress) {
        @autoreleasepool {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                untilDate:[NSDate dateWithTimeIntervalSinceNow:0.1] inMode:NSDefaultRunLoopMode dequeue:YES];
            if (event) [NSApp sendEvent:event];
            [NSApp updateWindows];
        }
    }
    updates.driver.target = standard;
}
