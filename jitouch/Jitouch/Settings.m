//
//  Settings.m
//  Jitouch
//
//  Copyright 2021 Supasorn Suwajanakorn and Sukolsak Sakshuwong. All rights reserved.
//

#import "Settings.h"
#import <CoreFoundation/CFPreferences.h>
#import <CoreFoundation/CoreFoundation.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hid/IOHIDProperties.h>
#import <IOKit/hid/IOHIDUsageTables.h>

#define kGesture @"Gesture"
#define kCommand @"Command"
#define kIsAction @"IsAction"
#define ModifierFlags @"ModifierFlags"
#define kKeyCode @"KeyCode"
#define kEnable @"Enable"

#define ADD_GESTURE(a, gesture, command) [a addObject:[NSDictionary dictionaryWithObjectsAndKeys:gesture, @"Gesture", command, @"Command", @YES, @"IsAction", @0, @"ModifierFlags", @0, @"KeyCode", [NSNumber numberWithInt:NSOnState], @"Enable", nil]];

NSMutableDictionary *settings;
NSMutableDictionary *trackpadMap;
NSMutableDictionary *magicMouseMap;
NSMutableDictionary *recognitionMap;

//General
float clickSpeed;
float stvt;
int enAll;
int logLevel;

//Trackpad
int enTPAll;
int enHanded;

//Magic Mouse
int enMMAll;
int enMMHanded;
int mmEdgeMode[4] = {1, 0, 0, 0}; // front edge is volume until the settings say otherwise
float pointerSpeed, pointerScale = 1, scrollSpeed = 1;
int pointerAccelOff;

// The Magic Mouse driver's own pointer resolution, which its HID services don't report back (1596 dpi read from
// AppleMultitouchMouseHIDEventDriver on 2027-01-01); 400, a common mouse's, only if it can't be read.
static double magicMouseNativeResolution(void) {
    double dpi = 400;
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchMouseHIDEventDriver"), &it) != KERN_SUCCESS)
        return dpi;
    io_object_t o;
    while ((o = IOIteratorNext(it))) {
        CFTypeRef v = IORegistryEntryCreateCFProperty(o, CFSTR("HIDPointerResolution"), kCFAllocatorDefault, 0);
        IOObjectRelease(o);
        if (v) {
            if (CFGetTypeID(v) == CFNumberGetTypeID() && [(NSNumber *)v longLongValue] > 0) dpi = [(NSNumber *)v longLongValue] / 65536.0;
            CFRelease(v);
            break;
        }
    }
    IOObjectRelease(it);
    return dpi;
}

// LinearMouse resets every mouse it has no settings for to the system's pointer speed whenever the front app or
// the mouse in use changes (77 times in 6 minutes with a second mouse, 2027-01-02), undoing ours for up to 5 s each
// time. So give it the same Magic Mouse settings: one scheme for Apple mice in ~/.config/linearmouse/linearmouse.json
// (its own format, Documentation/Configuration.md), which it reloads on change. Written only when it differs, and
// only if LinearMouse's config exists; removed when the Speed tab's pointer switch is off.
static void syncLinearMouse(void) {
    NSString *path = [@"~/.config/linearmouse/linearmouse.json" stringByExpandingTildeInPath];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return;
    NSMutableDictionary *conf = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL];
    if (![conf isKindOfClass:[NSDictionary class]]) return;
    NSMutableArray *schemes = [conf objectForKey:@"schemes"];
    if (![schemes isKindOfClass:[NSArray class]]) { schemes = [NSMutableArray array]; [conf setObject:schemes forKey:@"schemes"]; }
    NSArray *before = [[schemes copy] autorelease];
    NSDictionary *match = @{@"device": @{@"vendorID": @"0x4c", @"category": @"mouse"}};
    NSMutableArray *next = [NSMutableArray array];
    for (id s in schemes)
        if (![s isKindOfClass:[NSDictionary class]] || ![[s objectForKey:@"if"] isEqual:match]) [next addObject:s];
    if (pointerSpeed > 0) {
        NSMutableDictionary *pointer = [NSMutableDictionary dictionary];
        if (pointerAccelOff) [pointer setObject:@YES forKey:@"disableAcceleration"];
        else [pointer setObject:@(pointerSpeed) forKey:@"acceleration"];
        double scale = pointerScale > 0 ? pointerScale : 1;
        if (scale == 1) [pointer setObject:@"unset" forKey:@"speed"]; // LinearMouse restores the driver's own = our 1x
        else { // its 0-1 speed scale: (1/dpi - 1/1200) / (1/40 - 1/1200) (Device.swift pointerSpeed(fromPointerResolution:))
            double dpi = fmin(1995, fmax(10, magicMouseNativeResolution() / scale));
            [pointer setObject:@(round((1 / dpi - 1.0 / 1200) / (1.0 / 40 - 1.0 / 1200) * 1e6) / 1e6) forKey:@"speed"];
        }
        [next addObject:@{@"if": match, @"pointer": pointer}];
    }
    if ([next isEqual:before]) return;
    [conf setObject:next forKey:@"schemes"];
    NSData *out = [NSJSONSerialization dataWithJSONObject:conf options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
    if (out) [out writeToFile:path atomically:YES];
}

