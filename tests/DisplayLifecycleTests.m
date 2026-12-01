#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <stdatomic.h>

@interface TestMode : NSObject
@property(nonatomic) size_t width;
@property(nonatomic) size_t height;
@property(nonatomic) size_t scale;
@property(nonatomic) double rate;
@end
@implementation TestMode
@end

static TestMode *currentMode;
static NSArray<TestMode *> *availableModes;
static TestMode *rejectedMode;
static BOOL mirrored;
static BOOL virtualMirrorSource;
static BOOL online = YES;
static NSInteger configurationRequests;
static dispatch_semaphore_t allowCreation;
static atomic_int initializationCount;
static atomic_int initializedOnMainThread;

static TestMode *Mode(size_t width, size_t height, size_t scale, double rate) {
    TestMode *mode = [TestMode new];
    mode.width = width;
    mode.height = height;
    mode.scale = scale;
    mode.rate = rate;
    return mode;
}

static CGDisplayModeRef RetainMode(TestMode *mode) {
    return mode ? (CGDisplayModeRef)CFBridgingRetain(mode) : NULL;
}

static CGDisplayModeRef CopyMode(CGDirectDisplayID displayID) { return RetainMode(currentMode); }
static CFArrayRef CopyModes(CGDirectDisplayID displayID, CFDictionaryRef options) {
    return (CFArrayRef)CFBridgingRetain(availableModes);
}
static size_t ModeWidth(CGDisplayModeRef mode) { return ((__bridge TestMode *)mode).width; }
static size_t ModeHeight(CGDisplayModeRef mode) { return ((__bridge TestMode *)mode).height; }
static size_t ModePixelWidth(CGDisplayModeRef mode) { return ModeWidth(mode) * ((__bridge TestMode *)mode).scale; }
static size_t ModePixelHeight(CGDisplayModeRef mode) { return ModeHeight(mode) * ((__bridge TestMode *)mode).scale; }
static double ModeRate(CGDisplayModeRef mode) { return ((__bridge TestMode *)mode).rate; }
static void ReleaseMode(CGDisplayModeRef mode) { CFRelease(mode); }
static boolean_t IsOnline(CGDirectDisplayID displayID) { return online && displayID != 0; }
static boolean_t IsMirrored(CGDirectDisplayID displayID) { return mirrored; }
static CGDirectDisplayID MirroredDisplay(CGDirectDisplayID displayID) {
    if (!mirrored) return kCGNullDirectDisplay;
    if (virtualMirrorSource) return displayID == 5252 ? 4242 : kCGNullDirectDisplay;
    return displayID == 4242 ? 5252 : kCGNullDirectDisplay;
}
static CGError GetOnlineDisplays(uint32_t maximum, CGDirectDisplayID *ids, uint32_t *count) {
    *count = MIN(maximum, 2);
    if (*count > 0) ids[0] = 4242;
    if (*count > 1) ids[1] = 5252;
    return kCGErrorSuccess;
}
static CGError BeginConfiguration(CGDisplayConfigRef *config) {
    configurationRequests++;
    *config = (CGDisplayConfigRef)&configurationRequests;
    return kCGErrorSuccess;
}
static CGError SetDisplayMode(CGDisplayConfigRef config, CGDirectDisplayID display, CGDisplayModeRef mode,
                              CFDictionaryRef options) {
    TestMode *target = (__bridge TestMode *)mode;
    if (target == rejectedMode) return kCGErrorFailure;
    currentMode = target;
    return kCGErrorSuccess;
}
static CGError CancelConfiguration(CGDisplayConfigRef config) { return kCGErrorSuccess; }
static CGError CompleteConfiguration(CGDisplayConfigRef config, CGConfigureOption option) { return kCGErrorSuccess; }
static CGError ConfigureMirror(CGDisplayConfigRef config, CGDirectDisplayID display, CGDirectDisplayID primary) {
    CGDirectDisplayID follower = virtualMirrorSource ? 5252 : 4242;
    if (display != follower || primary != kCGNullDirectDisplay) return kCGErrorFailure;
    mirrored = NO;
    return kCGErrorSuccess;
}

