#import "XZPrefs.h"

NSString *const XZKeyGlass = @"xz_glass";
NSString *const XZKeyGlassTabBar = @"xz_glass_tabbar";
NSString *const XZKeyGlassButtons = @"xz_glass_buttons";
NSString *const XZKeyGlassExtra = @"xz_glass_extra";
NSString *const XZKeyHideAds = @"xz_hide_ads";
NSString *const XZKeyOLED = @"xz_oled";

static void registerDefaultsOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSUserDefaults.standardUserDefaults registerDefaults:@{
            XZKeyGlass: @YES,
            XZKeyGlassTabBar: @YES,
            XZKeyGlassButtons: @YES,
            XZKeyGlassExtra: @YES,
            XZKeyHideAds: @YES,
            XZKeyOLED: @YES,
        }];
    });
}

BOOL XZPref(NSString *key) {
    registerDefaultsOnce();
    return [NSUserDefaults.standardUserDefaults boolForKey:key];
}

void XZSetPref(NSString *key, BOOL value) {
    registerDefaultsOnce();
    [NSUserDefaults.standardUserDefaults setBool:value forKey:key];
}

BOOL XZGlassOn(NSString *subKey) {
    return XZPref(XZKeyGlass) && (!subKey || XZPref(subKey));
}
