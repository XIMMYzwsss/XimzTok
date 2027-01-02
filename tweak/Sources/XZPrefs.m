#import "XZPrefs.h"
#import <sys/utsname.h>
#import <objc/message.h>

NSString *const XZPrefsDidChangeNotification = @"XZPrefsDidChangeNotification";
NSString *const XZDynamicIslandDidChangeNotification = @"XZDynamicIslandDidChangeNotification";
NSString *const XZAccentColorDidChangeNotification = @"XZAccentColorDidChangeNotification";

NSString *const XZKeyOLED = @"xz_oled";
NSString *const XZKeyGlass = @"xz_glass";
NSString *const XZKeyHideAds = @"xz_hide_ads";
NSString *const XZKeyFullBleedVideo = @"xz_fullbleed_video";
NSString *const XZKeyTabBarStyle = @"xz_tabbar_style";

NSString *const XZKeyCountryFlag = @"xz_country_flag";

NSString *const XZKeyCustomFont = @"xz_custom_font";
NSString *const XZKeyCustomFontFile = @"xz_custom_font_file";
NSString *const XZKeyCustomFontName = @"xz_custom_font_name";

NSString *const XZKeyRemoveReceipts = @"xz_remove_receipts";
NSString *const XZKeyReceiptMessages = @"xz_receipt_messages";
NSString *const XZKeyReceiptStories = @"xz_receipt_stories";
NSString *const XZKeyReceiptProfile = @"xz_receipt_profile";
NSString *const XZKeyReceiptVideo = @"xz_receipt_video";
NSString *const XZKeyReceiptTyping = @"xz_receipt_typing";
NSString *const XZKeyReceiptOnline = @"xz_receipt_online";

NSString *const XZKeyAntiDeleteDM = @"xz_antidelete_dm";

NSString *const XZKeyLockApp = @"xz_lock_app";
NSString *const XZKeyLockInbox = @"xz_lock_inbox";
NSString *const XZKeyLockFavorites = @"xz_lock_favorites";

NSString *const XZKeySaveProfilePic = @"xz_save_profile_pic";
NSString *const XZKeyCopyBio = @"xz_copy_bio";
NSString *const XZKeyCopyCommentClean = @"xz_copy_comment_clean";

NSString *const XZKeyConfirmLike = @"xz_confirm_like";
NSString *const XZKeyConfirmFollow = @"xz_confirm_follow";
NSString *const XZKeyConfirmRepost = @"xz_confirm_repost";
NSString *const XZKeyConfirmCall = @"xz_confirm_call";

NSString *const XZKeyMediaDownloader = @"xz_media_downloader";
NSString *const XZKeyStoryDownloader = @"xz_story_downloader";

NSString *const XZKeyDynamicIsland = @"xz_dynamic_island";
NSString *const XZKeyIslandColorHex = @"xz_island_color_hex";
NSString *const XZKeyIslandRainbow = @"xz_island_rainbow";
NSString *const XZKeyIslandRainbowSpeed = @"xz_island_rainbow_speed";

NSString *const XZKeyAccentEnabled = @"xz_accent_enabled";
NSString *const XZKeyAccentColorHex = @"xz_accent_color_hex";

static NSMutableDictionary<NSString *, NSNumber *> *gBoolCache;
static NSMutableDictionary<NSString *, NSString *> *gStrCache;
static double gCachedIslandSpeed = 1.0;
static BOOL gFastAccentOn = NO;
static UIColor *gCachedAccentColor = nil;
static UIColor *gCachedIslandColor = nil;

