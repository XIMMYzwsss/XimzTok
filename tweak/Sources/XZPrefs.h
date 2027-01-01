#import <Foundation/Foundation.h>

extern NSString *const XZPrefsDidChangeNotification;

extern NSString *const XZKeyOLED;
extern NSString *const XZKeyGlass;
extern NSString *const XZKeyHideAds;
extern NSString *const XZKeyFullBleedVideo;
extern NSString *const XZKeyTabBarStyle; // @"split" or @"default"

BOOL XZPref(NSString *key);
void XZSetPref(NSString *key, BOOL value);
NSString *XZStringPref(NSString *key);
void XZSetStringPref(NSString *key, NSString *value);
void XZResetPrefs(void);
