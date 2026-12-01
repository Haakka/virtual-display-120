#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ServiceManagement/ServiceManagement.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <os/log.h>
#import <sys/file.h>
#import <unistd.h>

#define Localized(message) NSLocalizedString(message, nil)

static NSString *const presetDefaultsKey = @"DisplayPreset";
static NSString *const refreshRateDefaultsKey = @"RefreshRate";
static NSString *const firstSetupDefaultsKey = @"DisplaySetupComplete";
static NSString *const launchAgentLabel = @"local.qhd120.virtualdisplay";

static const uint32_t virtualVendorID = 0x5148;
static const uint32_t virtualProductID = 0x0120;
static const uint32_t virtualSerialNum = 0x14400120;
static NSString *const virtualDisplayName = @"QHD 120 Virtual";

typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t scale;
} DisplayPreset;

static const DisplayPreset presets[] = {
    {1920, 1080, 1},
    {1920, 1200, 1},
    {2560, 1440, 1},
    {2560, 1600, 1},
    {3440, 1440, 1},
    {3840, 2160, 1},
    {1280, 720, 2},
    {1920, 1080, 2},
    {1920, 1200, 2},
    {2560, 1440, 2},
};
static const NSUInteger presetCount = sizeof(presets) / sizeof(presets[0]);
static const NSUInteger defaultPreset = 2; // 2560x1440 @ 1x

static const double refreshRates[] = {120.0, 90.0, 60.0};
static const NSUInteger refreshRateCount = sizeof(refreshRates) / sizeof(refreshRates[0]);
static const NSUInteger defaultRefreshRateIndex = 0; // 120 Hz
static const NSTimeInterval displayCreationTimeout = 10.0;
static const NSInteger modeVerificationDeadline = 30;
static const NSInteger recoveryLimit = 5;

static os_log_t DisplayLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("local.qhd120.virtualdisplay", "display");
    });
    return log;
}

static NSString *PresetKey(DisplayPreset preset) {
    return [NSString stringWithFormat:@"%ux%u@%u", preset.width, preset.height, preset.scale];
}

static NSUInteger SavedPreset(void) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:presetDefaultsKey];
    for (NSUInteger index = 0; index < presetCount; index++) {
        if ([saved isEqualToString:PresetKey(presets[index])]) return index;
    }
    return defaultPreset;
}

static NSUInteger SavedRefreshRateIndex(void) {
    double saved = [NSUserDefaults.standardUserDefaults doubleForKey:refreshRateDefaultsKey];
    if (saved > 0) {
        for (NSUInteger index = 0; index < refreshRateCount; index++) {
            if (fabs(saved - refreshRates[index]) < 0.5) return index;
        }
    }
    return defaultRefreshRateIndex;
}

// CoreGraphics exposes these Objective-C classes without public SDK headers.
// Look them up dynamically and verify selectors at runtime so future macOS
// changes fail gracefully instead of crashing.
@protocol VirtualDisplayDescriptor <NSObject>
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) uint32_t maxPixelsWide;
@property(nonatomic) uint32_t maxPixelsHigh;
@property(nonatomic) CGPoint whitePoint;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) void (^terminationHandler)(id display, NSError *error);
@property(nonatomic, copy) NSString *name;
@property(nonatomic) uint32_t vendorID;
@property(nonatomic) uint32_t productID;
@property(nonatomic) uint32_t serialNum;
@end

@protocol VirtualDisplayMode <NSObject>
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)refreshRate;
@end

@protocol VirtualDisplaySettings <NSObject>
@property(nonatomic) uint32_t hiDPI;
@property(nonatomic, copy) NSArray *modes;
@end

@protocol VirtualDisplay <NSObject>
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(id<VirtualDisplayDescriptor>)descriptor;
- (BOOL)applySettings:(id<VirtualDisplaySettings>)settings;
@end

static BOOL HasRequiredPrivateAPI(Class *outDescriptor, Class *outDisplay, Class *outMode, Class *outSettings) {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!descriptorClass || !displayClass || !modeClass || !settingsClass) return NO;

    BOOL ok = [descriptorClass instancesRespondToSelector:@selector(setSizeInMillimeters:)]
        && [descriptorClass instancesRespondToSelector:@selector(setMaxPixelsWide:)]
        && [descriptorClass instancesRespondToSelector:@selector(setMaxPixelsHigh:)]
        && [descriptorClass instancesRespondToSelector:@selector(setName:)]
        && [descriptorClass instancesRespondToSelector:@selector(setVendorID:)]
        && [descriptorClass instancesRespondToSelector:@selector(setProductID:)]
        && [descriptorClass instancesRespondToSelector:@selector(setSerialNum:)]
        && [modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)]
        && [settingsClass instancesRespondToSelector:@selector(setHiDPI:)]
        && [settingsClass instancesRespondToSelector:@selector(setModes:)]
        && [displayClass instancesRespondToSelector:@selector(initWithDescriptor:)]
        && [displayClass instancesRespondToSelector:@selector(applySettings:)]
        && [displayClass instancesRespondToSelector:@selector(displayID)];
    if (!ok) return NO;

    *outDescriptor = descriptorClass;
    *outDisplay = displayClass;
    *outMode = modeClass;
    *outSettings = settingsClass;
    return YES;
}

static BOOL MatchesMode(CGDisplayModeRef mode, DisplayPreset preset, double refreshRate) {
    return mode
        && CGDisplayModeGetWidth(mode) == preset.width
        && CGDisplayModeGetHeight(mode) == preset.height
        && CGDisplayModeGetPixelWidth(mode) == preset.width * preset.scale
        && CGDisplayModeGetPixelHeight(mode) == preset.height * preset.scale
        && fabs(CGDisplayModeGetRefreshRate(mode) - refreshRate) < 0.5;
}

static CFArrayRef CopyDisplayModes(CGDirectDisplayID displayID) {
    if (displayID == kCGNullDirectDisplay) return NULL;
    NSDictionary *options = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES};
    return CGDisplayCopyAllDisplayModes(displayID, (__bridge CFDictionaryRef)options);
}

static CGDisplayModeRef FindMode(CFArrayRef modes, DisplayPreset preset, double refreshRate) {
    if (!modes) return NULL;
    for (CFIndex index = 0; index < CFArrayGetCount(modes); index++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, index);
        if (MatchesMode(mode, preset, refreshRate)) return mode;
    }
    return NULL;
}