UIColor *XZColorFromHex(NSString *hex) {
    if (![hex isKindOfClass:NSString.class] || hex.length < 6) {
        return [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
    }
    NSString *clean = [hex stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# \t\n"]];
    unsigned int rgb = 0;
    if (clean.length == 6 && [[NSScanner scannerWithString:clean] scanHexInt:&rgb]) {
        return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                               green:((rgb >> 8) & 0xFF) / 255.0
                                blue:(rgb & 0xFF) / 255.0
                               alpha:1.0];
    }
    if (clean.length == 8 && [[NSScanner scannerWithString:clean] scanHexInt:&rgb]) {
        return [UIColor colorWithRed:((rgb >> 24) & 0xFF) / 255.0
                               green:((rgb >> 16) & 0xFF) / 255.0
                                blue:((rgb >> 8) & 0xFF) / 255.0
                               alpha:(rgb & 0xFF) / 255.0];
    }
    return [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
}

NSString *XZHexFromColor(UIColor *color) {
    if (!color) return @"#38BDF8";
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([color getWhite:&w alpha:&a]) { r = g = b = w; }
    }
    int ri = (int)llround(MAX(0.0, MIN(1.0, r)) * 255.0);
    int gi = (int)llround(MAX(0.0, MIN(1.0, g)) * 255.0);
    int bi = (int)llround(MAX(0.0, MIN(1.0, b)) * 255.0);
    return [NSString stringWithFormat:@"#%02X%02X%02X", ri, gi, bi];
}

static NSDictionary<NSString *, id> *xzDefaultValues(void) {
    return @{
        XZKeyOLED: @YES,
        XZKeyGlass: @YES,
        XZKeyHideAds: @YES,
        XZKeyFullBleedVideo: @NO,
        XZKeyTabBarStyle: @"split",
        XZKeyCountryFlag: @NO,
        XZKeyCustomFont: @NO,
        XZKeyCustomFontFile: @"",
        XZKeyCustomFontName: @"",
        XZKeyRemoveReceipts: @NO,
        XZKeyReceiptMessages: @YES,
        XZKeyReceiptStories: @YES,
        XZKeyReceiptProfile: @YES,
        XZKeyReceiptVideo: @YES,
        XZKeyReceiptTyping: @YES,
        XZKeyReceiptOnline: @YES,
        XZKeyAntiDeleteDM: @NO,
        XZKeyLockApp: @NO,
        XZKeyLockInbox: @NO,
        XZKeyLockFavorites: @NO,
        XZKeySaveProfilePic: @YES,
        XZKeyCopyBio: @YES,
        XZKeyCopyCommentClean: @YES,
        XZKeyConfirmLike: @NO,
        XZKeyConfirmFollow: @NO,
        XZKeyConfirmRepost: @NO,
        XZKeyConfirmCall: @NO,
        XZKeyMediaDownloader: @YES,
        XZKeyStoryDownloader: @YES,
        XZKeyDynamicIsland: @NO,
        XZKeyIslandColorHex: @"#38BDF8",
        XZKeyIslandRainbow: @NO,
        XZKeyIslandRainbowSpeed: @1.0,
        XZKeyAccentEnabled: @NO,
        XZKeyAccentColorHex: @"#38BDF8",
    };
}

static void xzReloadAllCaches(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSDictionary<NSString *, id> *defs = xzDefaultValues();
    [d registerDefaults:defs];
    if (!gBoolCache) gBoolCache = [NSMutableDictionary dictionaryWithCapacity:32];
    if (!gStrCache) gStrCache = [NSMutableDictionary dictionaryWithCapacity:8];
    for (NSString *k in defs) {
        id defVal = defs[k];
        if ([defVal isKindOfClass:NSString.class]) {
            gStrCache[k] = [d stringForKey:k] ?: (NSString *)defVal;
        } else if (strcmp([defVal objCType], @encode(BOOL)) == 0 || [defVal isEqual:@YES] || [defVal isEqual:@NO]) {
            if (![k isEqualToString:XZKeyIslandRainbowSpeed]) {
                gBoolCache[k] = @([d boolForKey:k]);
            }
        }
    }
    double spd = [d doubleForKey:XZKeyIslandRainbowSpeed];
    gCachedIslandSpeed = (spd >= 0.1 && spd <= 8.0) ? spd : 1.0;
    gFastAccentOn = [gBoolCache[XZKeyAccentEnabled] boolValue];
    gCachedAccentColor = XZColorFromHex(gStrCache[XZKeyAccentColorHex]);
    gCachedIslandColor = XZColorFromHex(gStrCache[XZKeyIslandColorHex]);
}

static void xzEnsureCache(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        xzReloadAllCaches();
    });
}

BOOL XZPref(NSString *key) {
    xzEnsureCache();
    if (key == XZKeyAccentEnabled) return gFastAccentOn;
    NSNumber *n = gBoolCache[key];
    return n ? n.boolValue : [NSUserDefaults.standardUserDefaults boolForKey:key];
}

