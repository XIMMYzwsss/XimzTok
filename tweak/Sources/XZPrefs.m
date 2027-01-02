#import "XZPrefs.h"

NSString *const XZPrefsDidChangeNotification = @"XZPrefsDidChangeNotification";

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

static BOOL gCachedOLED = YES;
static BOOL gCachedGlass = YES;
static BOOL gCachedHideAds = YES;
static BOOL gCachedFullBleed = NO;
static BOOL gCachedCountryFlag = NO;
static BOOL gCachedCustomFont = NO;
static BOOL gCachedRemoveReceipts = NO;
static BOOL gCachedReceiptMessages = YES;
static BOOL gCachedReceiptStories = YES;
static BOOL gCachedReceiptProfile = YES;
static BOOL gCachedReceiptVideo = YES;
static BOOL gCachedReceiptTyping = YES;
static BOOL gCachedReceiptOnline = YES;

static NSString *gCachedTabBarStyle = @"split";
static NSString *gCachedCustomFontFile = @"";
static NSString *gCachedCustomFontName = @"";

static void xzLoadCache(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        [d registerDefaults:@{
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
        }];
        gCachedOLED = [d boolForKey:XZKeyOLED];
        gCachedGlass = [d boolForKey:XZKeyGlass];
        gCachedHideAds = [d boolForKey:XZKeyHideAds];
        gCachedFullBleed = [d boolForKey:XZKeyFullBleedVideo];
        gCachedCountryFlag = [d boolForKey:XZKeyCountryFlag];
        gCachedCustomFont = [d boolForKey:XZKeyCustomFont];
        gCachedRemoveReceipts = [d boolForKey:XZKeyRemoveReceipts];
        gCachedReceiptMessages = [d boolForKey:XZKeyReceiptMessages];
        gCachedReceiptStories = [d boolForKey:XZKeyReceiptStories];
        gCachedReceiptProfile = [d boolForKey:XZKeyReceiptProfile];
        gCachedReceiptVideo = [d boolForKey:XZKeyReceiptVideo];
        gCachedReceiptTyping = [d boolForKey:XZKeyReceiptTyping];
        gCachedReceiptOnline = [d boolForKey:XZKeyReceiptOnline];

        NSString *style = [d stringForKey:XZKeyTabBarStyle];
        gCachedTabBarStyle = ([style isEqualToString:@"default"] || [style isEqualToString:@"split"]) ? style : @"split";
        gCachedCustomFontFile = [d stringForKey:XZKeyCustomFontFile] ?: @"";
        gCachedCustomFontName = [d stringForKey:XZKeyCustomFontName] ?: @"";
    });
}

