#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Country Flag Badge on Feed Video Author Names AND Real User Profiles (TikTok 48.3.0):
//   - Zero `layoutSubviews` hooks (100% event-driven, zero iOS 26/27 ObservationTracking freeze risk).
//   - Zero KVC `valueForKey:` exceptions (O(1) `class_getInstanceVariable` + `object_getIvar`).
//   - Caches `userID / secUserID / uniqueID -> ISO2 region` across feed videos & profile post grids
//     so Real Profiles show the creator's flag even when TikTok's profile endpoint omits `user.region`!

static NSString *const kXZRegionLearnedNotification = @"XZUserRegionLearnedNotification";
static NSMutableDictionary<NSString *, NSString *> *gUserRegionMap;
static os_unfair_lock gRegionLock = OS_UNFAIR_LOCK_INIT;
static const void *kXZProfileObserverInstalledKey = &kXZProfileObserverInstalledKey;

@interface NSObject (XZCountryFlagSelectors)
- (id)profileContext;
- (id)author;
- (NSString *)region;
- (NSString *)accountRegion;
- (NSString *)countryCode;
- (NSString *)passport_region;
- (NSString *)userID;
- (NSString *)secUserID;
- (NSString *)uniqueID;
- (UILabel *)nameLabel;
- (void)updateLabelConstraints;
- (void)updateUI;
@end

static id xzFastObjIvar(id obj, const char *name) {
    if (!obj || !name) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(obj, iv);
}

static NSString *xzNormalizeISO2Region(NSString *raw) {
    if (![raw isKindOfClass:NSString.class] || raw.length < 2) return nil;
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length > 2 && ([trimmed containsString:@"_"] || [trimmed containsString:@"-"])) {
        NSArray<NSString *> *parts = [trimmed componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"_-"]];
        if (parts.lastObject.length == 2) trimmed = parts.lastObject;
    }
    if (trimmed.length != 2) return nil;
    NSString *upper = trimmed.uppercaseString;
    unichar c0 = [upper characterAtIndex:0];
    unichar c1 = [upper characterAtIndex:1];
    if (c0 < 'A' || c0 > 'Z' || c1 < 'A' || c1 > 'Z') return nil;
    // Filter reserved/non-country placeholders like "ZZ" or "XX"
    if ([upper isEqualToString:@"ZZ"] || [upper isEqualToString:@"XX"]) return nil;
    return upper;
}

static NSString *xzFlagEmojiForISO2(NSString *iso2) {
    NSString *code = xzNormalizeISO2Region(iso2);
    if (!code) return nil;
    uint32_t first = (uint32_t)[code characterAtIndex:0] + 0x1F1E6 - 'A';
    uint32_t second = (uint32_t)[code characterAtIndex:1] + 0x1F1E6 - 'A';
    uint32_t pair[2] = { first, second };
    return [[NSString alloc] initWithBytes:pair length:sizeof(pair) encoding:NSUTF32LittleEndianStringEncoding];
}

// Detect any Unicode Regional Indicator Symbol (U+1F1E6..U+1F1FF -> UTF-16 0xD83C 0xDDE6..0xDDFF)
// so we never append/prepend a second flag on reused labels.
static BOOL xzTextHasFlagEmoji(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length < 2) return NO;
    NSUInteger len = text.length;
    for (NSUInteger i = 0; i + 1 < len; i++) {
        unichar hi = [text characterAtIndex:i];
        if (hi == 0xD83C) {
            unichar lo = [text characterAtIndex:i + 1];
            if (lo >= 0xDDE6 && lo <= 0xDDFF) return YES;
        }
    }
    return NO;
}

static NSString *xzStringProp(id obj, SEL sel, const char *ivarFallback) {
    if (!obj) return nil;
    if (sel && [obj respondsToSelector:sel]) {
        id val = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
        if ([val isKindOfClass:NSString.class] && ((NSString *)val).length > 0) return (NSString *)val;
    }
    if (ivarFallback) {
        id val = xzFastObjIvar(obj, ivarFallback);
        if ([val isKindOfClass:NSString.class] && ((NSString *)val).length > 0) return (NSString *)val;
    }
    return nil;
}

