#import <Foundation/Foundation.h>

extern NSString *const XZPrefsDidChangeNotification;

extern NSString *const XZKeyOLED;
extern NSString *const XZKeyGlass;
extern NSString *const XZKeyGlassTabBar;
extern NSString *const XZKeyGlassButtons;
extern NSString *const XZKeyHideAds;

BOOL XZPref(NSString *key);
void XZSetPref(NSString *key, BOOL value);
BOOL XZGlassEnabled(NSString *subKey);
void XZResetPrefs(void);
