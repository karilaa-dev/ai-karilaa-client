// Exercise the two approval callbacks through the same driver switch the app
// uses, checking the ABI against the headers from the pinned Sparkle release.
#import <Sparkle/Sparkle.h>
#import "../platform/macos/sparkle.m"

@interface ProbeUpdater : NSObject
@property NSInteger installs;
@property NSInteger acknowledgements;
@end

@implementation ProbeUpdater
- (BOOL)sessionInProgress { return NO; }
- (void)checkForUpdates {
    id<SPUUserDriver> driver = (id)updates.driver;
    void (^choose)(SPUUserUpdateChoice) = ^(SPUUserUpdateChoice choice) {
        if (choice == SPUUserUpdateChoiceInstall) self.installs++;
    };
    void (^done)(void) = ^{ self.acknowledgements++; };
    id stub = [NSObject new];
    [driver showUpdateFoundWithAppcastItem:stub state:stub reply:choose];
    [driver showReadyToInstallAndRelaunch:choose];
    [driver showUpdaterError:stub acknowledgement:done];
    [driver showUpdateNotFoundWithError:stub acknowledgement:done];
    [driver showUpdateInstalledAndRelaunched:YES acknowledgement:done];
}
@end

int main(void) {
    @autoreleasepool {
        ProbeUpdater *probe = [ProbeUpdater new];
        id standard = [NSObject new];
        updates = [KAUpdates new];
        updates.updater = (id)probe;
        updates.driver = [KADriver new];
        updates.driver.target = standard;
        ka_sparkle_install(true);
        return probe.installs == 2 && probe.acknowledgements == 3 && updates.driver.target == standard ? 0 : 1;
    }
}
