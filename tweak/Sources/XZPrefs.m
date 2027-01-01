#import "XZPrefs.h"

NSString *const XZPrefsDidChangeNotification = @"XZPrefsDidChangeNotification";

NSString *const XZKeyOLED = @"xz_oled";
NSString *const XZKeyGlass = @"xz_glass";
NSString *const XZKeyHideAds = @"xz_hide_ads";
NSString *const XZKeyFullBleedVideo = @"xz_fullbleed_video";

static BOOL gCachedOLED = YES;
static BOOL gCachedGlass = YES;
static BOOL gCachedHideAds = YES;
static BOOL gCachedFullBleed = NO;

static void xzLoadCache(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        [d registerDefaults:@{
            XZKeyOLED: @YES,
            XZKeyGlass: @YES,
            XZKeyHideAds: @YES,
            XZKeyFullBleedVideo: @NO,
        }];
        gCachedOLED = [d boolForKey:XZKeyOLED];
        gCachedGlass = [d boolForKey:XZKeyGlass];
        gCachedHideAds = [d boolForKey:XZKeyHideAds];
        gCachedFullBleed = [d boolForKey:XZKeyFullBleedVideo];
    });
}

BOOL XZPref(NSString *key) {
    xzLoadCache();
    if (key == XZKeyGlass || [key isEqualToString:XZKeyGlass]) return gCachedGlass;
    if (key == XZKeyHideAds || [key isEqualToString:XZKeyHideAds]) return gCachedHideAds;
    if (key == XZKeyOLED || [key isEqualToString:XZKeyOLED]) return gCachedOLED;
    if (key == XZKeyFullBleedVideo || [key isEqualToString:XZKeyFullBleedVideo]) return gCachedFullBleed;
    return [NSUserDefaults.standardUserDefaults boolForKey:key];
}

void XZSetPref(NSString *key, BOOL value) {
    xzLoadCache();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:value forKey:key];
    if ([key isEqualToString:XZKeyGlass]) gCachedGlass = value;
    else if ([key isEqualToString:XZKeyHideAds]) gCachedHideAds = value;
    else if ([key isEqualToString:XZKeyOLED]) gCachedOLED = value;
    else if ([key isEqualToString:XZKeyFullBleedVideo]) gCachedFullBleed = value;
    [defaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
}

void XZResetPrefs(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (NSString *key in @[XZKeyOLED, XZKeyGlass, XZKeyHideAds, XZKeyFullBleedVideo]) {
        [defaults removeObjectForKey:key];
    }
    gCachedOLED = YES;
    gCachedGlass = YES;
    gCachedHideAds = YES;
    gCachedFullBleed = NO;
    [defaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
}
