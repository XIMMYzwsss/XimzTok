#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import "XZLog.h"
#import "XZPrefs.h"

// TikTok dark mode uses dark greys and navy plates such as #161823 and #121212.
// Dark surfaces become OLED black. Brand red, cyan, and light text stay as they are.
static BOOL isDarkPlate(CGColorRef color) {
    if (!XZPref(XZKeyOLED)) return NO;
    if (!color || CFGetTypeID(color) != CGColorGetTypeID()) return NO;
    if (CGColorGetAlpha(color) < 0.85) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    CGFloat r, g, b;
    if (n == 2) {
        r = g = b = c[0];
    } else if (n >= 3) {
        r = c[0];
        g = c[1];
        b = c[2];
    } else {
        return NO;
    }
    CGFloat brightest = MAX(r, MAX(g, b));
    CGFloat darkest = MIN(r, MIN(g, b));
    if (brightest <= 0.01 || brightest > 0.22) return NO;
    return (brightest - darkest) <= 0.08;
}

static CGColorRef copyBlack(CGColorRef color) {
    return CGColorCreateGenericGray(0, CGColorGetAlpha(color));
}

static UIColor *blackLike(UIColor *color) {
    return [UIColor colorWithWhite:0 alpha:CGColorGetAlpha(color.CGColor)];
}

static void paintBlack(UIView *view) {
    if (!view || !XZPref(XZKeyOLED)) return;
    if (view.backgroundColor && isDarkPlate(view.backgroundColor.CGColor)) {
        view.backgroundColor = UIColor.blackColor;
    }
    view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (!isDarkPlate(color)) {
        %orig;
        return;
    }
    CGColorRef black = copyBlack(color);
    %orig(black);
    CGColorRelease(black);
}
%end

%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    if (!colors.count) {
        %orig;
        return;
    }
    NSMutableArray *mapped = [[NSMutableArray alloc] initWithCapacity:colors.count];
    BOOL changed = NO;
    for (id entry in colors) {
        CGColorRef color = (__bridge CGColorRef)entry;
        if (!isDarkPlate(color)) {
            [mapped addObject:entry];
            continue;
        }
        CGColorRef black = copyBlack(color);
        [mapped addObject:(__bridge id)black];
        CGColorRelease(black);
        changed = YES;
    }
    %orig(changed ? mapped : colors);
}
%end

%hook UIView
- (void)setBackgroundColor:(UIColor *)color {
    if (color && isDarkPlate(color.CGColor)) color = blackLike(color);
    %orig(color);
}
%end

%hook UIWindow
- (void)setBackgroundColor:(UIColor *)color {
    %orig(color && isDarkPlate(color.CGColor) ? blackLike(color) : color);
    if (XZPref(XZKeyOLED)) self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}
- (void)makeKeyAndVisible {
    %orig;
    if (!XZPref(XZKeyOLED)) return;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.backgroundColor = UIColor.blackColor;
}
%end

%hook UIViewController
- (void)viewDidLoad {
    %orig;
    paintBlack(self.view);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    paintBlack(self.view);
}
%end

%hook UITableView
- (void)setBackgroundColor:(UIColor *)color {
    if (!XZPref(XZKeyOLED)) { %orig; return; }
    %orig(color && isDarkPlate(color.CGColor) ? blackLike(color) : (color ?: UIColor.blackColor));
}
- (void)didMoveToWindow {
    %orig;
    if (!XZPref(XZKeyOLED)) return;
    if (!self.backgroundColor || isDarkPlate(self.backgroundColor.CGColor)) self.backgroundColor = UIColor.blackColor;
}
%end

%hook UICollectionView
- (void)setBackgroundColor:(UIColor *)color {
    if (!XZPref(XZKeyOLED)) { %orig; return; }
    %orig(color && isDarkPlate(color.CGColor) ? blackLike(color) : (color ?: UIColor.blackColor));
}
- (void)didMoveToWindow {
    %orig;
    if (!XZPref(XZKeyOLED)) return;
    if (!self.backgroundColor || isDarkPlate(self.backgroundColor.CGColor)) self.backgroundColor = UIColor.blackColor;
}
%end

%hook UITableViewCell
- (void)setBackgroundColor:(UIColor *)color {
    %orig(color && isDarkPlate(color.CGColor) ? blackLike(color) : color);
}
- (void)didMoveToWindow {
    %orig;
    paintBlack(self);
    paintBlack(self.contentView);
}
%end

%hook UICollectionViewCell
- (void)setBackgroundColor:(UIColor *)color {
    %orig(color && isDarkPlate(color.CGColor) ? blackLike(color) : color);
}
- (void)didMoveToWindow {
    %orig;
    paintBlack(self);
    paintBlack(self.contentView);
}
%end

%ctor {
    %init;
    XZLog(@"OLED black is on");
}