static NSUInteger FindAvailableRefreshRate(CFArrayRef modes, DisplayPreset preset, NSUInteger preferredRate,
                                          NSUInteger excludedRate) {
    // Prefer the requested rate, then the closest slower rate. Only try faster
    // modes when macOS offers no mode at or below the requested rate.
    for (NSUInteger rate = preferredRate; rate < refreshRateCount; rate++) {
        if (rate != excludedRate && FindMode(modes, preset, refreshRates[rate])) return rate;
    }
    for (NSUInteger rate = preferredRate; rate > 0; rate--) {
        if (rate - 1 != excludedRate && FindMode(modes, preset, refreshRates[rate - 1])) return rate - 1;
    }
    return NSNotFound;
}

static NSUInteger RefreshRateForMode(CGDisplayModeRef mode) {
    if (!mode) return NSNotFound;
    double rate = CGDisplayModeGetRefreshRate(mode);
    for (NSUInteger index = 0; index < refreshRateCount; index++) {
        if (fabs(rate - refreshRates[index]) < 0.5) return index;
    }
    return NSNotFound;
}

static BOOL ApplyDisplayMode(CGDirectDisplayID displayID, CGDisplayModeRef mode) {
    if (displayID == kCGNullDirectDisplay || !mode) return NO;
    CGDisplayConfigRef config = NULL;
    if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) return NO;
    CGError err = CGConfigureDisplayWithDisplayMode(config, displayID, mode, NULL);
    if (err != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(config);
        return NO;
    }
    return CGCompleteDisplayConfiguration(config, kCGConfigureForSession) == kCGErrorSuccess;
}

static CGDirectDisplayID FindExistingVirtualDisplay(void) {
    CGDirectDisplayID ids[32];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(sizeof(ids) / sizeof(ids[0]), ids, &count) != kCGErrorSuccess) {
        return kCGNullDirectDisplay;
    }
    for (uint32_t i = 0; i < count; i++) {
        CGDirectDisplayID displayID = ids[i];
        if (CGDisplayVendorNumber(displayID) == virtualVendorID
            && CGDisplayModelNumber(displayID) == virtualProductID
            && CGDisplaySerialNumber(displayID) == virtualSerialNum) {
            return displayID;
        }
    }
    return kCGNullDirectDisplay;
}

static uint32_t OtherActiveDisplayCount(CGDirectDisplayID excludingDisplay) {
    CGDirectDisplayID ids[32];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(sizeof(ids) / sizeof(ids[0]), ids, &count) != kCGErrorSuccess) return 0;
    uint32_t others = 0;
    for (uint32_t i = 0; i < count; i++) {
        CGDirectDisplayID displayID = ids[i];
        if (displayID != excludingDisplay && CGDisplayIsOnline(displayID)) {
            others++;
        }
    }
    return others;
}

// Detach the virtual display from its own mirror set.
static BOOL UnmirrorDisplay(CGDirectDisplayID virtualDisplay) {
    if (virtualDisplay == kCGNullDirectDisplay || !CGDisplayIsOnline(virtualDisplay)) return NO;
    if (!CGDisplayIsInMirrorSet(virtualDisplay)) return YES;

    CGDirectDisplayID ids[32];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(sizeof(ids) / sizeof(ids[0]), ids, &count) != kCGErrorSuccess) return NO;

    CGDisplayConfigRef config = NULL;
    if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) return NO;

    BOOL modified = NO;
    if (CGDisplayMirrorsDisplay(virtualDisplay) != kCGNullDirectDisplay) {
        if (CGConfigureDisplayMirrorOfDisplay(config, virtualDisplay, kCGNullDirectDisplay) != kCGErrorSuccess) {
            CGCancelDisplayConfiguration(config);
            return NO;
        }
        modified = YES;
    }
    for (uint32_t i = 0; i < count; i++) {
        CGDirectDisplayID displayID = ids[i];
        if (displayID != virtualDisplay && CGDisplayMirrorsDisplay(displayID) == virtualDisplay) {
            if (CGConfigureDisplayMirrorOfDisplay(config, displayID, kCGNullDirectDisplay) != kCGErrorSuccess) {
                CGCancelDisplayConfiguration(config);
                return NO;
            }
            modified = YES;
        }
    }
    if (!modified) {
        CGCancelDisplayConfiguration(config);
        return NO;
    }
    return CGCompleteDisplayConfiguration(config, kCGConfigureForSession) == kCGErrorSuccess;
}

static BOOL HasMirroredDisplays(void) {
    CGDirectDisplayID ids[32];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(sizeof(ids) / sizeof(ids[0]), ids, &count) != kCGErrorSuccess) return YES;
    for (uint32_t index = 0; index < count; index++) {
        if (CGDisplayIsInMirrorSet(ids[index])) return YES;
    }
    return NO;
}

static BOOL HasLegacyLaunchAgent(void) {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"Library/LaunchAgents/%@.plist", launchAgentLabel]];
    return [NSFileManager.defaultManager fileExistsAtPath:path];
}

static int AcquireInstanceLock(NSString *identifier) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [identifier stringByAppendingString:@".lock"]];
    int descriptor = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (descriptor < 0) return -1;
    if (flock(descriptor, LOCK_EX | LOCK_NB) == 0) return descriptor;
    int error = errno;
    close(descriptor);
    errno = error;
    return -1;
}

