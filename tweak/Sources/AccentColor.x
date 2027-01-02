#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "XZPrefs.h"
#import "XZGlass.h"
#import "XZLog.h"

// Global App Accent Color Engine:
//   When `XZKeyAccentEnabled` is ON, replaces TikTok's signature pink-red (#FE2C55) accent
//   across buttons, labels, switches, sliders, tintColor, backgroundColor, borders, and layers
//   with the user-selected color from XZAccentColor().
//   Fast-path O(1): XZIsTikTokBrandRed() returns NO immediately when disabled or for neutral colors.

static UIColor *xzReplaceIfBrandRed(UIColor *color) {
    if (!color) return nil;
    CGFloat alpha = 1.0;
    if (XZIsTikTokBrandRed(color, &alpha)) {
        return [XZAccentColor() colorWithAlphaComponent:alpha];
    }
    return color;
}

static void xzRecolorExistingViewTree(UIView *view, NSInteger depth) {
    if (!view || depth > 8 || XZIsOwnView(view)) return;
    if (view.backgroundColor) {
        UIColor *rep = xzReplaceIfBrandRed(view.backgroundColor);
        if (rep != view.backgroundColor) view.backgroundColor = rep;
    }
    if (view.tintColor) {
        UIColor *rep = xzReplaceIfBrandRed(view.tintColor);
        if (rep != view.tintColor) view.tintColor = rep;
    }
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)view;
        if (lbl.textColor) {
            UIColor *rep = xzReplaceIfBrandRed(lbl.textColor);
            if (rep != lbl.textColor) lbl.textColor = rep;
        }
    } else if ([view isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)view;
        UIColor *tc = [btn titleColorForState:UIControlStateNormal];
        if (tc) {
            UIColor *rep = xzReplaceIfBrandRed(tc);
            if (rep != tc) [btn setTitleColor:rep forState:UIControlStateNormal];
        }
    } else if ([view isKindOfClass:UISwitch.class]) {
        UISwitch *sw = (UISwitch *)view;
        if (sw.onTintColor) {
            UIColor *rep = xzReplaceIfBrandRed(sw.onTintColor);
            if (rep != sw.onTintColor) sw.onTintColor = rep;
        }
    } else if ([view isKindOfClass:UISlider.class]) {
        UISlider *sl = (UISlider *)view;
        if (sl.minimumTrackTintColor) {
            UIColor *rep = xzReplaceIfBrandRed(sl.minimumTrackTintColor);
            if (rep != sl.minimumTrackTintColor) sl.minimumTrackTintColor = rep;
        }
    }
    for (UIView *sub in view.subviews) {
        xzRecolorExistingViewTree(sub, depth + 1);
    }
}

%group XZAccentColorHooks

%hook UIView
- (void)setBackgroundColor:(UIColor *)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *rep = xzReplaceIfBrandRed(color);
        if (rep != color && !XZIsOwnView(self)) {
            %orig(rep);
            return;
        }
    }
    %orig(color);
}
- (void)setTintColor:(UIColor *)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *rep = xzReplaceIfBrandRed(color);
        if (rep != color && !XZIsOwnView(self)) {
            %orig(rep);
            return;
        }
    }
    %orig(color);
}
%end

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *rep = xzReplaceIfBrandRed(color);
        if (rep != color && !XZIsOwnView(self)) {
            %orig(rep);
            return;
        }
    }
    %orig(color);
}
%end

%hook UIButton
- (void)setTitleColor:(UIColor *)color forState:(UIControlState)state {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *rep = xzReplaceIfBrandRed(color);
        if (rep != color && !XZIsOwnView(self)) {
            %orig(rep, state);
            return;
        }
    }
    %orig(color, state);
}
%end

%hook UISwitch
- (void)setOnTintColor:(UIColor *)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *rep = xzReplaceIfBrandRed(color);
        if (rep != color && !XZIsOwnView(self)) {
            %orig(rep);
            return;
        }
    }
    %orig(color);
}
%end

%hook UISlider
- (void)setMinimumTrackTintColor:(UIColor *)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *rep = xzReplaceIfBrandRed(color);
        if (rep != color && !XZIsOwnView(self)) {
            %orig(rep);
            return;
        }
    }
    %orig(color);
}
%end

%hook CAShapeLayer
- (void)setFillColor:(CGColorRef)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *uc = [UIColor colorWithCGColor:color];
        UIColor *rep = xzReplaceIfBrandRed(uc);
        if (rep != uc) {
            %orig(rep.CGColor);
            return;
        }
    }
    %orig(color);
}
- (void)setStrokeColor:(CGColorRef)color {
    if (color && XZPref(XZKeyAccentEnabled)) {
        UIColor *uc = [UIColor colorWithCGColor:color];
        UIColor *rep = xzReplaceIfBrandRed(uc);
        if (rep != uc) {
            %orig(rep.CGColor);
            return;
        }
    }
    %orig(color);
}
%end

%end

%ctor {
    %init(XZAccentColorHooks);
    [NSNotificationCenter.defaultCenter addObserverForName:XZAccentColorDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        if (!XZPref(XZKeyAccentEnabled)) return;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
            if (![sc isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                xzRecolorExistingViewTree(w, 0);
            }
        }
    }];
    XZLog(@"accent color engine installed (enabled=%d hex=%@)", XZPref(XZKeyAccentEnabled), XZStringPref(XZKeyAccentColorHex));
}