static void xzRecordUserRegion(id userObj, NSString *iso2, BOOL notifyIfNew) {
    NSString *code = xzNormalizeISO2Region(iso2);
    if (!userObj || !code) return;
    NSString *uid = xzStringProp(userObj, @selector(userID), "_userID");
    NSString *sec = xzStringProp(userObj, @selector(secUserID), "_secUserID");
    NSString *uniq = xzStringProp(userObj, @selector(uniqueID), "_uniqueID");
    if (!uid.length && !sec.length && !uniq.length) return;

    BOOL learnedNew = NO;
    os_unfair_lock_lock(&gRegionLock);
    if (!gUserRegionMap) gUserRegionMap = [NSMutableDictionary dictionaryWithCapacity:256];
    if (gUserRegionMap.count > 4000) [gUserRegionMap removeAllObjects];
    if (uid.length && ![gUserRegionMap[uid] isEqualToString:code]) {
        gUserRegionMap[uid] = code;
        learnedNew = YES;
    }
    if (sec.length) gUserRegionMap[sec] = code;
    if (uniq.length) gUserRegionMap[uniq] = code;
    os_unfair_lock_unlock(&gRegionLock);

    if (learnedNew && notifyIfNew) {
        if ([NSThread isMainThread]) {
            [NSNotificationCenter.defaultCenter postNotificationName:kXZRegionLearnedNotification object:uid];
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:kXZRegionLearnedNotification object:uid];
            });
        }
    }
}

static NSString *xzLookupCachedRegionForKey(NSString *key) {
    if (!key.length) return nil;
    NSString *found = nil;
    os_unfair_lock_lock(&gRegionLock);
    if (gUserRegionMap) found = gUserRegionMap[key];
    os_unfair_lock_unlock(&gRegionLock);
    return found;
}

static NSString *xzExtractRegionFromUser(id userObj) {
    if (!userObj) return nil;
    NSString *direct = xzNormalizeISO2Region(xzStringProp(userObj, @selector(accountRegion), "_accountRegion"))
        ?: xzNormalizeISO2Region(xzStringProp(userObj, @selector(region), "_region"))
        ?: xzNormalizeISO2Region(xzStringProp(userObj, @selector(passport_region), NULL))
        ?: xzNormalizeISO2Region(xzStringProp(userObj, @selector(countryCode), "_countryCode"));
    if (direct) {
        xzRecordUserRegion(userObj, direct, NO);
        return direct;
    }
    NSString *uid = xzStringProp(userObj, @selector(userID), "_userID");
    if (uid.length) {
        NSString *cached = xzLookupCachedRegionForKey(uid);
        if (cached) return cached;
    }
    NSString *sec = xzStringProp(userObj, @selector(secUserID), "_secUserID");
    if (sec.length) {
        NSString *cached = xzLookupCachedRegionForKey(sec);
        if (cached) return cached;
    }
    NSString *uniq = xzStringProp(userObj, @selector(uniqueID), "_uniqueID");
    if (uniq.length) {
        NSString *cached = xzLookupCachedRegionForKey(uniq);
        if (cached) return cached;
    }
    return nil;
}

static NSString *xzExtractRegionFromAweme(id awemeObj, BOOL notifyIfNew) {
    if (!awemeObj) return nil;
    id author = [awemeObj respondsToSelector:@selector(author)] ? [awemeObj author] : xzFastObjIvar(awemeObj, "_author");
    NSString *code = xzNormalizeISO2Region(xzStringProp(awemeObj, @selector(region), "_region"));
    if (code) {
        if (author) xzRecordUserRegion(author, code, notifyIfNew);
        return code;
    }
    return xzExtractRegionFromUser(author);
}

