// The framework lives inside the signed app. Load it by absolute bundle URL,
// never via a system installation or a search path. The standalone Blood UI
// tests don't link Sparkle or perform network requests.
#import <AppKit/AppKit.h>

@protocol KAUpdater
- (BOOL)startUpdater:(NSError **)error;
- (void)checkForUpdateInformation;
- (void)checkForUpdates;
@property (readonly) BOOL sessionInProgress;
@end

@protocol KAController
- (instancetype)initWithStartingUpdater:(BOOL)start updaterDelegate:(id)delegate userDriverDelegate:(id)driver;
@property (readonly) id<KAUpdater> updater;
@end

@interface KAUpdates : NSObject
@property (strong) id<KAController> controller;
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
    Class controller = [framework classNamed:@"SPUStandardUpdaterController"];
    updates = [KAUpdates new];
    updates.controller = [[controller alloc] initWithStartingUpdater:NO updaterDelegate:updates userDriverDelegate:nil];
    if ([updates.controller.updater startUpdater:NULL]) return true;
    updates = nil;
    return false;
}

uint8_t ka_sparkle_check(bool start) {
    id<KAUpdater> updater = updates.controller.updater;
    if (!updater) return 12;
    if (start && !updater.sessionInProgress) {
        updates.result = 12;
        [updater checkForUpdateInformation];
    }
    return updater.sessionInProgress ? 1 : updates.result;
}

// Called only with the worker stopped. Keep pumping AppKit until Sparkle
// terminates us for relaunch, or the user cancels and the worker can resume.
void ka_sparkle_install(void) {
    id<KAUpdater> updater = updates.controller.updater;
    [NSApp activateIgnoringOtherApps:YES];
    while (updater.sessionInProgress) {
        @autoreleasepool { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]]; }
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
}