// Sets the Magic Mouse's pointer with the public HID client API (IOKit hidsystem/IOHIDServiceClient.h), the way
// LinearMouse does (Modules/PointerKit PointerDevice.swift): acceleration is HIDMouseAcceleration, the value System
// Settings writes, 16.16 fixed point (3.0 read back as 196608 on 2026-12-02), -1 = none; speed is HIDPointerResolution
// (dots per inch, lower = faster; 1x = the driver's own), and acceleration is written again after it so it takes effect.
// Both are written every time: another app can change them (LinearMouse restores the resolution on every app switch
// for a mouse it has no settings for, which gave two speeds, 2027-01-01), so the app delegate calls this every few
// seconds and right after each app switch.
void applyPointerSpeed(void) {
    static int wasSet;
    if (pointerSpeed <= 0 && !wasSet) return; // never touched: leave macOS's pointer alone
    double accel = pointerAccelOff ? -1 : pointerSpeed, scale = pointerScale > 0 ? pointerScale : 1;
    if (pointerSpeed <= 0) { // turned off: hand back the System Settings speed
        id sys = [[NSUserDefaults standardUserDefaults] objectForKey:@"com.apple.mouse.scaling"];
        wasSet = 0;
        accel = sys ? [sys doubleValue] : 1;
        scale = 1;
    }
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSNumber *fixedAccel = [NSNumber numberWithLong:lround(accel * 65536)];
    NSNumber *fixedRes = [NSNumber numberWithLong:lround(fmin(1995, fmax(10, magicMouseNativeResolution() / scale)) * 65536)];
    // macOS 27 keeps the Magic Mouse's settings on an Apple vendor-page service (page 0xFF00, usage 11); its Generic
    // Desktop mouse service ignores them (read back empty on 2027-01-01), older macOS uses that one. Other mice are
    // left to macOS or an app like LinearMouse, which would otherwise fight over them.
    for (id o in (NSArray *)services) {
        IOHIDServiceClientRef s = (IOHIDServiceClientRef)o;
        NSNumber *vendor = [(id)IOHIDServiceClientCopyProperty(s, CFSTR("VendorID")) autorelease];
        if (!IOHIDServiceClientConformsTo(s, 0xFF00, 0x0B) &&
            !(IOHIDServiceClientConformsTo(s, kHIDPage_GenericDesktop, kHIDUsage_GD_Mouse) && [vendor intValue] == 0x4C))
            continue;
        IOHIDServiceClientSetProperty(s, CFSTR("HIDPointerResolution"), (CFNumberRef)fixedRes);
        IOHIDServiceClientSetProperty(s, CFSTR(kIOHIDMouseAccelerationType), (CFNumberRef)fixedAccel);
    }
    if (services) CFRelease(services);
    CFRelease(client);
    if (pointerSpeed > 0) wasSet = 1;
}

// Multiplies a scroll event's distance: whole lines (mouse wheels), and the fixed-point and pixel deltas that
// Magic Mouse and trackpad scrolling carry. tests/scroll_speed.m checks all three read back scaled.
void scaleScroll(CGEventRef event, double k) {
    if (k == 1) return;
    const CGEventField line[2] = {kCGScrollWheelEventDeltaAxis1, kCGScrollWheelEventDeltaAxis2},
                       fixed[2] = {kCGScrollWheelEventFixedPtDeltaAxis1, kCGScrollWheelEventFixedPtDeltaAxis2},
                       point[2] = {kCGScrollWheelEventPointDeltaAxis1, kCGScrollWheelEventPointDeltaAxis2};
    for (int a = 0; a < 2; a++) {
        int64_t l = CGEventGetIntegerValueField(event, line[a]);
        double f = CGEventGetDoubleValueField(event, fixed[a]), p = CGEventGetDoubleValueField(event, point[a]);
        CGEventSetIntegerValueField(event, line[a], llround(l * k));
        CGEventSetDoubleValueField(event, fixed[a], f * k);
        CGEventSetDoubleValueField(event, point[a], p * k);
    }
}