static void xzApplyFlagToLabel(UILabel *label, NSString *flag, BOOL prepend) {
    if (![label isKindOfClass:UILabel.class] || !flag.length) return;
    NSAttributedString *attr = label.attributedText;
    NSString *plain = label.text ?: attr.string;
    if (!plain.length || xzTextHasFlagEmoji(plain)) return;

    if (attr.length > 0) {
        NSDictionary *attrs = [attr attributesAtIndex:(prepend ? 0 : attr.length - 1) effectiveRange:NULL];
        NSMutableAttributedString *mut = [attr mutableCopy];
        NSString *piece = prepend
            ? [NSString stringWithFormat:@"%@ \u00B7 ", flag]
            : [NSString stringWithFormat:@" \u00B7 %@", flag];
        NSAttributedString *flagAttr = [[NSAttributedString alloc] initWithString:piece attributes:attrs];
        if (prepend) [mut insertAttributedString:flagAttr atIndex:0];
        else [mut appendAttributedString:flagAttr];
        label.attributedText = mut;
    } else {
        label.text = prepend
            ? [NSString stringWithFormat:@"%@ \u00B7 %@", flag, plain]
            : [NSString stringWithFormat:@"%@ \u00B7 %@", plain, flag];
    }
}

// ============================================================================
// 1. Learn Author Regions Automatically from Feed & Profile Post Models
// ============================================================================
%group XZAwemeRegionLearn
%hook AWEAwemeModel
- (void)setRegion:(NSString *)region {
    %orig(region);
    NSString *code = xzNormalizeISO2Region(region);
    if (code) {
        id author = xzFastObjIvar(self, "_author");
        if (author) xzRecordUserRegion(author, code, YES);
    }
}
- (void)setAuthor:(id)author {
    %orig(author);
    if (author) {
        NSString *code = xzNormalizeISO2Region(xzFastObjIvar(self, "_region"));
        if (code) xzRecordUserRegion(author, code, YES);
    }
}
%end
%end

// ============================================================================
// 2. Feed Video Author Username Flag (`🇺🇸 Username`)
// ============================================================================
static const void *kXZFeedModelKey = &kXZFeedModelKey;

static void xzUpdateFeedAuthorFlag(id authorElem) {
    if (!authorElem || !XZPref(XZKeyCountryFlag)) return;
    id model = objc_getAssociatedObject(authorElem, kXZFeedModelKey);
    NSString *code = xzExtractRegionFromAweme(model, NO);
    NSString *flag = xzFlagEmojiForISO2(code);
    if (!flag.length) return;

    UIView *authorBtn = xzFastObjIvar(authorElem, "_authorButton");
    if (![authorBtn isKindOfClass:UIView.class]) return;
    id userNameLabel = xzFastObjIvar(authorBtn, "_authorLabel");
    UILabel *innerLabel = nil;
    if ([userNameLabel isKindOfClass:UILabel.class]) {
        innerLabel = (UILabel *)userNameLabel;
    } else if (userNameLabel && [userNameLabel respondsToSelector:@selector(nameLabel)]) {
        id nl = [userNameLabel nameLabel];
        if ([nl isKindOfClass:UILabel.class]) innerLabel = (UILabel *)nl;
    } else if (userNameLabel) {
        id nl = xzFastObjIvar(userNameLabel, "_nameLabel");
        if ([nl isKindOfClass:UILabel.class]) innerLabel = (UILabel *)nl;
    }
    if (!innerLabel) return;

    NSString *before = innerLabel.text ?: innerLabel.attributedText.string;
    if (!before.length || xzTextHasFlagEmoji(before)) return;

    xzApplyFlagToLabel(innerLabel, flag, YES);
    if ([userNameLabel respondsToSelector:@selector(updateLabelConstraints)]) {
        [userNameLabel updateLabelConstraints];
    }
    [authorBtn invalidateIntrinsicContentSize];
}

