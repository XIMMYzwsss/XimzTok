#import <UIKit/UIKit.h>
#import "XZPrefs.h"
#import "XZGlass.h"

// Only recolor opaque, nearly-neutral dark grey/navy surfaces (#050505..#363636).
// Gradients, overlays, glass, brand colors, and translucent scrims stay untouched.
static BOOL xzIsDarkSurface(UIColor *color) {
    if (!color || !XZPref(XZKeyOLED)) return NO;
    CGColorRef cg = color.CGColor;
    if (!cg || CGColorGetAlpha(cg) < 0.90) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat white = 0;
        if (![color getWhite:&white alpha:&a]) return NO;
        r = g = b = white;
    }
    CGFloat hi = MAX(r, MAX(g, b));
    CGFloat lo = MIN(r, MIN(g, b));
    if (hi <= 0.015 || hi > 0.21) return NO;
    return (hi - lo) <= 0.075;
}

%hook UIView
- (void)setBackgroundColor:(UIColor *)color {
    if (color && !XZIsOwnView(self) && xzIsDarkSurface(color)) {
        %orig(UIColor.blackColor);
        return;
    }
    %orig;
}
%end

%hook UITableView
- (void)setBackgroundColor:(UIColor *)color {
    if (color && !XZIsOwnView(self) && xzIsDarkSurface(color)) {
        %orig(UIColor.blackColor);
        return;
    }
    %orig;
}
%end

%hook UICollectionView
- (void)setBackgroundColor:(UIColor *)color {
    if (color && !XZIsOwnView(self) && xzIsDarkSurface(color)) {
        %orig(UIColor.blackColor);
        return;
    }
    %orig;
}
%end

%hook UITableViewCell
- (void)setBackgroundColor:(UIColor *)color {
    if (color && !XZIsOwnView(self) && xzIsDarkSurface(color)) {
        %orig(UIColor.blackColor);
        return;
    }
    %orig;
}
%end

%hook UICollectionViewCell
- (void)setBackgroundColor:(UIColor *)color {
    if (color && !XZIsOwnView(self) && xzIsDarkSurface(color)) {
        %orig(UIColor.blackColor);
        return;
    }
    %orig;
}
%end

%ctor {
    %init;
}
