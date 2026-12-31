#import "XZPrefs.h"

NSString *const XZPrefsDidChangeNotification = @"XZPrefsDidChangeNotification";

NSString *const XZKeyOLED = @"xz_oled";
NSString *const XZKeyGlass = @"xz_glass";
NSString *const XZKeyGlassTabBar = @"xz_glass_tabbar";
NSString *const XZKeyGlassButtons = @"xz_glass_buttons";
NSString *const XZKeyHideAds = @"xz_hide_ads";

static void xzRegisterDefaults(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSUserDefaults.standardUserDefaults registerDefaults:@{
            XZKeyOLED: @YES,
            XZKeyGlass: @YES,
            XZKeyGlassTabBar: @YES,
            XZKeyGlassButtons: @YES,
            XZKeyHideAds: @YES,
        }];
    });
}

BOOL XZPref(NSString *key) {
    xzRegisterDefaults();
    return [NSUserDefaults.standardUserDefaults boolForKey:key];
}

void XZSetPref(NSString *key, BOOL value) {
    xzRegisterDefaults();
    [NSUserDefaults.standardUserDefaults setBool:value forKey:key];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
}

BOOL XZGlassEnabled(NSString *subKey) {
    return XZPref(XZKeyGlass) && (!subKey || XZPref(subKey));
}

void XZResetPrefs(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (NSString *key in @[XZKeyOLED, XZKeyGlass, XZKeyGlassTabBar, XZKeyGlassButtons, XZKeyHideAds]) {
        [defaults removeObjectForKey:key];
    }
    xzRegisterDefaults();
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
}