%group XZFeedAuthorFlag
%hook AWEPlayInteractionAuthorElement
- (void)updateWithModel:(id)model {
    objc_setAssociatedObject(self, kXZFeedModelKey, model, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(model);
    xzUpdateFeedAuthorFlag(self);
}
- (void)updateAuthorLabel {
    %orig;
    xzUpdateFeedAuthorFlag(self);
}
%end
%end

// ============================================================================
// 3. Real User Profile Nickname & @Username Flag (`Nickname 🇺🇸`)
// ============================================================================
static NSString *xzResolveProfileComponentFlag(id comp) {
    if (!comp || !XZPref(XZKeyCountryFlag)) return nil;
    id ctx = [comp respondsToSelector:@selector(profileContext)] ? [comp profileContext] : xzFastObjIvar(comp, "_profileContext");
    NSString *code = nil;
    if (ctx) {
        id pageUser = xzFastObjIvar(ctx, "_currentPageUser");
        code = xzExtractRegionFromUser(pageUser);
        if (!code) {
            NSString *ctxUID = xzFastObjIvar(ctx, "_userID");
            if ([ctxUID isKindOfClass:NSString.class] && ctxUID.length > 0) {
                code = xzLookupCachedRegionForKey(ctxUID);
                if (!code) {
                    id enterAweme = xzFastObjIvar(ctx, "_enterFromModel");
                    id enterAuthor = enterAweme ? xzFastObjIvar(enterAweme, "_author") : nil;
                    NSString *enterUID = xzStringProp(enterAuthor, @selector(userID), "_userID");
                    if (!enterUID.length || [enterUID isEqualToString:ctxUID]) {
                        code = xzExtractRegionFromAweme(enterAweme, NO);
                    }
                }
            } else {
                id enterAweme = xzFastObjIvar(ctx, "_enterFromModel");
                code = xzExtractRegionFromAweme(enterAweme, NO);
            }
        }
    }
    if (!code) {
        id common = xzFastObjIvar(comp, "_common");
        id profInfo = common ? xzFastObjIvar(common, "_userProfileInfo") : nil;
        if (profInfo) {
            code = xzExtractRegionFromUser(profInfo);
        }
    }
    return xzFlagEmojiForISO2(code);
}

static id xzAppendFlagToTextValue(id textVal, NSString *flag) {
    if (!textVal || !flag.length) return textVal;
    if ([textVal isKindOfClass:NSString.class]) {
        NSString *s = (NSString *)textVal;
        if (!s.length || xzTextHasFlagEmoji(s)) return s;
        return [NSString stringWithFormat:@"%@ \u00B7 %@", s, flag];
    }
    if ([textVal isKindOfClass:NSAttributedString.class]) {
        NSAttributedString *as = (NSAttributedString *)textVal;
        if (!as.length || xzTextHasFlagEmoji(as.string)) return as;
        NSDictionary *attrs = [as attributesAtIndex:(as.length - 1) effectiveRange:NULL];
        NSMutableAttributedString *mut = [as mutableCopy];
        [mut appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" \u00B7 %@", flag] attributes:attrs]];
        return mut;
    }
    return textVal;
}