//Character Recognition
int enCharRegTP;
int enCharRegMM;
float charRegIndexRingDistance;
int charRegMouseButton;
int enOneDrawing, enTwoDrawing;

NSMutableArray *trackpadCommands;
NSMutableArray *magicMouseCommands;
NSMutableArray *recognitionCommands;

BOOL hasloaded;

BOOL isPrefPane;


@implementation Settings

static int notSynchronize;

+ (void)noteSettingsUpdated2 {
    NSAutoreleasePool *autoreleasepool = [[NSAutoreleasePool alloc] init];
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName: @"My Notification2"
                                                                   object: @"com.jitouch.Jitouch.PrefpaneTarget2"
                                                                 userInfo: @{
     @"enAll": [NSNumber numberWithInt:enAll]
     }
                                                       deliverImmediately: YES];
    [autoreleasepool release];
}


+ (void)setKey:(NSString*)aKey withInt:(int)aValue{
    CFNumberRef value = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &aValue);
    CFPreferencesSetAppValue((CFStringRef)aKey, value, appID);
    CFRelease(value);
    if (!notSynchronize)
        CFPreferencesAppSynchronize(appID);
}

+ (void)setKey:(NSString*)aKey withFloat:(float)aValue{
    CFNumberRef value = CFNumberCreate(kCFAllocatorDefault, kCFNumberFloatType, &aValue);
    CFPreferencesSetAppValue((CFStringRef)aKey, value, appID);
    CFRelease(value);
    if (!notSynchronize)
        CFPreferencesAppSynchronize(appID);
}

+ (void)setKey:(NSString*)aKey with:(id)aValue {
    CFPropertyListRef value = (CFPropertyListRef)aValue;
    CFPreferencesSetAppValue((CFStringRef)aKey, value, appID);
    //CFRelease(value);
    if (!notSynchronize)
        CFPreferencesAppSynchronize(appID);
}

+ (void)recognitionDefault {
    NSMutableArray *gestures1 = [[NSMutableArray alloc] init];
    ADD_GESTURE(gestures1, @"B", @"Launch Browser");
    ADD_GESTURE(gestures1, @"F", @"Launch Finder");
    ADD_GESTURE(gestures1, @"N", @"New");
    ADD_GESTURE(gestures1, @"O", @"Open");
    ADD_GESTURE(gestures1, @"S", @"Save");
    ADD_GESTURE(gestures1, @"T", @"New Tab");
    ADD_GESTURE(gestures1, @"Up", @"Copy");
    ADD_GESTURE(gestures1, @"Down", @"Paste");

    ADD_GESTURE(gestures1, @"/ Up", @"Maximize");
    ADD_GESTURE(gestures1, @"Left", @"Maximize Left");
    ADD_GESTURE(gestures1, @"Right", @"Maximize Right");
    ADD_GESTURE(gestures1, @"/ Down", @"Un-Maximize");

    NSDictionary *app1 = [NSDictionary dictionaryWithObjectsAndKeys:@"All Applications", @"Application", @"", @"Path", gestures1, @"Gestures", nil];

    NSMutableArray *apps = [[NSMutableArray alloc] init];
    [apps addObject:app1];

    [Settings setKey:@"RecognitionCommands" with:apps];
    [apps release];
    [gestures1 release];
}

