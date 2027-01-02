#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "XZPrefs.h"
#import "XZLog.h"

// Custom Font Engine for TikTok 48.3.0:
//   - Registers user-picked .ttf / .otf / .ttc from Application Support/XimzTok/Fonts via CoreText.
//   - Caches sized UIFont instances in an NSCache (0.5pt resolution) with a thread-local re-entrancy
//     guard for near-zero runtime CPU cost.
//   - Protects SF Symbols, Emoji, LaTeX math (jlm_*), and TikTok icon fonts (icomoon, iconfont, qaqaqa)
//     while replacing TikTokSans, TikTokText, TikTokDisplay, and system UI text fonts cleanly.

static NSString *gActiveCustomFontName;
static NSCache<NSNumber *, UIFont *> *gFontSizeCache;
static _Thread_local BOOL gInCustomFontLookup;

static BOOL xzIsIconOrSymbolFontName(NSString *rawName) {
    if (!rawName.length) return NO;
    NSString *lower = rawName.lowercaseString;
    return [lower containsString:@"icon"]
        || [lower containsString:@"icomoon"]
        || [lower containsString:@"symbol"]
        || [lower containsString:@"emoji"]
        || [lower containsString:@"glyph"]
        || [lower containsString:@"awesome"]
        || [lower containsString:@"qaqaqa"]
        || [lower hasPrefix:@"jlm_"];
}

static BOOL xzShouldReplaceFont(UIFont *font) {
    if (!font || !gActiveCustomFontName.length) return NO;
    NSString *fn = font.fontName;
    if ([fn isEqualToString:gActiveCustomFontName]) return NO;
    if (xzIsIconOrSymbolFontName(fn) || xzIsIconOrSymbolFontName(font.familyName)) return NO;
    return YES;
}

static UIFont *xzCustomFontOfSize(CGFloat size) {
    if (!gActiveCustomFontName.length || size <= 0.5) return nil;
    if (gInCustomFontLookup) return nil;
    NSInteger keyInt = (NSInteger)llround(size * 2.0);
    NSNumber *cacheKey = @(keyInt);
    UIFont *cached = [gFontSizeCache objectForKey:cacheKey];
    if (cached) return cached;

    gInCustomFontLookup = YES;
    UIFont *created = [UIFont fontWithName:gActiveCustomFontName size:((CGFloat)keyInt * 0.5)];
    gInCustomFontLookup = NO;
    if (created) {
        [gFontSizeCache setObject:created forKey:cacheKey];
    }
    return created;
}

%group XZCustomFontHooks

