#import <UIKit/UIKit.h>

extern NSString *const XZPrefsDidChangeNotification;
extern NSString *const XZDynamicIslandDidChangeNotification;
extern NSString *const XZAccentColorDidChangeNotification;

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

// Anti-Delete / Anti-Unsend DMs
extern NSString *const XZKeyAntiDeleteDM;

// Face ID / Passcode Locks (3 separate toggles)
extern NSString *const XZKeyLockApp;
extern NSString *const XZKeyLockInbox;
extern NSString *const XZKeyLockFavorites;

// Profile & Comment Copy / Save Tools (3 separate toggles)
extern NSString *const XZKeySaveProfilePic;
extern NSString *const XZKeyCopyBio;
extern NSString *const XZKeyCopyCommentClean;

// Action Confirmations (4 separate toggles)
extern NSString *const XZKeyConfirmLike;
extern NSString *const XZKeyConfirmFollow;
extern NSString *const XZKeyConfirmRepost;
extern NSString *const XZKeyConfirmCall;

// HD Media Downloader (Share menu) & Story Download Button
extern NSString *const XZKeyMediaDownloader;
extern NSString *const XZKeyStoryDownloader;

// Dynamic Island Border (auto-sized to device model)
extern NSString *const XZKeyDynamicIsland;
extern NSString *const XZKeyIslandColorHex;
extern NSString *const XZKeyIslandRainbow;
extern NSString *const XZKeyIslandRainbowSpeed;

// Global App Accent Color
extern NSString *const XZKeyAccentEnabled;
extern NSString *const XZKeyAccentColorHex;

BOOL XZPref(NSString *key);
void XZSetPref(NSString *key, BOOL value);
NSString *XZStringPref(NSString *key);
void XZSetStringPref(NSString *key, NSString *value);
double XZFloatPref(NSString *key);
void XZSetFloatPref(NSString *key, double value);

BOOL XZReceiptBlocked(NSString *subKey);
NSString *XZFontsDirectory(void);

UIColor *XZColorFromHex(NSString *hex);
NSString *XZHexFromColor(UIColor *color);
UIColor *XZAccentColor(void);
UIColor *XZIslandBorderColor(void);
BOOL XZIsTikTokBrandRed(UIColor *color, CGFloat *outAlpha);

BOOL XZDeviceHasDynamicIsland(void);
CGRect XZDynamicIslandFrameForWindow(UIWindow *window);

void XZResetPrefs(void);