+ (void)trackpadDefault {
    NSMutableArray *gestures1 = [[NSMutableArray alloc] init];
    ADD_GESTURE(gestures1, @"One-Fix Left-Tap", @"Previous Tab");
    ADD_GESTURE(gestures1, @"One-Fix Right-Tap", @"Next Tab");
    ADD_GESTURE(gestures1, @"One-Fix One-Slide", @"Move / Resize");
    ADD_GESTURE(gestures1, @"One-Fix Two-Slide-Down", @"Close / Close Tab");
    ADD_GESTURE(gestures1, @"One-Fix-Press Two-Slide-Down", @"Quit");
    ADD_GESTURE(gestures1, @"Two-Fix Index-Double-Tap", @"Refresh");
    ADD_GESTURE(gestures1, @"Three-Finger Tap", @"Middle Click");
    ADD_GESTURE(gestures1, @"Pinky-To-Index", @"Zoom");
    ADD_GESTURE(gestures1, @"Index-To-Pinky", @"Minimize");
    //ADD_GESTURE(gestures1, @"Left-Side Scroll", @"Auto Scroll");

    NSDictionary *app1 = [NSDictionary dictionaryWithObjectsAndKeys:@"All Applications", @"Application", @"", @"Path", gestures1, @"Gestures", nil];

    NSMutableArray *apps = [[NSMutableArray alloc] init];
    [apps addObject:app1];

    [Settings setKey:@"TrackpadCommands" with:apps];

    [apps release];
    [gestures1 release];
}

+ (void)magicMouseDefault {
    NSMutableArray *gestures1 = [[NSMutableArray alloc] init];
    ADD_GESTURE(gestures1, @"Middle-Fix Index-Near-Tap", @"Next Tab");
    ADD_GESTURE(gestures1, @"Middle-Fix Index-Far-Tap", @"Previous Tab");
    ADD_GESTURE(gestures1, @"Middle-Fix Index-Slide-Out", @"Close / Close Tab");
    ADD_GESTURE(gestures1, @"Middle-Fix Index-Slide-In", @"Refresh");
    ADD_GESTURE(gestures1, @"Three-Swipe-Up", @"Show Desktop");
    ADD_GESTURE(gestures1, @"Three-Swipe-Down", @"Mission Control");
    ADD_GESTURE(gestures1, @"V-Shape", @"Move / Resize");
    ADD_GESTURE(gestures1, @"Middle Click", @"Middle Click");

    NSDictionary *app1 = [NSDictionary dictionaryWithObjectsAndKeys:@"All Applications", @"Application", @"", @"Path", gestures1, @"Gestures", nil];

    NSMutableArray *apps = [[NSMutableArray alloc] init];
    [apps addObject:app1];
    [Settings setKey:@"MagicMouseCommands" with:apps];
    [apps release];
    [gestures1 release];
}

+ (void)createDefaultPlist {
    notSynchronize = 1;

    //General
    [Settings setKey:@"enAll" withInt:1];
    [Settings setKey:@"ClickSpeed" withFloat:0.25];
    [Settings setKey:@"Sensitivity" withFloat:4.6666];
    [Settings setKey:@"ShowIcon" withInt:1];
    [Settings setKey:@"Revision" withInt:kCurrentRevision];
    [Settings setKey:@"LogLevel" withInt:0];

    //Trackpad
    [Settings setKey:@"enTPAll" withInt:1];
    [Settings setKey:@"Handed" withInt:0];

    //Magic Mouse
    [Settings setKey:@"enMMAll" withInt:1];
    [Settings setKey:@"MMHanded" withInt:0];

    //Recognition
    [Settings setKey:@"enCharRegTP" withInt:0];
    [Settings setKey:@"enCharRegMM" withInt:0];
    [Settings setKey:@"charRegMouseButton" withInt:0];
    [Settings setKey:@"charRegIndexRingDistance" withFloat:0.33];
    [Settings setKey:@"enOneDrawing" withInt:0];
    [Settings setKey:@"enTwoDrawing" withInt:1];

    [Settings trackpadDefault];
    [Settings magicMouseDefault];
    [Settings recognitionDefault];

    CFPreferencesAppSynchronize(appID);

    notSynchronize = 0;
}

