#import <Foundation/Foundation.h>

// Preference keys, all stored in TikTok's standard NSUserDefaults.
extern NSString *const XZKeyGlass;        // master liquid glass switch
extern NSString *const XZKeyGlassTabBar;  // bottom tab bar capsule
extern NSString *const XZKeyGlassButtons; // follow, search, nav buttons
extern NSString *const XZKeyGlassExtra;   // extra chrome: comments, entrances, sheets
extern NSString *const XZKeyHideAds;      // ad blocking
extern NSString *const XZKeyOLED;         // OLED black dark mode

BOOL XZPref(NSString *key);
void XZSetPref(NSString *key, BOOL value);
// Master glass switch AND the sub switch.
BOOL XZGlassOn(NSString *subKey);
