//
//  Settings.h
//  Jitouch
//
//  Copyright 2021 Supasorn Suwajanakorn and Sukolsak Sakshuwong. All rights reserved.
//

#import <Cocoa/Cocoa.h>

#define kCurrentRevision 26
#define kAcceptableOldestRevision 13
#define appID CFSTR("com.jitouch.Jitouch")

extern NSMutableDictionary *settings;
extern NSMutableDictionary *trackpadMap;
extern NSMutableDictionary *magicMouseMap;
extern NSMutableDictionary *recognitionMap;

//General
extern float clickSpeed;
extern float stvt;
extern int enAll;
extern int logLevel;
typedef enum log_level_t : int {
    LOG_LEVEL_ERROR = -1,
    LOG_LEVEL_DEFAULT = 0,
    LOG_LEVEL_INFO = 1,
    LOG_LEVEL_DEBUG = 2,
    LOG_LEVEL_TRACE = 3,
} log_level_t;

//Trackpad
extern int enTPAll;
extern int enHanded;

//Magic Mouse
extern int enMMAll;
extern int enMMHanded;
// Magic Mouse edge sliders, indexed front, back, left, right: 0 off, 1 volume, 2 brightness, 3 tabs,
// 4 zoom, 5 undo/redo, 6 desktops (mmEdgeStep in Gesture.m).
extern int mmEdgeMode[4];
// Speed tab of Magic Flow Settings. pointerSpeed: 0 leaves macOS's own speed alone, else the System Settings
// tracking-speed number (its slider stops at 3). scrollSpeed: multiplier on every scroll, 1 = normal.
extern float pointerSpeed, scrollSpeed;
// pinchSpeed: multiplier on pinch to zoom (and on the text-size steps it sends to terminals), 1 = normal.
extern float pinchSpeed;
// swipeDesktops: three fingers swiped sideways on the mouse switch desktops.
extern int swipeDesktops;
void applyPointerSpeed(void);
void scaleScroll(CGEventRef event, double k);

//Character Recognition
extern int enCharRegTP;
extern int enCharRegMM;
extern float charRegIndexRingDistance;
extern int charRegMouseButton;
extern int enOneDrawing, enTwoDrawing;

extern NSMutableArray *trackpadCommands;
extern NSMutableArray *magicMouseCommands;
extern NSMutableArray *recognitionCommands;

extern BOOL hasloaded;

extern BOOL isPrefPane;


@interface Settings : NSObject

+ (void)loadSettings;
//+ (void)noteSettingsUpdated;
+ (void)noteSettingsUpdated2;
+ (void)setKey:(NSString*)aKey withInt:(int)aValue;
//+ (void)setKey:(NSString*)aKey withFloat:(float)aValue;
+ (void)setKey:(NSString*)aKey with:(id)aValue;
//+ (void)trackpadDefault;
//+ (void)magicMouseDefault;
//+ (void)recognitionDefault;
//+ (void)createDefaultPlist;
+ (void)loadSettings:(id)sender;
+ (void)loadSettings2:(NSDictionary*)newSettings;

@end
