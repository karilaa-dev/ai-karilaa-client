#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>

// UI-affecting calls execute on Blood's window thread, including the callback
// from the system microphone prompt. Nothing asks for permission at launch.
static AVAudioRecorder *recorder;
static NSURL *recording;
static BOOL authorizing;
static NSUInteger generation;

uint64_t chat_native_preferences(void) {
    @autoreleasepool {
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        NSString *lang = NSLocale.preferredLanguages.firstObject;
        uint64_t language = [lang hasPrefix:@"ru"] ? 1 : [lang hasPrefix:@"uk"] ? 2 : 0;
        BOOL dark = [prefs objectForKey:@"ChatDark"] ? [prefs boolForKey:@"ChatDark"] :
            [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
                isEqual:NSAppearanceNameDarkAqua];
        return language | (dark ? 4 : 0) | ([prefs boolForKey:@"ChatBurgundy"] ? 8 : 0) |
            ([prefs boolForKey:@"ChatCollapsed"] ? 16 : 0);
    }
}

void chat_native_save(uint64_t bits) {
    @autoreleasepool {
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        [prefs setBool:(bits & 4) != 0 forKey:@"ChatDark"];
        [prefs setBool:(bits & 8) != 0 forKey:@"ChatBurgundy"];
        [prefs setBool:(bits & 16) != 0 forKey:@"ChatCollapsed"];
    }
}

void chat_native_activate(void) {
    @autoreleasepool {
        [NSApp activate];
        [NSApp.mainWindow makeKeyAndOrderFront:nil];
    }
}

static uint64_t copy_path(NSURL *url, unsigned char *out, size_t cap) {
    if (!url || !url.fileURL) return 0;
    NSData *path = [url.path dataUsingEncoding:NSUTF8StringEncoding];
    if (!path || path.length > cap) return 0;
    memcpy(out, path.bytes, path.length);
    return path.length;
}

uint64_t chat_native_select(unsigned char *out, size_t cap) {
    @autoreleasepool {
        NSOpenPanel *panel = NSOpenPanel.openPanel;
        panel.canChooseDirectories = NO;
        panel.canChooseFiles = YES;
        panel.allowsMultipleSelection = NO;
        panel.resolvesAliases = YES;
        if ([panel runModal] != NSModalResponseOK) return 0;
        return copy_path(panel.URL, out, cap);
    }
}

static void release_audio(void) {
    generation++;
    authorizing = NO;
    [recorder stop];
    recorder = nil;
    if (recording) [NSFileManager.defaultManager removeItemAtURL:recording error:nil];
    recording = nil;
}

static void start_audio(void) {
    recording = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"chat-%@.m4a", NSUUID.UUID.UUIDString]]];
    NSDictionary *settings = @{AVFormatIDKey:@(kAudioFormatMPEG4AAC), AVSampleRateKey:@24000,
                                AVNumberOfChannelsKey:@1, AVEncoderBitRateKey:@64000};
    recorder = [[AVAudioRecorder alloc] initWithURL:recording settings:settings error:nil];
    if (![recorder recordForDuration:601.0]) { release_audio(); return; }
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:recording.path error:nil];
}

// 0 polls, 1 starts after explicit permission, 2 discards.
uint64_t chat_native_record(uint64_t action) {
    @autoreleasepool {
        if (action == 2) { release_audio(); return 0; }
        if (action == 1) {
            release_audio();
            AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
            if (status == AVAuthorizationStatusAuthorized) start_audio();
            else if (status == AVAuthorizationStatusNotDetermined) {
                authorizing = YES;
                const NSUInteger current = generation;
                [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (current != generation) return;
                        authorizing = NO;
                        if (granted) start_audio();
                    });
                }];
            }
        }
        return authorizing ? 2 : recorder.isRecording ? 1 : 0;
    }
}

uint64_t chat_native_finish(unsigned char *out, size_t cap) {
    @autoreleasepool {
        if (!recorder || !recording) return 0;
        [recorder stop];
        recorder = nil;
        return copy_path(recording, out, cap);
    }
}