void XZSetPref(NSString *key, BOOL value) {
    xzEnsureCache();
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setBool:value forKey:key];
    gBoolCache[key] = @(value);
    if ([key isEqualToString:XZKeyAccentEnabled]) gFastAccentOn = value;
    [d synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:key];
    if ([key isEqualToString:XZKeyDynamicIsland] || [key isEqualToString:XZKeyIslandRainbow]) {
        [NSNotificationCenter.defaultCenter postNotificationName:XZDynamicIslandDidChangeNotification object:nil];
    } else if ([key isEqualToString:XZKeyAccentEnabled]) {
        [NSNotificationCenter.defaultCenter postNotificationName:XZAccentColorDidChangeNotification object:nil];
    }
}

NSString *XZStringPref(NSString *key) {
    xzEnsureCache();
    return gStrCache[key] ?: ([NSUserDefaults.standardUserDefaults stringForKey:key] ?: @"");
}

void XZSetStringPref(NSString *key, NSString *value) {
    xzEnsureCache();
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSString *clean = [value copy] ?: @"";
    if (clean.length > 0) [d setObject:clean forKey:key];
    else [d removeObjectForKey:key];
    gStrCache[key] = clean;
    if ([key isEqualToString:XZKeyAccentColorHex]) {
        gCachedAccentColor = XZColorFromHex(clean);
        [NSNotificationCenter.defaultCenter postNotificationName:XZAccentColorDidChangeNotification object:nil];
    } else if ([key isEqualToString:XZKeyIslandColorHex]) {
        gCachedIslandColor = XZColorFromHex(clean);
        [NSNotificationCenter.defaultCenter postNotificationName:XZDynamicIslandDidChangeNotification object:nil];
    }
    [d synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:key];
}

double XZFloatPref(NSString *key) {
    xzEnsureCache();
    if ([key isEqualToString:XZKeyIslandRainbowSpeed]) return gCachedIslandSpeed;
    return [NSUserDefaults.standardUserDefaults doubleForKey:key];
}

void XZSetFloatPref(NSString *key, double value) {
    xzEnsureCache();
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setDouble:value forKey:key];
    if ([key isEqualToString:XZKeyIslandRainbowSpeed]) {
        gCachedIslandSpeed = value;
        [NSNotificationCenter.defaultCenter postNotificationName:XZDynamicIslandDidChangeNotification object:nil];
    }
    [d synchronize];
}

BOOL XZReceiptBlocked(NSString *subKey) {
    return XZPref(XZKeyRemoveReceipts) && XZPref(subKey);
}

NSString *XZFontsDirectory(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    if (!base.length) base = NSTemporaryDirectory();
    NSString *dir = [base stringByAppendingPathComponent:@"XimzTok/Fonts"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

UIColor *XZAccentColor(void) {
    xzEnsureCache();
    return gCachedAccentColor ?: [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
}

UIColor *XZIslandBorderColor(void) {
    xzEnsureCache();
    return gCachedIslandColor ?: [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
}

// Matches TikTok's signature pinkish-red brand accent (#FE2C55 / #FF2C55 / #F52950 / #EB1747)
BOOL XZIsTikTokBrandRed(UIColor *color, CGFloat *outAlpha) {
    if (!color || !gFastAccentOn) return NO;
    if (color == UIColor.clearColor || color == UIColor.blackColor || color == UIColor.whiteColor || color == gCachedAccentColor) {
        return NO;
    }
    CGFloat h = 0, s = 0, b = 0, a = 0;
    if (![color getHue:&h saturation:&s brightness:&b alpha:&a]) return NO;
    if (a < 0.08) return NO;
    // TikTok primary pink-red sits around hue ~0.955..0.985 (344..355 deg), high saturation & brightness.
    BOOL isPinkRedHue = (h >= 0.915 && h <= 1.0) || (h >= 0.0 && h <= 0.028);
    if (isPinkRedHue && s >= 0.58 && b >= 0.65) {
        if (outAlpha) *outAlpha = a;
        return YES;
    }
    return NO;
}

static NSString *xzHardwareMachineModel(void) {
    static NSString *machine;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        struct utsname sys;
        if (uname(&sys) == 0) {
            machine = [NSString stringWithUTF8String:sys.machine];
        }
        if (!machine.length) machine = @"";
    });
    return machine;
}

static void xzParseIPhoneModel(int *outMajor, int *outMinor) {
    *outMajor = 0;
    *outMinor = 0;
    NSString *m = xzHardwareMachineModel();
    if ([m hasPrefix:@"iPhone"]) {
        NSArray<NSString *> *parts = [[m substringFromIndex:6] componentsSeparatedByString:@","];
        if (parts.count >= 2) {
            *outMajor = parts[0].intValue;
            *outMinor = parts[1].intValue;
        }
    }
}

static UIWindow *xzActiveKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) return w;
        }
        UIWindow *first = ((UIWindowScene *)scene).windows.firstObject;
        if (first) return first;
    }
    return nil;
}

