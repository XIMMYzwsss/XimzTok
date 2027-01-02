#import <Foundation/Foundation.h>

extern NSString *const XZPrefsDidChangeNotification;

extern NSString *const XZKeyOLED;
extern NSString *const XZKeyGlass;
extern NSString *const XZKeyHideAds;
extern NSString *const XZKeyFullBleedVideo;
extern NSString *const XZKeyTabBarStyle; // @"split" or @"default"

// Country flag on video author & real user profiles
extern NSString *const XZKeyCountryFlag;

// Custom font toggle & selected font metadata
extern NSString *const XZKeyCustomFont;
extern NSString *const XZKeyCustomFontFile;
extern NSString *const XZKeyCustomFontName;

// Remove receipts master toggle + granular sub-toggles
extern NSString *const XZKeyRemoveReceipts;
extern NSString *const XZKeyReceiptMessages;
extern NSString *const XZKeyReceiptStories;
extern NSString *const XZKeyReceiptProfile;
extern NSString *const XZKeyReceiptVideo;
extern NSString *const XZKeyReceiptTyping;
extern NSString *const XZKeyReceiptOnline;

BOOL XZPref(NSString *key);
void XZSetPref(NSString *key, BOOL value);
NSString *XZStringPref(NSString *key);
void XZSetStringPref(NSString *key, NSString *value);
BOOL XZReceiptBlocked(NSString *subKey);
NSString *XZFontsDirectory(void);
void XZResetPrefs(void);