// Virtual display initialization and settings both talk to WindowServer.
// Run the whole transaction away from AppKit so the timeout can still fire.
static id<VirtualDisplay> CreateVirtualDisplay(void (^terminationHandler)(id, NSError *), NSString **error) {
    Class descriptorClass = Nil, displayClass = Nil, modeClass = Nil, settingsClass = Nil;
    if (!HasRequiredPrivateAPI(&descriptorClass, &displayClass, &modeClass, &settingsClass)) {
        *error = Localized(@"This version of macOS does not provide a compatible virtual display API.");
        return nil;
    }

    id<VirtualDisplayDescriptor> descriptor = [[descriptorClass alloc] init];
    if (!descriptor) {
        *error = Localized(@"macOS rejected the virtual display configuration.");
        return nil;
    }
    // Keep the hardware identity stable so macOS can remember the layout.
    descriptor.vendorID = virtualVendorID;
    descriptor.productID = virtualProductID;
    descriptor.serialNum = virtualSerialNum;
    descriptor.name = virtualDisplayName;
    for (NSUInteger index = 0; index < presetCount; index++) {
        DisplayPreset preset = presets[index];
        descriptor.maxPixelsWide = MAX(descriptor.maxPixelsWide, preset.width * preset.scale);
        descriptor.maxPixelsHigh = MAX(descriptor.maxPixelsHigh, preset.height * preset.scale);
    }
    DisplayPreset base = presets[defaultPreset];
    descriptor.sizeInMillimeters = CGSizeMake(base.width * 25.4 / 110.0, base.height * 25.4 / 110.0);

    if ([descriptor respondsToSelector:@selector(setWhitePoint:)]
        && [descriptor respondsToSelector:@selector(setRedPrimary:)]
        && [descriptor respondsToSelector:@selector(setGreenPrimary:)]
        && [descriptor respondsToSelector:@selector(setBluePrimary:)]) {
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
        descriptor.redPrimary = CGPointMake(0.6400, 0.3300);
        descriptor.greenPrimary = CGPointMake(0.3000, 0.6000);
        descriptor.bluePrimary = CGPointMake(0.1500, 0.0600);
    }

    if ([descriptor respondsToSelector:@selector(setQueue:)]
        && [descriptor respondsToSelector:@selector(setTerminationHandler:)]) {
        descriptor.queue = dispatch_get_main_queue();
        descriptor.terminationHandler = terminationHandler;
    }

    id<VirtualDisplay> display = [[displayClass alloc] initWithDescriptor:descriptor];
    id<VirtualDisplaySettings> settings = [[settingsClass alloc] init];
    if (!display || !settings) {
        *error = Localized(@"macOS rejected the virtual display configuration.");
        return nil;
    }

    // macOS synthesizes 2× modes within the descriptor limits.
    NSMutableSet<NSString *> *registeredSizes = [NSMutableSet set];
    NSMutableArray *modes = [NSMutableArray arrayWithCapacity:presetCount * refreshRateCount];
    for (NSUInteger offset = 0; offset < presetCount; offset++) {
        DisplayPreset preset = presets[(defaultPreset + offset) % presetCount];
        NSString *size = [NSString stringWithFormat:@"%u×%u", preset.width, preset.height];
        if ([registeredSizes containsObject:size]) continue;
        [registeredSizes addObject:size];
        for (NSUInteger rate = 0; rate < refreshRateCount; rate++) {
            id<VirtualDisplayMode> mode = [[modeClass alloc] initWithWidth:preset.width
                height:preset.height refreshRate:refreshRates[rate]];
            if (!mode) {
                *error = Localized(@"macOS rejected a virtual display mode.");
                return nil;
            }
            [modes addObject:mode];
        }
    }
    settings.hiDPI = 1;
    settings.modes = modes;
    if (![display applySettings:settings] || display.displayID == kCGNullDirectDisplay) {
        *error = Localized(@"macOS could not enable the virtual display.");
        return nil;
    }
    return display;
}

@interface VirtualDisplayApp : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property(nonatomic, strong) NSStatusItem *statusItem;
@property(nonatomic, strong) NSMenuItem *modeItem;
@property(nonatomic, strong) NSMenuItem *detailItem;
@property(nonatomic, strong) NSMenuItem *toggleItem;
@property(nonatomic, strong) NSMenuItem *launchAtLoginItem;
@property(nonatomic, strong) NSMenuItem *loginSettingsItem;
@property(nonatomic, strong) NSMenuItem *extendDisplayItem;
@property(nonatomic, copy) NSArray<NSMenuItem *> *presetItems;
@property(nonatomic, copy) NSArray<NSMenuItem *> *refreshRateItems;
@property(nonatomic, copy) NSIndexSet *supportedPresets;
@property(nonatomic, copy) NSIndexSet *supportedRefreshRates;
@property(nonatomic, strong) id<VirtualDisplay> display;
@property(nonatomic, strong) NSTimer *verificationTimer;
@property(nonatomic, strong) NSTimer *teardownTimer;
@property(nonatomic, copy) NSString *errorText;
@property(nonatomic) NSUInteger selectedPreset;
@property(nonatomic) NSUInteger selectedRefreshRateIndex;
@property(nonatomic) NSUInteger requestedPreset;
@property(nonatomic) NSUInteger requestedRefreshRateIndex;
@property(nonatomic) NSInteger verificationTicks;
@property(nonatomic) NSInteger matchingTicks;
@property(nonatomic) NSInteger teardownTicks;
@property(nonatomic) NSUInteger createGeneration;
@property(nonatomic) NSInteger autoHealAttempts;
@property(nonatomic) CGDirectDisplayID closingDisplayID;
@property(nonatomic) BOOL desiredActive;
@property(nonatomic) BOOL firstSetupPending;
@property(nonatomic) BOOL canExtendInitialGroup;
@property(nonatomic) BOOL creating;
@property(nonatomic) BOOL creationInFlight;
@property(nonatomic) BOOL waitingForTeardown;
@property(nonatomic) BOOL isFallbackAttempt;
@property(nonatomic) BOOL autoHealScheduled;
@property(nonatomic) BOOL terminating;
@property(nonatomic) CGDisplayModeRef previousMode;
@end