static Class RuntimeClass(NSString *name) {
    if ([name isEqualToString:@"CGVirtualDisplay"]) return NSClassFromString(@"TestNativeDisplay");
    if ([name isEqualToString:@"CGVirtualDisplayDescriptor"]) return NSClassFromString(@"TestDescriptor");
    if ([name isEqualToString:@"CGVirtualDisplayMode"]) return NSClassFromString(@"TestVirtualMode");
    if ([name isEqualToString:@"CGVirtualDisplaySettings"]) return NSClassFromString(@"TestSettings");
    return NSClassFromString(name);
}

#define main virtualDisplayAppMain
#define NSClassFromString RuntimeClass
#define CGDisplayCopyDisplayMode CopyMode
#define CGDisplayCopyAllDisplayModes CopyModes
#define CGDisplayModeGetWidth ModeWidth
#define CGDisplayModeGetHeight ModeHeight
#define CGDisplayModeGetPixelWidth ModePixelWidth
#define CGDisplayModeGetPixelHeight ModePixelHeight
#define CGDisplayModeGetRefreshRate ModeRate
#define CGDisplayModeRelease ReleaseMode
#define CGDisplayIsOnline IsOnline
#define CGDisplayIsInMirrorSet IsMirrored
#define CGDisplayMirrorsDisplay MirroredDisplay
#define CGGetOnlineDisplayList GetOnlineDisplays
#define CGBeginDisplayConfiguration BeginConfiguration
#define CGConfigureDisplayWithDisplayMode SetDisplayMode
#define CGConfigureDisplayMirrorOfDisplay ConfigureMirror
#define CGCancelDisplayConfiguration CancelConfiguration
#define CGCompleteDisplayConfiguration CompleteConfiguration
#include "../Sources/main.m"
#undef main

@interface TestDescriptor : NSObject <VirtualDisplayDescriptor>
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) uint32_t maxPixelsWide;
@property(nonatomic) uint32_t maxPixelsHigh;
@property(nonatomic) CGPoint whitePoint;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) void (^terminationHandler)(id, NSError *);
@property(nonatomic, copy) NSString *name;
@property(nonatomic) uint32_t vendorID;
@property(nonatomic) uint32_t productID;
@property(nonatomic) uint32_t serialNum;
@end
@implementation TestDescriptor
@end

@interface TestVirtualMode : NSObject <VirtualDisplayMode>
@end
@implementation TestVirtualMode
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)refreshRate {
    return [super init];
}
@end

@interface TestSettings : NSObject <VirtualDisplaySettings>
@property(nonatomic) uint32_t hiDPI;
@property(nonatomic, copy) NSArray *modes;
@end
@implementation TestSettings
@end

@interface TestNativeDisplay : NSObject <VirtualDisplay>
@end
@implementation TestNativeDisplay
- (instancetype)initWithDescriptor:(id<VirtualDisplayDescriptor>)descriptor {
    atomic_fetch_add(&initializationCount, 1);
    atomic_store(&initializedOnMainThread, NSThread.isMainThread);
    if (allowCreation) dispatch_semaphore_wait(allowCreation, DISPATCH_TIME_FOREVER);
    return [super init];
}
- (BOOL)applySettings:(id<VirtualDisplaySettings>)settings { return settings.modes.count > 0; }
- (CGDirectDisplayID)displayID { return 4242; }
@end

@interface TestApp : VirtualDisplayApp
@property(nonatomic) NSUInteger saves;
@end
@implementation TestApp
- (void)refreshMenu {}
- (void)recordInitialSetup { self.firstSetupPending = NO; }
- (void)savePreset:(NSUInteger)presetIndex refreshRate:(NSUInteger)rateIndex {
    self.saves++;
    self.selectedPreset = presetIndex;
    self.selectedRefreshRateIndex = rateIndex;
}
@end

