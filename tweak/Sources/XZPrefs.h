#import <Foundation/Foundation.h>

extern NSString *const XZPrefsDidChangeNotification;

extern NSString *const XZKeyOLED;
extern NSString *const XZKeyGlass;
extern NSString *const XZKeyHideAds;
extern NSString *const XZKeyFullBleedVideo;

BOOL XZPref(NSString *key);
void XZSetPref(NSString *key, BOOL value);
void XZResetPrefs(void);