@implementation VirtualDisplayApp

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.selectedPreset = SavedPreset();
    self.selectedRefreshRateIndex = SavedRefreshRateIndex();
    self.desiredActive = YES;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    self.firstSetupPending = ![defaults boolForKey:firstSetupDefaultsKey] && ![defaults objectForKey:presetDefaultsKey];

    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.title = @"120";
    self.statusItem.button.toolTip = @"Virtual Display 120";
    [self.statusItem.button setAccessibilityLabel:@"Virtual Display 120"];

    NSMenu *menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;
    menu.delegate = self;

    self.modeItem = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
    self.modeItem.enabled = NO;
    self.detailItem = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
    self.detailItem.enabled = NO;
    self.detailItem.hidden = YES;
    [menu addItem:NSMenuItem.separatorItem];

    NSMenu *nativeMenu = [[NSMenu alloc] init];
    NSMenu *highDPIMenu = [[NSMenu alloc] init];
    nativeMenu.autoenablesItems = NO;
    highDPIMenu.autoenablesItems = NO;
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray arrayWithCapacity:presetCount];
    for (NSUInteger index = 0; index < presetCount; index++) {
        DisplayPreset preset = presets[index];
        NSString *label = [NSString stringWithFormat:@"%u × %u", preset.width, preset.height];
        if (preset.width == 2560 && preset.height == 1600) {
            label = [label stringByAppendingString:@" (16:10)"];
        }
        NSMenu *submenu = preset.scale == 2 ? highDPIMenu : nativeMenu;
        NSMenuItem *item = [submenu addItemWithTitle:label action:@selector(choosePreset:) keyEquivalent:@""];
        item.target = self;
        item.tag = (NSInteger)index;
        if (preset.scale == 2) {
            item.toolTip = [NSString stringWithFormat:Localized(@"Render size %u × %u"), preset.width * 2, preset.height * 2];
        }
        [items addObject:item];
    }
    self.presetItems = items;
    [menu addItemWithTitle:Localized(@"Standard Resolutions") action:NULL keyEquivalent:@""].submenu = nativeMenu;
    [menu addItemWithTitle:Localized(@"HiDPI Resolutions") action:NULL keyEquivalent:@""].submenu = highDPIMenu;

    NSMenu *rateMenu = [[NSMenu alloc] init];
    rateMenu.autoenablesItems = NO;
    NSMutableArray<NSMenuItem *> *rateItems = [NSMutableArray arrayWithCapacity:refreshRateCount];
    for (NSUInteger index = 0; index < refreshRateCount; index++) {
        NSString *label = [NSString stringWithFormat:@"%.0f Hz", refreshRates[index]];
        NSMenuItem *item = [rateMenu addItemWithTitle:label action:@selector(chooseRefreshRate:) keyEquivalent:@""];
        item.target = self;
        item.tag = (NSInteger)index;
        [rateItems addObject:item];
    }
    self.refreshRateItems = rateItems;
    [menu addItemWithTitle:Localized(@"Refresh Rate") action:NULL keyEquivalent:@""].submenu = rateMenu;

    [menu addItem:NSMenuItem.separatorItem];
    self.toggleItem = [menu addItemWithTitle:Localized(@"Enable Virtual Display") action:@selector(toggle:) keyEquivalent:@""];
    self.toggleItem.target = self;

    self.extendDisplayItem = [menu addItemWithTitle:Localized(@"Use as Extended Display")
        action:@selector(extendDisplay:) keyEquivalent:@""];
    self.extendDisplayItem.target = self;
    self.extendDisplayItem.hidden = YES;

    self.launchAtLoginItem = [menu addItemWithTitle:Localized(@"Launch at Login") action:@selector(toggleLaunchAtLogin:) keyEquivalent:@""];
    self.launchAtLoginItem.target = self;

    self.loginSettingsItem = [menu addItemWithTitle:Localized(@"Open Login Items Settings")
        action:@selector(openLoginSettings:) keyEquivalent:@""];
    self.loginSettingsItem.target = self;
    self.loginSettingsItem.hidden = YES;

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [menu addItemWithTitle:Localized(@"Quit") action:@selector(requestQuit:) keyEquivalent:@"q"];
    quit.target = self;
    self.statusItem.menu = menu;

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screensChanged:)
        name:NSApplicationDidChangeScreenParametersNotification object:nil];
    NSNotificationCenter *wsCenter = NSWorkspace.sharedWorkspace.notificationCenter;
    [wsCenter addObserver:self selector:@selector(systemDidWakeOrActivate:)
        name:NSWorkspaceDidWakeNotification object:nil];
    [wsCenter addObserver:self selector:@selector(systemDidWakeOrActivate:)
        name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];

    [self startDisplayWhenReady];
}

- (BOOL)isBusy {
    return self.creating || self.waitingForTeardown || self.verificationTimer != nil;
}

- (void)menuWillOpen:(NSMenu *)menu {
    if (self.display && ![self isBusy] && CGDisplayIsOnline(self.display.displayID)) {
        [self updateSupportedModes];
    }
    [self refreshMenu];
}

