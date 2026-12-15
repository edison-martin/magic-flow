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
float pointerSpeed, scrollSpeed = 1, pinchSpeed = 1;
int swipeDesktops = 1;

// Sets every mouse's acceleration with the public HID client API (IOKit hidsystem/IOHIDServiceClient.h): the same
// HIDMouseAcceleration value System Settings writes, 16.16 fixed point (3.0 read back as 196608 on 2026-12-02).
// macOS can reset it when a mouse reconnects, so the app delegate calls this again every few seconds.
void applyPointerSpeed(void) {
    static int wasSet;
    if (pointerSpeed <= 0 && !wasSet) return; // never touched: leave macOS's speed alone
    double v = pointerSpeed;
    if (v <= 0) { // turned off: hand back the System Settings speed
        id sys = [[NSUserDefaults standardUserDefaults] objectForKey:@"com.apple.mouse.scaling"];
        wasSet = 0;
        if (!sys) return;
        v = [sys doubleValue];
    }
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSNumber *fixed = [NSNumber numberWithLong:lround(v * 65536)];
    for (id s in (NSArray *)services)
        if (IOHIDServiceClientConformsTo((IOHIDServiceClientRef)s, kHIDPage_GenericDesktop, kHIDUsage_GD_Mouse))
            IOHIDServiceClientSetProperty((IOHIDServiceClientRef)s, CFSTR(kIOHIDMouseAccelerationType), (CFNumberRef)fixed);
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
    if (clickSpeed <= 0) clickSpeed = 0.25; // never saved: Jitouch's default
    stvt = 4.6666; // fixed at Jitouch's default: it compares contact size, and the mouse can't measure pressure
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
    scrollSpeed = [settings objectForKey:@"ScrollSpeed"] ? [[settings objectForKey:@"ScrollSpeed"] floatValue] : 1;
    if (scrollSpeed <= 0) scrollSpeed = 1;
    pinchSpeed = [settings objectForKey:@"PinchSpeed"] ? [[settings objectForKey:@"PinchSpeed"] floatValue] : 1;
    if (pinchSpeed <= 0) pinchSpeed = 1;
    swipeDesktops = [settings objectForKey:@"SwipeDesktops"] ? [[settings objectForKey:@"SwipeDesktops"] intValue] : 1;
    applyPointerSpeed();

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