+ (void)loadSettings2:(NSDictionary*)newSettings {
    if (!newSettings)
        return;

    if (settings != newSettings) {
        [settings release];
        settings = [[NSMutableDictionary alloc] initWithDictionary:newSettings];
    }

    //General
    // Missing means on: only the original prefpane wrote these defaults, and Magic Flow installs without it.
    enAll = [settings objectForKey:@"enAll"] ? [[settings objectForKey:@"enAll"] intValue] : 1;
    clickSpeed = [[settings objectForKey:@"ClickSpeed"] floatValue];
    stvt = [[settings objectForKey:@"Sensitivity"] floatValue];
    logLevel = [[settings objectForKey:@"LogLevel"] intValue];

    //Trackpad
    enTPAll = [[settings objectForKey:@"enTPAll"] intValue];
    enHanded = [[settings objectForKey:@"Handed"] intValue];

    //Magic Mouse
    enMMAll = [settings objectForKey:@"enMMAll"] ? [[settings objectForKey:@"enMMAll"] intValue] : 1;
    enMMHanded = [[settings objectForKey:@"MMHanded"] intValue];
    NSDictionary *edges = [settings objectForKey:@"EdgeModes"];
    if ([edges isKindOfClass:[NSDictionary class]]) {
        NSArray *names = @[@"Front", @"Back", @"Left", @"Right"];
        for (int i = 0; i < 4; i++) { int m = [[edges objectForKey:names[i]] intValue]; mmEdgeMode[i] = m >= 0 && m <= 6 ? m : 0; }
    }
    pointerSpeed = [[settings objectForKey:@"PointerSpeed"] floatValue];
    pointerScale = [settings objectForKey:@"PointerScale"] ? [[settings objectForKey:@"PointerScale"] floatValue] : 1;
    pointerAccelOff = [[settings objectForKey:@"PointerAccelOff"] intValue];
    scrollSpeed = [settings objectForKey:@"ScrollSpeed"] ? [[settings objectForKey:@"ScrollSpeed"] floatValue] : 1;
    if (scrollSpeed <= 0) scrollSpeed = 1;
    applyPointerSpeed();
    syncLinearMouse();

    //Recognition
    enCharRegTP = [[settings objectForKey:@"enCharRegTP"] intValue];
    enCharRegMM = [[settings objectForKey:@"enCharRegMM"] intValue];
    enOneDrawing = [[settings objectForKey:@"enOneDrawing"] intValue];
    enTwoDrawing = [[settings objectForKey:@"enTwoDrawing"] intValue];

    if (![settings objectForKey:@"charRegIndexRingDistance"])
        charRegIndexRingDistance = 0.3;
    else
        charRegIndexRingDistance = [[settings objectForKey:@"charRegIndexRingDistance"] floatValue];

    if (![settings objectForKey:@"charRegMouseButton"])
        charRegMouseButton = 0;
    else
        charRegMouseButton = [[settings objectForKey:@"charRegMouseButton"] intValue];


    trackpadCommands = [settings objectForKey:@"TrackpadCommands"];
    magicMouseCommands = [settings objectForKey:@"MagicMouseCommands"];
    recognitionCommands = [settings objectForKey:@"RecognitionCommands"];


    void (^optimize)(NSArray*, NSMutableDictionary*) = ^(NSArray *commands, NSMutableDictionary *map) {
        for (NSDictionary *app in commands) {
            NSString *appName = [app objectForKey:@"Application"];
            if (!isPrefPane) {
                if ([appName isEqualToString:@"Chrome"])
                    appName = @"Google Chrome";
                else if ([appName isEqualToString:@"Word"])
                    appName = @"Microsoft Word";
            }

            NSMutableDictionary *gestures = [[NSMutableDictionary alloc] init];
            for (NSDictionary *gesture in [app objectForKey:@"Gestures"]) {
                [gestures setObject:gesture forKey:[gesture objectForKey:@"Gesture"]];
            }
            [map setObject:gestures forKey:appName];
            [gestures release];
        }
    };

    // optimization for trackpad commands
    [trackpadMap release];
    trackpadMap = [[NSMutableDictionary alloc] init];
    optimize(trackpadCommands, trackpadMap);

    // optimization for magicmouse commands
    [magicMouseMap release];
    magicMouseMap = [[NSMutableDictionary alloc] init];
    optimize(magicMouseCommands, magicMouseMap);

    // optimization for recognition commands
    [recognitionMap release];
    recognitionMap = [[NSMutableDictionary alloc] init];
    optimize(recognitionCommands, recognitionMap);
}

+ (void)loadSettings {
    NSString *plistPath = [@"~/Library/Preferences/com.jitouch.Jitouch.plist" stringByStandardizingPath];

    NSData *plistXML = [[NSFileManager defaultManager] contentsAtPath:plistPath];
    NSError *error = nil;
    NSDictionary *newSettings = [NSPropertyListSerialization
                             propertyListWithData:plistXML
                             options:NSPropertyListMutableContainersAndLeaves
                             format:NULL
                             error:&error];
    [Settings loadSettings2:newSettings];
}

+ (void)loadSettings:(id)sender {
    @synchronized(sender) {
        if (hasloaded)
            return;
        [Settings loadSettings];
        hasloaded = YES;
    }
}

@end