- (void)refreshMenu {
    BOOL busy = [self isBusy];
    BOOL mirrored = NO;
    NSString *title = self.errorText ?: Localized(@"Virtual display is off");
    NSString *details = nil;
    NSUInteger checkedPreset = self.display ? NSNotFound : self.selectedPreset;
    NSUInteger checkedRate = self.display ? NSNotFound : self.selectedRefreshRateIndex;

    NSString *barTitle = [NSString stringWithFormat:@"%.0f", refreshRates[self.selectedRefreshRateIndex]];
    BOOL barDimmed = NO;

    if (busy) {
        if (self.waitingForTeardown || self.creating) {
            title = Localized(@"Enabling the virtual display…");
        } else {
            title = Localized(@"Changing display mode…");
        }
        barTitle = [NSString stringWithFormat:@"%.0f…", refreshRates[self.requestedRefreshRateIndex]];
    } else if (self.display) {
        CGDirectDisplayID displayID = self.display.displayID;
        CGDisplayModeRef mode = CGDisplayIsOnline(displayID) ? CGDisplayCopyDisplayMode(displayID) : NULL;
        if (mode) {
            size_t width = CGDisplayModeGetWidth(mode), height = CGDisplayModeGetHeight(mode);
            size_t pixelWidth = CGDisplayModeGetPixelWidth(mode), pixelHeight = CGDisplayModeGetPixelHeight(mode);
            double rate = CGDisplayModeGetRefreshRate(mode);
            BOOL highDPI = pixelWidth > width && pixelHeight > height;
            mirrored = CGDisplayIsInMirrorSet(displayID) != 0;
            BOOL isMain = CGDisplayIsMain(displayID) != 0;
            NSString *tags = mirrored ? Localized(@" (Mirrored)") : (isMain ? Localized(@" (Main Display)") : @"");
            title = [NSString stringWithFormat:@"%zu × %zu%@ · %.0f Hz%@",
                width, height, highDPI ? @" HiDPI" : @"", rate, tags];
            if (highDPI) {
                details = [NSString stringWithFormat:Localized(@"Render size %zu × %zu"), pixelWidth, pixelHeight];
            }
            for (NSUInteger r = 0; r < refreshRateCount; r++) {
                if (fabs(rate - refreshRates[r]) < 0.5) {
                    checkedRate = r;
                    break;
                }
            }
            for (NSUInteger index = 0; index < presetCount; index++) {
                if (MatchesMode(mode, presets[index], rate)) {
                    checkedPreset = index;
                    break;
                }
            }
            barTitle = mirrored
                ? [NSString stringWithFormat:@"%.0f ⧉", rate]
                : [NSString stringWithFormat:@"%.0f", rate];
            CGDisplayModeRelease(mode);
        } else {
            title = Localized(@"Virtual display temporarily unavailable");
            barTitle = @"120!";
        }
    } else {
        barDimmed = (self.errorText == nil);
        if (self.errorText != nil) {
            barTitle = @"120!";
        }
    }

    self.statusItem.button.title = barTitle;
    self.statusItem.button.appearsDisabled = barDimmed;
    self.statusItem.button.toolTip = [NSString stringWithFormat:@"Virtual Display 120 — %@", title];

    self.modeItem.title = title;
    NSString *shownDetails = self.display ? (self.errorText ?: details) : nil;
    self.detailItem.hidden = (shownDetails == nil);
    self.detailItem.title = shownDetails ?: @"";

    self.toggleItem.title = self.display ? Localized(@"Disable Virtual Display") : Localized(@"Enable Virtual Display");
    self.toggleItem.enabled = !busy && !self.creationInFlight;
    self.extendDisplayItem.hidden = !mirrored;
    self.extendDisplayItem.enabled = !busy;

    BOOL legacy = HasLegacyLaunchAgent();
    SMAppServiceStatus loginStatus = SMAppService.mainAppService.status;
    self.launchAtLoginItem.title = legacy ? Localized(@"Legacy Login Item (see upgrade guide)")
        : Localized(@"Launch at Login");
    self.launchAtLoginItem.enabled = !legacy;
    self.launchAtLoginItem.state = loginStatus == SMAppServiceStatusEnabled ? NSControlStateValueOn
        : loginStatus == SMAppServiceStatusRequiresApproval ? NSControlStateValueMixed : NSControlStateValueOff;
    self.loginSettingsItem.hidden = legacy || loginStatus != SMAppServiceStatusRequiresApproval;

    for (NSMenuItem *item in self.presetItems) {
        NSUInteger index = (NSUInteger)item.tag;
        item.state = (index == checkedPreset) ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = !busy && !mirrored && (!self.display || [self.supportedPresets containsIndex:index]);
    }
    for (NSMenuItem *item in self.refreshRateItems) {
        NSUInteger index = (NSUInteger)item.tag;
        item.state = (index == checkedRate) ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = !busy && !mirrored && (!self.display || [self.supportedRefreshRates containsIndex:index]);
    }
}

- (void)screensChanged:(NSNotification *)notification {
    if (self.terminating) return;
    if (self.display && ![self isBusy]) {
        if (!CGDisplayIsOnline(self.display.displayID)) {
            if (self.desiredActive) {
                [self handleUnexpectedDrop];
                return;
            }
        } else {
            [self updateSupportedModes];
        }
    } else if (!self.display && self.autoHealAttempts > 0 && ![self isBusy]) {
        [self scheduleRecovery];
    }
    [self refreshMenu];
}

- (void)systemDidWakeOrActivate:(NSNotification *)notification {
    if (self.terminating || !self.desiredActive) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        VirtualDisplayApp *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.terminating || !strongSelf.desiredActive || [strongSelf isBusy]
            || strongSelf.creationInFlight) return;
        strongSelf.selectedPreset = SavedPreset();
        strongSelf.selectedRefreshRateIndex = SavedRefreshRateIndex();
        if (!strongSelf.display || !CGDisplayIsOnline(strongSelf.display.displayID)) {
            [strongSelf handleUnexpectedDrop];
            return;
        }
        if (CGDisplayIsInMirrorSet(strongSelf.display.displayID)) {
            [strongSelf refreshMenu];
            return;
        }
        CGDisplayModeRef current = CGDisplayCopyDisplayMode(strongSelf.display.displayID);
        DisplayPreset targetPreset = presets[strongSelf.selectedPreset];
        double targetRate = refreshRates[strongSelf.selectedRefreshRateIndex];
        BOOL matches = MatchesMode(current, targetPreset, targetRate);
        if (!matches) {
            strongSelf.previousMode = current;
            [strongSelf beginVerification:strongSelf.selectedPreset
                              refreshRate:strongSelf.selectedRefreshRateIndex
                                 fallback:NO];
        } else {
            if (current) CGDisplayModeRelease(current);
            strongSelf.errorText = nil;
            [strongSelf updateSupportedModes];
            [strongSelf refreshMenu];
        }
    });
}

- (void)handleUnexpectedDrop {
    if (self.terminating || !self.desiredActive) return;
    if (self.display) {
        self.closingDisplayID = self.display.displayID;
        self.display = nil;
    }
    [self endVerification];
    os_log_error(DisplayLog(), "Virtual display disconnected unexpectedly");
    [self scheduleRecovery];
}

- (void)scheduleRecovery {
    if (self.terminating || !self.desiredActive || self.display || self.creationInFlight || [self isBusy]) return;
    if (self.autoHealAttempts >= recoveryLimit) {
        self.errorText = Localized(@"The display disconnected repeatedly. Turn it on to try again.");
        [self refreshMenu];
        return;
    }
    if (self.autoHealScheduled) return;
    self.autoHealScheduled = YES;
    self.autoHealAttempts += 1;
    self.errorText = Localized(@"The display disconnected. Reconnecting…");
    [self refreshMenu];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        VirtualDisplayApp *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.autoHealScheduled = NO;
        if (strongSelf.terminating || !strongSelf.desiredActive || strongSelf.display || [strongSelf isBusy]) return;
        [strongSelf startDisplayWhenReady];
    });
}

