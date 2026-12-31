#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZTabBarGlassKey = &kXZTabBarGlassKey;
static const void *kXZTabBarSizeKey = &kXZTabBarSizeKey;

static BOOL xzIsTabButton(UIView *view) {
    if (!view) return NO;
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"TabBarButton"]
        || [name containsString:@"TabBarPlus"]
        || [name isEqualToString:@"AWETabBarPlusButton"];
}

static BOOL xzIsGlassOrChromeClass(NSString *name) {
    return [name containsString:@"TabBarBackground"]
        || [name containsString:@"TabBarBlur"]
        || [name containsString:@"TabBarGradient"]
        || [name containsString:@"LiquidGlass"]
        || [name containsString:@"_UIBarBackground"]
        || [name containsString:@"_UITabBarPlatter"];
}

static void xzHideChromeRecursive(UIView *node, UIView *bar, UIView *glass) {
    if (!node || node == glass) return;
    for (UIView *sub in node.subviews) {
        if (sub == glass) continue;
        if (xzIsTabButton(sub)) continue;

        NSString *name = NSStringFromClass(sub.class);
        if ([name hasPrefix:@"XZ"]) continue;

        BOOL isBlurOrGlass = [sub isKindOfClass:UIVisualEffectView.class]
            || xzIsGlassOrChromeClass(name);
        BOOL isHairline = sub.bounds.size.height > 0 && sub.bounds.size.height <= 1.5
            && sub.bounds.size.width >= bar.bounds.size.width * 0.5;

        if (isBlurOrGlass || isHairline) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) {
                ((UIVisualEffectView *)sub).effect = nil;
            }
            sub.hidden = YES;
            sub.alpha = 0;
            continue;
        }

        // Clear opaque plate backgrounds on wide wrapper views without hiding their buttons.
        if (sub.bounds.size.width >= bar.bounds.size.width * 0.65
            && sub.bounds.size.height >= 28.0
            && ![sub isKindOfClass:UIControl.class]
            && ![sub isKindOfClass:UILabel.class]
            && ![sub isKindOfClass:UIImageView.class]) {
            sub.backgroundColor = UIColor.clearColor;
            sub.opaque = NO;
            sub.layer.backgroundColor = UIColor.clearColor.CGColor;
        }

        xzHideChromeRecursive(sub, bar, glass);
    }
}

static void xzHideSiblingGlass(UIView *bar, UIView *glass) {
    UIView *parent = bar.superview;
    if (!parent) return;
    CGRect barFrame = bar.frame;
    for (UIView *sibling in parent.subviews) {
        if (sibling == bar || sibling == glass) continue;
        NSString *name = NSStringFromClass(sibling.class);
        if ([name hasPrefix:@"XZ"]) continue;
        BOOL glassLike = [sibling isKindOfClass:UIVisualEffectView.class]
            || xzIsGlassOrChromeClass(name);
        if (!glassLike) continue;
        if (sibling.frame.size.width < barFrame.size.width * 0.6) continue;
        if (!CGRectIntersectsRect(CGRectInset(barFrame, -10.0, -24.0), sibling.frame)) continue;
        if ([sibling isKindOfClass:UIVisualEffectView.class]) {
            ((UIVisualEffectView *)sibling).effect = nil;
        }
        sibling.hidden = YES;
        sibling.alpha = 0;
    }
}

// Recursively find tab bar buttons (they may sit inside nested stack/container views)
// and shift each button exactly once — never recursing into the button itself.
static void xzShiftTabButtons(UIView *node, UIView *glass, CGFloat drop) {
    if (!node || node == glass) return;
    CGAffineTransform target = drop > 0.5
        ? CGAffineTransformMakeTranslation(0, drop)
        : CGAffineTransformIdentity;
    for (UIView *sub in node.subviews) {
        if (sub == glass) continue;
        if (xzIsTabButton(sub)) {
            if (!CGAffineTransformEqualToTransform(sub.transform, target)) {
                sub.transform = target;
            }
            continue;
        }
        xzShiftTabButtons(sub, glass, drop);
    }
}

static void xzUpdateTabBarGlass(UIView *bar) {
    if (!bar || !bar.window || bar.hidden || bar.alpha < 0.05) return;

    UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass) glass.hidden = YES;
        xzShiftTabButtons(bar, glass, 0.0);
        return;
    }

    CGSize size = bar.bounds.size;
    if (size.width < 180 || size.height < 40) return;

    bar.clipsToBounds = NO;
    bar.backgroundColor = UIColor.clearColor;
    bar.opaque = NO;
    bar.layer.backgroundColor = UIColor.clearColor.CGColor;

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        objc_setAssociatedObject(bar, kXZTabBarGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    xzHideChromeRecursive(bar, bar, glass);
    xzHideSiblingGlass(bar, glass);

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

    xzShiftTabButtons(bar, glass, drop);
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