static void xzEnsureProfileRegionObserver(id comp) {
    if (!comp || objc_getAssociatedObject(comp, kXZProfileObserverInstalledKey)) return;
    __weak id weakComp = comp;
    id token = [NSNotificationCenter.defaultCenter addObserverForName:kXZRegionLearnedNotification
                                                               object:nil
                                                                queue:NSOperationQueue.mainQueue
                                                           usingBlock:^(NSNotification *note) {
        id strongComp = weakComp;
        if (!strongComp || !XZPref(XZKeyCountryFlag)) return;
        id ctx = [strongComp respondsToSelector:@selector(profileContext)] ? [strongComp profileContext] : xzFastObjIvar(strongComp, "_profileContext");
        NSString *ctxUID = ctx ? xzFastObjIvar(ctx, "_userID") : nil;
        if (![ctxUID isKindOfClass:NSString.class]) {
            id pageUser = ctx ? xzFastObjIvar(ctx, "_currentPageUser") : nil;
            ctxUID = xzStringProp(pageUser, @selector(userID), "_userID");
        }
        NSString *learnedUID = [note.object isKindOfClass:NSString.class] ? (NSString *)note.object : nil;
        if (!ctxUID.length || !learnedUID.length || [ctxUID isEqualToString:learnedUID]) {
            if ([strongComp respondsToSelector:@selector(updateUI)]) {
                [strongComp updateUI];
            }
        }
    }];
    objc_setAssociatedObject(comp, kXZProfileObserverInstalledKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void xzRemoveProfileRegionObserver(id comp) {
    id token = objc_getAssociatedObject(comp, kXZProfileObserverInstalledKey);
    if (token) {
        [NSNotificationCenter.defaultCenter removeObserver:token];
        objc_setAssociatedObject(comp, kXZProfileObserverInstalledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%group XZProfileExtAccountNickFlag
%hook TTKProfileExternalInfoAccountNickNameComponent
- (void)componentMount {
    %orig;
    xzEnsureProfileRegionObserver(self);
}
- (void)dealloc {
    xzRemoveProfileRegionObserver(self);
    %orig;
}
- (id)p_displayNicknameText {
    id orig = %orig;
    NSString *flag = xzResolveProfileComponentFlag(self);
    return flag.length ? xzAppendFlagToTextValue(orig, flag) : orig;
}
- (id)p_getNickname {
    id orig = %orig;
    NSString *flag = xzResolveProfileComponentFlag(self);
    return flag.length ? xzAppendFlagToTextValue(orig, flag) : orig;
}
- (void)updateUI {
    %orig;
    NSString *flag = xzResolveProfileComponentFlag(self);
    if (flag.length) {
        id lbl = xzFastObjIvar(self, "_otherPageNameLabel");
        if ([lbl isKindOfClass:UILabel.class]) {
            xzApplyFlagToLabel((UILabel *)lbl, flag, NO);
        }
    }
}
%end
%end

%group XZProfileNickFlag
%hook TTKProfileNickNameComponent
- (void)componentMount {
    %orig;
    xzEnsureProfileRegionObserver(self);
}
- (void)dealloc {
    xzRemoveProfileRegionObserver(self);
    %orig;
}
- (id)p_getNickname {
    id orig = %orig;
    NSString *flag = xzResolveProfileComponentFlag(self);
    return flag.length ? xzAppendFlagToTextValue(orig, flag) : orig;
}
%end
%end

%group XZProfileUserNameFlag
%hook TTKProfileExternalInfoUserNameComponent
- (void)componentMount {
    %orig;
    xzEnsureProfileRegionObserver(self);
}
- (void)dealloc {
    xzRemoveProfileRegionObserver(self);
    %orig;
}
- (void)updateUI {
    %orig;
    NSString *flag = xzResolveProfileComponentFlag(self);
    if (!flag.length) return;
    id unLabel = xzFastObjIvar(self, "_userNameLabel");
    UILabel *inner = nil;
    if ([unLabel isKindOfClass:UILabel.class]) inner = (UILabel *)unLabel;
    else if (unLabel && [unLabel respondsToSelector:@selector(nameLabel)]) {
        id nl = [unLabel nameLabel];
        if ([nl isKindOfClass:UILabel.class]) inner = (UILabel *)nl;
    } else if (unLabel) {
        id nl = xzFastObjIvar(unLabel, "_nameLabel");
        if ([nl isKindOfClass:UILabel.class]) inner = (UILabel *)nl;
    }
    if (inner) {
        xzApplyFlagToLabel(inner, flag, NO);
        if ([unLabel respondsToSelector:@selector(updateLabelConstraints)]) {
            [unLabel updateLabelConstraints];
        }
    }
}
%end
%end

%ctor {
    int count = 0;
    if (NSClassFromString(@"AWEAwemeModel")) { %init(XZAwemeRegionLearn); count++; }
    if (NSClassFromString(@"AWEPlayInteractionAuthorElement")) { %init(XZFeedAuthorFlag); count++; }
    if (NSClassFromString(@"TTKProfileExternalInfoAccountNickNameComponent")) { %init(XZProfileExtAccountNickFlag); count++; }
    if (NSClassFromString(@"TTKProfileNickNameComponent")) { %init(XZProfileNickFlag); count++; }
    if (NSClassFromString(@"TTKProfileExternalInfoUserNameComponent")) { %init(XZProfileUserNameFlag); count++; }
    XZLog(@"country flag hooks installed: %d (enabled=%d)", count, XZPref(XZKeyCountryFlag));
}