- (void)updateSupportedModes {
    if (!self.display) {
        self.supportedPresets = [NSIndexSet indexSet];
        self.supportedRefreshRates = [NSIndexSet indexSet];
        return;
    }
    CFArrayRef modes = CopyDisplayModes(self.display.displayID);
    NSMutableIndexSet *supportedP = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < presetCount; index++) {
        if (FindAvailableRefreshRate(modes, presets[index], self.selectedRefreshRateIndex, NSNotFound) != NSNotFound) {
            [supportedP addIndex:index];
        }
    }

    NSUInteger activePreset = self.selectedPreset;
    CGDisplayModeRef cur = CGDisplayCopyDisplayMode(self.display.displayID);
    if (cur) {
        activePreset = NSNotFound;
        double activeRate = CGDisplayModeGetRefreshRate(cur);
        for (NSUInteger preset = 0; preset < presetCount; preset++) {
            if (MatchesMode(cur, presets[preset], activeRate)) {
                activePreset = preset;
                break;
            }
        }
        CGDisplayModeRelease(cur);
    }

    NSMutableIndexSet *supportedR = [NSMutableIndexSet indexSet];
    if (activePreset != NSNotFound) {
        for (NSUInteger r = 0; r < refreshRateCount; r++) {
            if (FindMode(modes, presets[activePreset], refreshRates[r])) {
                [supportedR addIndex:r];
            }
        }
    }

    if (modes) CFRelease(modes);
    self.supportedPresets = supportedP;
    self.supportedRefreshRates = supportedR;
}

- (void)savePreset:(NSUInteger)presetIndex refreshRate:(NSUInteger)rateIndex {
    self.selectedPreset = presetIndex;
    self.selectedRefreshRateIndex = rateIndex;
    [NSUserDefaults.standardUserDefaults setObject:PresetKey(presets[presetIndex]) forKey:presetDefaultsKey];
    [NSUserDefaults.standardUserDefaults setDouble:refreshRates[rateIndex] forKey:refreshRateDefaultsKey];
}

- (void)choosePreset:(NSMenuItem *)item {
    NSUInteger index = (NSUInteger)item.tag;
    if ([self isBusy] || index >= presetCount) return;
    if (!self.display) {
        self.errorText = nil;
        [self savePreset:index refreshRate:self.selectedRefreshRateIndex];
        [self refreshMenu];
        return;
    }
    if (![self.supportedPresets containsIndex:index]) return;

    if (CGDisplayIsInMirrorSet(self.display.displayID)) return;
    CGDisplayModeRef current = CGDisplayCopyDisplayMode(self.display.displayID);
    NSUInteger preferredRate = RefreshRateForMode(current);
    if (preferredRate == NSNotFound) preferredRate = self.selectedRefreshRateIndex;
    CFArrayRef modes = CopyDisplayModes(self.display.displayID);
    NSUInteger rateIndex = FindAvailableRefreshRate(modes, presets[index], preferredRate, NSNotFound);
    if (modes) CFRelease(modes);
    if (rateIndex == NSNotFound) {
        if (current) CGDisplayModeRelease(current);
        self.errorText = Localized(@"macOS no longer offers the selected mode.");
        [self refreshMenu];
        return;
    }

    self.errorText = nil;
    if (MatchesMode(current, presets[index], refreshRates[rateIndex])) {
        if (current) CGDisplayModeRelease(current);
        [self savePreset:index refreshRate:rateIndex];
        [self updateSupportedModes];
        [self refreshMenu];
        return;
    }
    self.previousMode = current;
    [self beginVerification:index refreshRate:rateIndex fallback:NO];
}

- (void)chooseRefreshRate:(NSMenuItem *)item {
    NSUInteger rateIndex = (NSUInteger)item.tag;
    if ([self isBusy] || rateIndex >= refreshRateCount) return;
    if (!self.display) {
        self.errorText = nil;
        [self savePreset:self.selectedPreset refreshRate:rateIndex];
        [self refreshMenu];
        return;
    }
    if (![self.supportedRefreshRates containsIndex:rateIndex]) return;
    if (CGDisplayIsInMirrorSet(self.display.displayID)) return;

    NSUInteger targetPresetIndex = NSNotFound;
    CGDisplayModeRef current = CGDisplayCopyDisplayMode(self.display.displayID);
    if (current) {
        double curRate = CGDisplayModeGetRefreshRate(current);
        for (NSUInteger i = 0; i < presetCount; i++) {
            if (MatchesMode(current, presets[i], curRate)) {
                targetPresetIndex = i;
                break;
            }
        }
    }
    if (targetPresetIndex == NSNotFound) {
        if (current) CGDisplayModeRelease(current);
        self.errorText = Localized(@"Select a resolution preset before changing the refresh rate.");
        [self refreshMenu];
        return;
    }
    self.errorText = nil;
    if (MatchesMode(current, presets[targetPresetIndex], refreshRates[rateIndex])) {
        if (current) CGDisplayModeRelease(current);
        [self savePreset:targetPresetIndex refreshRate:rateIndex];
        [self updateSupportedModes];
        [self refreshMenu];
        return;
    }
    self.previousMode = current;
    [self beginVerification:targetPresetIndex refreshRate:rateIndex fallback:NO];
}

- (BOOL)confirmDisablingLastDisplayForQuit:(BOOL)forQuit {
    if (!self.display) return YES;
    if (OtherActiveDisplayCount(self.display.displayID) > 0) return YES;

    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = forQuit ? Localized(@"Quit and remove the only active display?") : Localized(@"Disable the only active display?");
    alert.informativeText = Localized(@"No other display is active. Removing this display could interrupt your remote session.");
    [alert addButtonWithTitle:Localized(@"Cancel")];
    [alert addButtonWithTitle:forQuit ? Localized(@"Quit Anyway") : Localized(@"Disable Anyway")];
    return [alert runModal] == NSAlertSecondButtonReturn;
}

- (void)toggle:(id)sender {
    if ([self isBusy] || self.creationInFlight) return;
    if (self.display) {
        if (![self confirmDisablingLastDisplayForQuit:NO]) return;
        self.desiredActive = NO;
        self.closingDisplayID = self.display.displayID;
        self.display = nil;
        self.errorText = nil;
        [self refreshMenu];
    } else {
        self.desiredActive = YES;
        self.autoHealAttempts = 0;
        [self startDisplayWhenReady];
    }
}