#define CHECK(condition) do { \
    if (!(condition)) { fprintf(stderr, "Failed at line %d: %s\n", __LINE__, #condition); exit(1); } \
} while (0)

static TestApp *PreparingDisplay(NSUInteger preset, NSUInteger rate) {
    TestApp *app = [TestApp new];
    app.display = [TestNativeDisplay new];
    app.creating = YES;
    app.desiredActive = YES;
    app.selectedPreset = preset;
    app.selectedRefreshRateIndex = rate;
    app.requestedPreset = preset;
    app.requestedRefreshRateIndex = rate;
    currentMode = nil;
    availableModes = @[];
    rejectedMode = nil;
    mirrored = NO;
    virtualMirrorSource = NO;
    online = YES;
    configurationRequests = 0;
    return app;
}

static BOOL RunUntil(NSTimeInterval timeout, BOOL (^condition)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && deadline.timeIntervalSinceNow > 0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    return condition();
}

static void TestLateMode(void) {
    TestApp *app = PreparingDisplay(3, defaultRefreshRateIndex);
    TestMode *old = Mode(2560, 1440, 1, 120);
    TestMode *target = Mode(2560, 1600, 1, 120);
    for (NSInteger tick = 1; tick <= 31; tick++) {
        online = tick > 2;
        currentMode = tick < 29 ? old : target;
        [app checkDisplay:nil];
    }
    CHECK(app.display && !app.creating && app.saves == 1 && !app.errorText);
    puts("PASS: late 16:10 mode stabilizes without removing the display");
}

static void TestFallback(void) {
    TestApp *app = PreparingDisplay(3, defaultRefreshRateIndex);
    currentMode = Mode(2560, 1440, 1, 60);
    TestMode *usable = Mode(2560, 1600, 1, 90);
    availableModes = @[usable];
    for (NSInteger tick = 0; tick < 40 && app.creating; tick++) [app checkDisplay:nil];
    CHECK(app.display && !app.creating && app.saves == 0 && currentMode == usable);
    CHECK(app.selectedPreset == 3 && app.selectedRefreshRateIndex == defaultRefreshRateIndex);
    puts("PASS: 90 Hz fallback keeps 16:10 and preserves the saved 120 Hz preference");
}

static void TestRetainAndRestoreDisplay(void) {
    TestApp *app = PreparingDisplay(3, defaultRefreshRateIndex);
    TestMode *previous = Mode(2560, 1440, 1, 120);
    currentMode = previous;
    [app beginVerification:3 refreshRate:defaultRefreshRateIndex fallback:NO];
    for (NSInteger tick = 0; tick < modeVerificationDeadline; tick++) [app checkDisplay:nil];
    CHECK(app.display && !app.creating && app.saves == 0 && app.errorText);

    TestMode *target = Mode(2560, 1600, 1, 120);
    currentMode = Mode(1920, 1200, 1, 120);
    availableModes = @[target, previous];
    rejectedMode = target;
    app.previousMode = RetainMode(previous);
    [app beginVerification:3 refreshRate:defaultRefreshRateIndex fallback:NO];
    for (NSInteger tick = 0; tick < modeVerificationDeadline; tick++) [app checkDisplay:nil];
    CHECK(app.display && !app.creating && currentMode == previous && app.saves == 0);
    puts("PASS: validation failure keeps a usable display and a failed user switch restores the prior mode");
}

static void TestMirroring(void) {
    TestApp *app = PreparingDisplay(3, defaultRefreshRateIndex);
    currentMode = Mode(2560, 1440, 1, 120);
    mirrored = YES;
    [app checkDisplay:nil];
    CHECK(app.display && !app.creating && configurationRequests == 0 && app.errorText);
    puts("PASS: creation preserves an existing mirror arrangement");

    app = PreparingDisplay(3, defaultRefreshRateIndex);
    app.firstSetupPending = YES;
    app.canExtendInitialGroup = YES;
    currentMode = Mode(2560, 1440, 1, 120);
    TestMode *extended = Mode(2560, 1600, 1, 120);
    availableModes = @[extended];
    mirrored = YES;
    virtualMirrorSource = YES;
    for (NSInteger tick = 0; tick < 12 && app.creating; tick++) [app checkDisplay:nil];
    CHECK(app.display && !app.creating && app.saves == 1 && !mirrored && currentMode == extended);
    puts("PASS: initial setup extends the new virtual display and verifies its requested mode");
}

static void TestWake(void) {
    TestApp *app = PreparingDisplay(defaultPreset, defaultRefreshRateIndex);
    app.creating = NO;
    currentMode = Mode(2560, 1440, 1, 120);
    TestMode *saved = Mode(2560, 1600, 1, 120);
    availableModes = @[saved];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *priorArguments = [defaults volatileDomainForName:NSArgumentDomain];
    [defaults removeVolatileDomainForName:NSArgumentDomain];
    [defaults setVolatileDomain:@{presetDefaultsKey: @"2560x1600@1", refreshRateDefaultsKey: @120}
                       forName:NSArgumentDomain];
    [app systemDidWakeOrActivate:nil];
    CHECK(RunUntil(3.0, ^BOOL { return app.saves == 1; }));
    CHECK(currentMode == saved && app.selectedPreset == 3);
    [defaults removeVolatileDomainForName:NSArgumentDomain];
    if (priorArguments) [defaults setVolatileDomain:priorArguments forName:NSArgumentDomain];
    puts("PASS: wake restores the saved 2560 × 1600 mode");
}

static void TestCreationTimeout(void) {
    TestApp *app = [TestApp new];
    app.desiredActive = YES;
    allowCreation = dispatch_semaphore_create(0);
    atomic_store(&initializationCount, 0);
    atomic_store(&initializedOnMainThread, -1);
    __block BOOL mainQueueResponsive = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC * 50), dispatch_get_main_queue(), ^{
        mainQueueResponsive = YES;
    });
    [app startDisplay];
    CHECK(RunUntil(1.0, ^BOOL { return mainQueueResponsive && atomic_load(&initializationCount) == 1; }));
    CHECK(atomic_load(&initializedOnMainThread) == 0);
    [app startDisplay];
    CHECK(RunUntil(displayCreationTimeout + 1.0, ^BOOL { return app.errorText != nil; }));
    CHECK(app.creationInFlight && !app.creating && !app.display && atomic_load(&initializationCount) == 1);
    dispatch_semaphore_signal(allowCreation);
    CHECK(RunUntil(2.0, ^BOOL { return !app.creationInFlight; }));
    CHECK(!app.display && app.closingDisplayID == 4242);
    allowCreation = nil;
    puts("PASS: stalled creation leaves the main queue responsive and rejects late completions");
}

static void TestSingleInstance(void) {
    NSString *identifier = [@"vd120-test-" stringByAppendingString:NSUUID.UUID.UUIDString];
    int owner = AcquireInstanceLock(identifier);
    CHECK(owner >= 0);
    CHECK(AcquireInstanceLock(identifier) < 0);
    CHECK(errno == EWOULDBLOCK || errno == EAGAIN);
    close(owner);
    owner = AcquireInstanceLock(identifier);
    CHECK(owner >= 0);
    close(owner);
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[identifier stringByAppendingString:@".lock"]];
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    puts("PASS: duplicate launch leaves one owner and a later launch can acquire the lock");
}

int main(void) {
    @autoreleasepool {
        TestLateMode();
        TestFallback();
        TestRetainAndRestoreDisplay();
        TestMirroring();
        TestWake();
        TestCreationTimeout();
        TestSingleInstance();
    }
    return 0;
}