%hook UIFont
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize {
    UIFont *orig = %orig(fontSize);
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(fontSize) ?: orig;
}
+ (UIFont *)boldSystemFontOfSize:(CGFloat)fontSize {
    UIFont *orig = %orig(fontSize);
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(fontSize) ?: orig;
}
+ (UIFont *)italicSystemFontOfSize:(CGFloat)fontSize {
    UIFont *orig = %orig(fontSize);
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(fontSize) ?: orig;
}
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight {
    UIFont *orig = %orig(fontSize, weight);
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(fontSize) ?: orig;
}
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight width:(UIFontWidth)width {
    UIFont *orig = %orig(fontSize, weight, width);
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(fontSize) ?: orig;
}
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight {
    UIFont *orig = %orig(fontSize, weight);
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(fontSize) ?: orig;
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style {
    UIFont *orig = %orig(style);
    if (gInCustomFontLookup || !orig || !XZPref(XZKeyCustomFont)) return orig;
    return xzCustomFontOfSize(orig.pointSize) ?: orig;
}
+ (UIFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize {
    if (gInCustomFontLookup || !XZPref(XZKeyCustomFont) || [fontName isEqualToString:gActiveCustomFontName]) {
        return %orig(fontName, fontSize);
    }
    if (xzIsIconOrSymbolFontName(fontName)) {
        return %orig(fontName, fontSize);
    }
    UIFont *custom = xzCustomFontOfSize(fontSize);
    return custom ?: %orig(fontName, fontSize);
}
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)pointSize {
    UIFont *orig = %orig(descriptor, pointSize);
    if (gInCustomFontLookup || !orig || !XZPref(XZKeyCustomFont) || !xzShouldReplaceFont(orig)) {
        return orig;
    }
    CGFloat targetSize = pointSize > 0.5 ? pointSize : orig.pointSize;
    return xzCustomFontOfSize(targetSize) ?: orig;
}
%end

%hook UILabel
- (void)setFont:(UIFont *)font {
    if (!gInCustomFontLookup && XZPref(XZKeyCustomFont) && xzShouldReplaceFont(font)) {
        UIFont *custom = xzCustomFontOfSize(font.pointSize);
        if (custom) font = custom;
    }
    %orig(font);
}
- (void)setAttributedText:(NSAttributedString *)attributedText {
    if (!gInCustomFontLookup && XZPref(XZKeyCustomFont) && attributedText.length > 0) {
        __block NSMutableAttributedString *mut = nil;
        [attributedText enumerateAttribute:NSFontAttributeName
                                   inRange:NSMakeRange(0, attributedText.length)
                                   options:0
                                usingBlock:^(id value, NSRange range, BOOL *stop) {
            if ([value isKindOfClass:UIFont.class] && xzShouldReplaceFont((UIFont *)value)) {
                UIFont *custom = xzCustomFontOfSize(((UIFont *)value).pointSize);
                if (custom) {
                    if (!mut) mut = [attributedText mutableCopy];
                    [mut addAttribute:NSFontAttributeName value:custom range:range];
                }
            }
        }];
        if (mut) {
            %orig(mut);
            return;
        }
    }
    %orig(attributedText);
}
%end

%hook UITextView
- (void)setFont:(UIFont *)font {
    if (!gInCustomFontLookup && XZPref(XZKeyCustomFont) && xzShouldReplaceFont(font)) {
        UIFont *custom = xzCustomFontOfSize(font.pointSize);
        if (custom) font = custom;
    }
    %orig(font);
}
%end

%hook UITextField
- (void)setFont:(UIFont *)font {
    if (!gInCustomFontLookup && XZPref(XZKeyCustomFont) && xzShouldReplaceFont(font)) {
        UIFont *custom = xzCustomFontOfSize(font.pointSize);
        if (custom) font = custom;
    }
    %orig(font);
}
%end

%end

%ctor {
    if (!XZPref(XZKeyCustomFont)) return;
    NSString *file = XZStringPref(XZKeyCustomFontFile);
    if (!file.length) return;

    NSString *fullPath = [XZFontsDirectory() stringByAppendingPathComponent:file];
    if (![NSFileManager.defaultManager fileExistsAtPath:fullPath]) {
        XZWarn(@"custom font file missing at %@", fullPath);
        return;
    }

    NSURL *fontURL = [NSURL fileURLWithPath:fullPath];
    CFErrorRef cfErr = NULL;
    CTFontManagerRegisterFontsForURL((__bridge CFURLRef)fontURL, kCTFontManagerScopeProcess, &cfErr);
    if (cfErr) {
        CFRelease(cfErr);
    }

    NSString *psName = XZStringPref(XZKeyCustomFontName);
    if (!psName.length) {
        NSArray *descs = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)fontURL));
        for (id descObj in descs) {
            id attr = CFBridgingRelease(CTFontDescriptorCopyAttribute((__bridge CTFontDescriptorRef)descObj, kCTFontNameAttribute));
            if ([attr isKindOfClass:NSString.class] && ((NSString *)attr).length > 0) {
                psName = (NSString *)attr;
                gInCustomFontLookup = YES;
                BOOL ok = ([UIFont fontWithName:psName size:15.0] != nil);
                gInCustomFontLookup = NO;
                if (ok) break;
            }
        }
        if (psName.length > 0) XZSetStringPref(XZKeyCustomFontName, psName);
    }
    if (!psName.length) {
        XZWarn(@"failed to resolve PostScript name for custom font %@", file);
        return;
    }

    gFontSizeCache = [[NSCache alloc] init];
    gFontSizeCache.countLimit = 128;
    gActiveCustomFontName = [psName copy];

    gInCustomFontLookup = YES;
    UIFont *probe = [UIFont fontWithName:gActiveCustomFontName size:15.0];
    gInCustomFontLookup = NO;
    if (!probe) {
        XZWarn(@"UIFont could not instantiate custom font '%@'", gActiveCustomFontName);
        gActiveCustomFontName = nil;
        return;
    }

    %init(XZCustomFontHooks);
    XZLog(@"custom font active: %@ (%@)", gActiveCustomFontName, file);
}