- (void)extendDisplay:(id)sender {
    if (!self.display || [self isBusy]) return;
    CGDirectDisplayID displayID = self.display.displayID;
    if (!CGDisplayIsInMirrorSet(displayID)) return;
    if (!UnmirrorDisplay(displayID)) {
        self.errorText = Localized(@"macOS could not extend the virtual display. Check Displays in System Settings.");
        [self refreshMenu];
        return;
    }
    self.errorText = nil;
    [self systemDidWakeOrActivate:nil];
    [self refreshMenu];
}

- (void)openLoginSettings:(id)sender {
    [SMAppService openSystemSettingsLoginItems];
}

- (void)toggleLaunchAtLogin:(id)sender {
    if (HasLegacyLaunchAgent()) return;
    SMAppService *service = SMAppService.mainAppService;
    SMAppServiceStatus status = service.status;
    BOOL registered = status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval;
    NSError *error = nil;
    BOOL success = registered ? [service unregisterAndReturnError:&error] : [service registerAndReturnError:&error];
    if (!success && (registered || service.status != SMAppServiceStatusRequiresApproval)) {
        os_log_error(DisplayLog(), "Login item update failed with error %{public}ld", (long)error.code);
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = Localized(@"Could not change the login item.");
        alert.informativeText = error.localizedDescription;
        [alert runModal];
    }
    [self refreshMenu];
}

- (void)cancelTeardownWait {
    [self.teardownTimer invalidate];
    self.teardownTimer = nil;
    self.waitingForTeardown = NO;
}

- (void)endVerification {
    [self.verificationTimer invalidate];
    self.verificationTimer = nil;
    self.creating = NO;
    self.isFallbackAttempt = NO;
    if (self.previousMode) {
        CGDisplayModeRelease(self.previousMode);
        self.previousMode = NULL;
    }
}

- (void)failToCreate:(NSString *)message {
    self.createGeneration += 1;
    [self cancelTeardownWait];
    [self endVerification];
    if (self.display) {
        self.closingDisplayID = self.display.displayID;
        self.display = nil;
    }
    self.errorText = message;
    os_log_error(DisplayLog(), "%{public}@", message);
    [self refreshMenu];
    if (self.autoHealAttempts > 0) [self scheduleRecovery];
}

- (void)startDisplayWhenReady {
    if ([self isBusy] || self.creationInFlight) return;
    self.errorText = nil;
    self.requestedPreset = self.selectedPreset;
    self.requestedRefreshRateIndex = self.selectedRefreshRateIndex;

    CGDirectDisplayID pendingID = self.closingDisplayID;
    if (pendingID == kCGNullDirectDisplay) {
        pendingID = FindExistingVirtualDisplay();
    }
    if (pendingID != kCGNullDirectDisplay && CGDisplayIsOnline(pendingID)) {
        self.closingDisplayID = pendingID;
        self.waitingForTeardown = YES;
        self.teardownTicks = 0;
        [self refreshMenu];
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.1 target:self
            selector:@selector(pollTeardown:) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        self.teardownTimer = timer;
        return;
    }
    self.closingDisplayID = kCGNullDirectDisplay;
    [self startDisplay];
}

- (void)pollTeardown:(NSTimer *)timer {
    self.teardownTicks += 1;
    if (self.closingDisplayID == kCGNullDirectDisplay || !CGDisplayIsOnline(self.closingDisplayID)) {
        [self cancelTeardownWait];
        self.closingDisplayID = kCGNullDirectDisplay;
        [self startDisplay];
        return;
    }
    if (self.teardownTicks >= 20) {
        [self cancelTeardownWait];
        // Another process may still own an identical virtual display.
        if (FindExistingVirtualDisplay() != kCGNullDirectDisplay) {
            [self failToCreate:Localized(@"An earlier virtual display is still active. Close it and try again.")];
        } else {
            self.closingDisplayID = kCGNullDirectDisplay;
            [self startDisplay];
        }
    }
}

- (void)startDisplay {
    if (self.creationInFlight || self.terminating) return;
    self.errorText = nil;
    self.creating = YES;
    self.creationInFlight = YES;
    self.canExtendInitialGroup = self.firstSetupPending && !HasMirroredDisplays();
    NSUInteger generation = ++self.createGeneration;
    [self refreshMenu];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(displayCreationTimeout * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        VirtualDisplayApp *strongSelf = weakSelf;
        if (strongSelf && !strongSelf.terminating && strongSelf.createGeneration == generation
            && strongSelf.creationInFlight) {
            [strongSelf failToCreate:Localized(@"macOS timed out while creating the display. Waiting for it to respond.")];
        }
    });

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        id<VirtualDisplay> display = CreateVirtualDisplay(^(id terminatedDisplay, NSError *terminationError) {
            VirtualDisplayApp *strongSelf = weakSelf;
            if (strongSelf && !strongSelf.terminating && strongSelf.display == terminatedDisplay
                && strongSelf.desiredActive) {
                os_log_error(DisplayLog(), "WindowServer terminated the virtual display with error %{public}ld",
                             (long)terminationError.code);
                [strongSelf handleUnexpectedDrop];
            }
        }, &error);

        dispatch_async(dispatch_get_main_queue(), ^{
            VirtualDisplayApp *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.terminating) return;
            strongSelf.creationInFlight = NO;
            if (strongSelf.createGeneration != generation) {
                // A late completion belongs to the timed-out request. Let it
                // release before trying to create another display with this ID.
                if (display) strongSelf.closingDisplayID = display.displayID;
                strongSelf.errorText = Localized(@"Display creation timed out. Enable the display to try again.");
                [strongSelf refreshMenu];
                if (strongSelf.autoHealAttempts > 0) [strongSelf scheduleRecovery];
                return;
            }
            if (!display) {
                [strongSelf failToCreate:error];
                return;
            }
            strongSelf.display = display;
            [strongSelf beginVerification:strongSelf.selectedPreset
                              refreshRate:strongSelf.selectedRefreshRateIndex
                                 fallback:NO];
        });
    });
}