// Only returns YES on iPhones equipped with Dynamic Island:
//   - iPhone15,2 / 15,3 (14 Pro / 14 Pro Max), 15,4 / 15,5 (15 / 15 Plus)
//   - iPhone16,* (15 Pro / 15 Pro Max)
//   - iPhone17,1..4 (16 Pro / 16 Pro Max / 16 / 16 Plus; excludes iPhone17,5 = 16e notch)
//   - iPhone18,* / iPhone19,*+ (17 series & 18 series smaller Dynamic Island pill)
//   - Also detects via safeAreaInsets.top >= 53.0pt in case SideloadSpoofer spoofs hw.machine!
BOOL XZDeviceHasDynamicIsland(void) {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return NO;
    int major = 0, minor = 0;
    xzParseIPhoneModel(&major, &minor);
    if (major >= 15) {
        if (major == 17 && minor == 5) return NO; // iPhone 16e has a notch
        return YES;
    }
    UIWindow *win = xzActiveKeyWindow();
    if (win && win.safeAreaInsets.top >= 53.0) {
        return YES;
    }
    return NO;
}

// Automatically computes the exact idle Dynamic Island capsule frame for the user's iPhone model
// (including both the Original Dynamic Island and the newer smaller Dynamic Island pill!).
CGRect XZDynamicIslandFrameForWindow(UIWindow *window) {
    UIWindow *win = window ?: xzActiveKeyWindow();
    CGFloat screenW = win ? win.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    CGFloat safeTop = win ? win.safeAreaInsets.top : 59.0;

    // 1. Check if UIKit exposes the exact hardware systemApertureLayoutGuide CGRect on this OS
    if (win) {
        SEL apSel = NSSelectorFromString(@"_systemApertureLayoutGuide");
        if ([win respondsToSelector:apSel]) {
            id guide = ((id (*)(id, SEL))objc_msgSend)(win, apSel);
            if ([guide isKindOfClass:UILayoutGuide.class]) {
                CGRect gr = ((UILayoutGuide *)guide).layoutFrame;
                if (gr.size.width >= 60.0 && gr.size.width <= 150.0 && gr.size.height >= 28.0 && gr.size.height <= 44.0) {
                    return gr;
                }
            }
        }
    }

    // 2. Exact hardware model dimensions (Original Dynamic Island vs New Smaller Pill)
    int major = 0, minor = 0;
    xzParseIPhoneModel(&major, &minor);

    // Newer generation Pro models with narrowed Dynamic Island pill (iPhone19,*+)
    BOOL isSmallerPillGen = (major >= 19);
    CGFloat pillW = isSmallerPillGen ? 86.0 : 126.0;
    CGFloat pillH = isSmallerPillGen ? 36.0 : 37.333333333333336;

    // Top Y offset: 62pt safe-area phones (16 Pro/Max, 17 Pro/Max, 18 Pro/Max) sit at y = 14.0pt;
    // 59pt safe-area phones (14 Pro/Max, 15/15 Pro, 16/16 Plus) sit at y = 11.0pt.
    CGFloat pillY = (safeTop >= 61.0) ? 14.0 : 11.0;
    CGFloat pillX = (screenW - pillW) * 0.5;
    return CGRectMake(pillX, pillY, pillW, pillH);
}

void XZResetPrefs(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *fontFile = [defaults stringForKey:XZKeyCustomFontFile];
    if (fontFile.length > 0) {
        [NSFileManager.defaultManager removeItemAtPath:[XZFontsDirectory() stringByAppendingPathComponent:fontFile] error:nil];
    }
    for (NSString *key in xzDefaultValues().allKeys) {
        [defaults removeObjectForKey:key];
    }
    [defaults synchronize];
    xzReloadAllCaches();
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:XZDynamicIslandDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:XZAccentColorDidChangeNotification object:nil];
}