BOOL XZPref(NSString *key) {
    xzLoadCache();
    if (key == XZKeyGlass || [key isEqualToString:XZKeyGlass]) return gCachedGlass;
    if (key == XZKeyHideAds || [key isEqualToString:XZKeyHideAds]) return gCachedHideAds;
    if (key == XZKeyOLED || [key isEqualToString:XZKeyOLED]) return gCachedOLED;
    if (key == XZKeyFullBleedVideo || [key isEqualToString:XZKeyFullBleedVideo]) return gCachedFullBleed;
    if (key == XZKeyCountryFlag || [key isEqualToString:XZKeyCountryFlag]) return gCachedCountryFlag;
    if (key == XZKeyCustomFont || [key isEqualToString:XZKeyCustomFont]) return gCachedCustomFont;
    if (key == XZKeyRemoveReceipts || [key isEqualToString:XZKeyRemoveReceipts]) return gCachedRemoveReceipts;
    if (key == XZKeyReceiptMessages || [key isEqualToString:XZKeyReceiptMessages]) return gCachedReceiptMessages;
    if (key == XZKeyReceiptStories || [key isEqualToString:XZKeyReceiptStories]) return gCachedReceiptStories;
    if (key == XZKeyReceiptProfile || [key isEqualToString:XZKeyReceiptProfile]) return gCachedReceiptProfile;
    if (key == XZKeyReceiptVideo || [key isEqualToString:XZKeyReceiptVideo]) return gCachedReceiptVideo;
    if (key == XZKeyReceiptTyping || [key isEqualToString:XZKeyReceiptTyping]) return gCachedReceiptTyping;
    if (key == XZKeyReceiptOnline || [key isEqualToString:XZKeyReceiptOnline]) return gCachedReceiptOnline;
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
    else if ([key isEqualToString:XZKeyCountryFlag]) gCachedCountryFlag = value;
    else if ([key isEqualToString:XZKeyCustomFont]) gCachedCustomFont = value;
    else if ([key isEqualToString:XZKeyRemoveReceipts]) gCachedRemoveReceipts = value;
    else if ([key isEqualToString:XZKeyReceiptMessages]) gCachedReceiptMessages = value;
    else if ([key isEqualToString:XZKeyReceiptStories]) gCachedReceiptStories = value;
    else if ([key isEqualToString:XZKeyReceiptProfile]) gCachedReceiptProfile = value;
    else if ([key isEqualToString:XZKeyReceiptVideo]) gCachedReceiptVideo = value;
    else if ([key isEqualToString:XZKeyReceiptTyping]) gCachedReceiptTyping = value;
    else if ([key isEqualToString:XZKeyReceiptOnline]) gCachedReceiptOnline = value;
    [defaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
}

NSString *XZStringPref(NSString *key) {
    xzLoadCache();
    if (key == XZKeyTabBarStyle || [key isEqualToString:XZKeyTabBarStyle]) return gCachedTabBarStyle ?: @"split";
    if (key == XZKeyCustomFontFile || [key isEqualToString:XZKeyCustomFontFile]) return gCachedCustomFontFile ?: @"";
    if (key == XZKeyCustomFontName || [key isEqualToString:XZKeyCustomFontName]) return gCachedCustomFontName ?: @"";
    return [NSUserDefaults.standardUserDefaults stringForKey:key] ?: @"";
}

void XZSetStringPref(NSString *key, NSString *value) {
    xzLoadCache();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (value.length > 0) {
        [defaults setObject:value forKey:key];
    } else {
        [defaults removeObjectForKey:key];
    }
    NSString *clean = [value copy] ?: @"";
    if ([key isEqualToString:XZKeyTabBarStyle]) gCachedTabBarStyle = clean.length ? clean : @"split";
    else if ([key isEqualToString:XZKeyCustomFontFile]) gCachedCustomFontFile = clean;
    else if ([key isEqualToString:XZKeyCustomFontName]) gCachedCustomFontName = clean;
    [defaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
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

void XZResetPrefs(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *fontFile = [defaults stringForKey:XZKeyCustomFontFile];
    if (fontFile.length > 0) {
        [NSFileManager.defaultManager removeItemAtPath:[XZFontsDirectory() stringByAppendingPathComponent:fontFile] error:nil];
    }
    NSArray<NSString *> *allKeys = @[
        XZKeyOLED, XZKeyGlass, XZKeyHideAds, XZKeyFullBleedVideo, XZKeyTabBarStyle,
        XZKeyCountryFlag, XZKeyCustomFont, XZKeyCustomFontFile, XZKeyCustomFontName,
        XZKeyRemoveReceipts, XZKeyReceiptMessages, XZKeyReceiptStories, XZKeyReceiptProfile,
        XZKeyReceiptVideo, XZKeyReceiptTyping, XZKeyReceiptOnline
    ];
    for (NSString *key in allKeys) {
        [defaults removeObjectForKey:key];
    }
    gCachedOLED = YES;
    gCachedGlass = YES;
    gCachedHideAds = YES;
    gCachedFullBleed = NO;
    gCachedCountryFlag = NO;
    gCachedCustomFont = NO;
    gCachedRemoveReceipts = NO;
    gCachedReceiptMessages = YES;
    gCachedReceiptStories = YES;
    gCachedReceiptProfile = YES;
    gCachedReceiptVideo = YES;
    gCachedReceiptTyping = YES;
    gCachedReceiptOnline = YES;
    gCachedTabBarStyle = @"split";
    gCachedCustomFontFile = @"";
    gCachedCustomFontName = @"";
    [defaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:XZPrefsDidChangeNotification object:nil];
}