- (void)beginVerification:(NSUInteger)presetIndex refreshRate:(NSUInteger)rateIndex fallback:(BOOL)isFallback {
    [self.verificationTimer invalidate];
    self.verificationTimer = nil;
    self.requestedPreset = presetIndex;
    self.requestedRefreshRateIndex = rateIndex;
    self.isFallbackAttempt = isFallback;
    self.verificationTicks = 0;
    self.matchingTicks = 0;

    // Schedule in NSRunLoopCommonModes so verification continues even while the
    // menu bar dropdown is open (NSEventTrackingRunLoopMode).
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.15 target:self
        selector:@selector(checkDisplay:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.verificationTimer = timer;
    [self refreshMenu];
}

- (BOOL)tryFallbackForDisplay:(CGDirectDisplayID)displayID {
    CFArrayRef modes = CopyDisplayModes(displayID);
    NSUInteger presetIndex = self.requestedPreset;
    NSUInteger rateIndex = FindAvailableRefreshRate(modes, presets[presetIndex],
        self.requestedRefreshRateIndex, self.requestedRefreshRateIndex);
    if (rateIndex == NSNotFound && presetIndex != defaultPreset) {
        presetIndex = defaultPreset;
        rateIndex = FindAvailableRefreshRate(modes, presets[presetIndex], self.requestedRefreshRateIndex, NSNotFound);
    }
    if (modes) CFRelease(modes);
    if (rateIndex == NSNotFound) return NO;

    [self beginVerification:presetIndex refreshRate:rateIndex fallback:YES];
    return YES;
}

- (void)recordInitialSetup {
    self.firstSetupPending = NO;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:firstSetupDefaultsKey];
}

- (void)checkDisplay:(NSTimer *)timer {
    if (!self.display) {
        [self endVerification];
        [self refreshMenu];
        return;
    }
    CGDirectDisplayID displayID = self.display.displayID;
    self.verificationTicks += 1;
    if (!CGDisplayIsOnline(displayID)) {
        self.matchingTicks = 0;
        if (!self.creating || self.verificationTicks >= modeVerificationDeadline) [self handleUnexpectedDrop];
        return;
    }
    BOOL mirrored = CGDisplayIsInMirrorSet(displayID);
    if (self.creating && self.firstSetupPending) {
        if (self.verificationTicks < 3) return;
        // A new display can be the source or the follower of a mirror group.
        // Keep existing mirror groups intact when the new display is a source.
        BOOL canExtend = self.canExtendInitialGroup || CGDisplayMirrorsDisplay(displayID) != kCGNullDirectDisplay;
        if (mirrored && canExtend && self.verificationTicks < 10) {
            if (self.verificationTicks == 3 || self.verificationTicks == 7) UnmirrorDisplay(displayID);
            return;
        }
        [self recordInitialSetup];
    }
    if (mirrored) {
        self.errorText = Localized(@"The virtual display is mirrored. Extend it to select its resolution.");
        self.autoHealAttempts = 0;
        [self endVerification];
        [self updateSupportedModes];
        [self refreshMenu];
        return;
    }

    DisplayPreset preset = presets[self.requestedPreset];
    double targetRate = refreshRates[self.requestedRefreshRateIndex];
    CGDisplayModeRef current = CGDisplayCopyDisplayMode(displayID);
    BOOL hasCurrentMode = current != NULL;
    BOOL matches = MatchesMode(current, preset, targetRate);
    if (current) CGDisplayModeRelease(current);

    if (matches) {
        self.matchingTicks += 1;
        // Let a mode that arrived just before the deadline finish stabilizing.
        if (self.matchingTicks >= 3 && (!self.creating || self.verificationTicks >= 6)) {
            if (!self.isFallbackAttempt) {
                [self savePreset:self.requestedPreset refreshRate:self.requestedRefreshRateIndex];
                self.errorText = nil;
            } else {
                self.errorText = Localized(@"Using an available mode. Your preferred mode is still saved.");
            }
            self.autoHealAttempts = 0;
            os_log_info(DisplayLog(), "Display mode active: %{public}u × %{public}u @ %{public}.0f Hz, %{public}ux",
                        preset.width, preset.height, targetRate, preset.scale);
            [self endVerification];
            [self updateSupportedModes];
            [self refreshMenu];
        }
        return;
    }

    self.matchingTicks = 0;
    if (self.verificationTicks < modeVerificationDeadline) {
        if (self.verificationTicks % 4 == 1) {
            CFArrayRef modes = CopyDisplayModes(displayID);
            CGDisplayModeRef target = FindMode(modes, preset, targetRate);
            if (target) ApplyDisplayMode(displayID, target);
            if (modes) CFRelease(modes);
        }
        return;
    }

    if (self.creating && !self.isFallbackAttempt && [self tryFallbackForDisplay:displayID]) return;
    if (self.creating && !hasCurrentMode) {
        [self failToCreate:Localized(@"macOS did not provide a usable mode for the virtual display.")];
        return;
    }

    self.errorText = Localized(@"macOS could not switch to the selected mode. The display is still active.");
    if (self.previousMode && !ApplyDisplayMode(displayID, self.previousMode)) {
        self.errorText = Localized(@"macOS could not switch modes or restore the previous mode.");
    }
    os_log_error(DisplayLog(), "%{public}@", self.errorText);
    self.autoHealAttempts = 0;
    [self endVerification];
    [self updateSupportedModes];
    [self refreshMenu];
}

- (void)requestQuit:(id)sender {
    if (self.display && ![self confirmDisablingLastDisplayForQuit:YES]) {
        return;
    }
    self.terminating = YES;
    self.desiredActive = NO;
    [NSApp terminate:nil];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    // Allow macOS logout / reboot / SIGTERM to terminate without blocking on a modal dialog.
    self.terminating = YES;
    self.desiredActive = NO;
    return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    self.terminating = YES;
    self.desiredActive = NO;
    self.createGeneration += 1;
    [self cancelTeardownWait];
    [self endVerification];
    self.display = nil;
}

@end

int main(void) {
    @autoreleasepool {
        NSString *identifier = NSBundle.mainBundle.bundleIdentifier ?: launchAgentLabel;
        int instanceLock = AcquireInstanceLock(identifier);
        if (instanceLock < 0) {
            int error = errno;
            if (error == EWOULDBLOCK || error == EAGAIN) return 0;
            os_log_error(DisplayLog(), "Could not acquire the application instance lock: %{public}d", error);
            return 1;
        }
        NSApplication *application = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) VirtualDisplayApp *delegate = [[VirtualDisplayApp alloc] init];
        application.delegate = delegate;
        [application run];
        application.delegate = nil;
        close(instanceLock);
    }
    return 0;
}
