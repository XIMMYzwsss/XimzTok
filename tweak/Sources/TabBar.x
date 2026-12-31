#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZTabBarGlassKey = &kXZTabBarGlassKey;
static const void *kXZTabBarSizeKey = &kXZTabBarSizeKey;

static BOOL xzIsTabButton(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"TabBarButton"]
        || [name containsString:@"TabBarPlus"]
        || [name isEqualToString:@"AWETabBarPlusButton"];
}

static BOOL xzIsTabBarChrome(UIView *view, UIView *bar) {
    if (!view || view == bar || xzIsTabButton(view)) return NO;
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"TabBarBackground"]
        || [name containsString:@"TabBarBlur"]
        || [name containsString:@"TabBarGradient"]) {
        return YES;
    }
    if (view.bounds.size.height > 0 && view.bounds.size.height <= 1.5
        && view.bounds.size.width >= bar.bounds.size.width * 0.5) {
        return YES;
    }
    return NO;
}

static void xzUpdateTabBarGlass(UIView *bar) {
    if (!bar || !bar.window || bar.hidden || bar.alpha < 0.05) return;

    UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass) glass.hidden = YES;
        for (UIView *sub in bar.subviews) {
            if (xzIsTabButton(sub)) sub.transform = CGAffineTransformIdentity;
        }
        return;
    }

    CGSize size = bar.bounds.size;
    if (size.width < 180 || size.height < 40) return;

    bar.clipsToBounds = NO;
    bar.backgroundColor = UIColor.clearColor;
    bar.opaque = NO;

    for (UIView *sub in bar.subviews) {
        if (sub == glass) continue;
        if (xzIsTabBarChrome(sub, bar)) {
            sub.hidden = YES;
            sub.alpha = 0;
        }
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        objc_setAssociatedObject(bar, kXZTabBarGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (glass.superview != bar) {
        [bar insertSubview:glass atIndex:0];
    } else if (bar.subviews.firstObject != glass) {
        [bar sendSubviewToBack:glass];
    }

    // Lower the capsule and tab buttons smoothly toward the home indicator without clipping.
    CGFloat bottomInset = bar.safeAreaInsets.bottom;
    CGFloat contentHeight = MAX(48.0, size.height - bottomInset);
    CGFloat capsuleHeight = 52.0;
    CGFloat horizontalMargin = 14.0;
    CGFloat width = MAX(100.0, size.width - horizontalMargin * 2.0);
    CGFloat baseY = (contentHeight - capsuleHeight) * 0.5;
    CGFloat bottomBreathing = bottomInset >= 20.0 ? 12.0 : 4.0;
    CGFloat maxY = MAX(0.0, size.height - bottomBreathing - capsuleHeight);
    CGFloat targetY = MIN(maxY, MAX(baseY, baseY + (bottomInset >= 20.0 ? 12.0 : 2.0)));
    CGFloat drop = targetY - baseY;

    CGRect target = CGRectMake(horizontalMargin, targetY, width, capsuleHeight);
    NSValue *prev = objc_getAssociatedObject(bar, kXZTabBarSizeKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, target)) {
        glass.frame = target;
        XZShapeGlass(glass, capsuleHeight * 0.5, YES);
        objc_setAssociatedObject(bar, kXZTabBarSizeKey, [NSValue valueWithCGRect:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glass.hidden = NO;

    // Shift only direct tab-button subviews to match the lowered capsule cleanly.
    for (UIView *sub in bar.subviews) {
        if (sub == glass || !xzIsTabButton(sub)) continue;
        sub.transform = drop > 0.5 ? CGAffineTransformMakeTranslation(0, drop) : CGAffineTransformIdentity;
    }
}

%hook UITabBar
- (void)layoutSubviews {
    %orig;
    xzUpdateTabBarGlass(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(XZPref(XZKeyGlass) ? UIColor.clearColor : color);
}
%end

%group XZTTKTabBar
%hook TTKTabBar
- (void)layoutSubviews {
    %orig;
    xzUpdateTabBarGlass((UIView *)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(XZPref(XZKeyGlass) ? UIColor.clearColor : color);
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"TTKTabBar")) {
        %init(XZTTKTabBar);
    } else {
        XZLog(@"TTKTabBar not found; using UITabBar hook only");
    }
}
