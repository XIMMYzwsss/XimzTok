#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZTabBarGlassKey = &kXZTabBarGlassKey;
static const void *kXZTabBarSizeKey = &kXZTabBarSizeKey;
static const void *kXZTabBarTargetMidYKey = &kXZTabBarTargetMidYKey;
static BOOL gLoggedRealBar;
static BOOL gUpdatingTabBar;

static BOOL xzIsFakeTabBar(UIView *bar) {
    if (!bar) return NO;
    NSString *name = NSStringFromClass(bar.class);
    return [name isEqualToString:@"TTKFakeTabBar"] || [name hasSuffix:@".TTKFakeTabBar"];
}

static BOOL xzIsRealTabBar(UIView *view) {
    if (!view) return NO;
    NSString *name = NSStringFromClass(view.class);
    return [name isEqualToString:@"TTKTabBar"] || [name hasSuffix:@".TTKTabBar"];
}

static BOOL xzIsTabButtonName(NSString *name) {
    if (!name.length) return NO;
    return [name localizedCaseInsensitiveContainsString:@"tabbarbutton"]
        || [name localizedCaseInsensitiveContainsString:@"tabbarplus"];
}

static BOOL xzIsTabButton(UIView *view, UIView *bar) {
    if (!view || view == bar || view.hidden || view.alpha < 0.05) return NO;
    NSString *name = NSStringFromClass(view.class);
    if ([name hasPrefix:@"XZ"]) return NO;
    if (xzIsTabButtonName(name)) return YES;
    if ([view isKindOfClass:UIControl.class] && bar.bounds.size.width >= 180.0) {
        CGSize s = view.bounds.size;
        if (s.width >= 32.0 && s.width <= bar.bounds.size.width * 0.45
            && s.height >= 28.0 && s.height <= bar.bounds.size.height + 12.0) {
            return YES;
        }
    }
    return NO;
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
        if (sub == glass || xzIsTabButton(sub, bar)) continue;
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

static void xzCollectButtonsFromHierarchy(UIView *node, UIView *bar, UIView *glass, NSMutableArray<UIView *> *out) {
    if (!node || node == glass) return;
    for (UIView *sub in node.subviews) {
        if (sub == glass) continue;
        if (xzIsTabButton(sub, bar)) {
            if (![out containsObject:sub]) [out addObject:sub];
            continue;
        }
        xzCollectButtonsFromHierarchy(sub, bar, glass, out);
    }
}

static NSArray<UIView *> *xzRealTabButtons(UIView *bar, UIView *glass) {
    NSMutableArray<UIView *> *result = [NSMutableArray array];
    SEL buttonsSel = @selector(buttons);
    if ([bar respondsToSelector:buttonsSel]) {
        @try {
            id obj = ((id (*)(id, SEL))objc_msgSend)(bar, buttonsSel);
            if ([obj isKindOfClass:NSArray.class]) {
                for (id item in (NSArray *)obj) {
                    if ([item isKindOfClass:UIView.class]) {
                        UIView *v = (UIView *)item;
                        if (v != glass && ![result containsObject:v]) {
                            [result addObject:v];
                        }
                    }
                }
            }
        } @catch (NSException *ex) {
            XZError(@"TTKTabBar.buttons threw: %@", ex.reason ?: ex.name);
        }
    }
    xzCollectButtonsFromHierarchy(bar, bar, glass, result);
    return result;
}

static UIView *xzOwningRealBar(UIView *btn) {
    for (UIView *walk = btn.superview; walk; walk = walk.superview) {
        if (xzIsRealTabBar(walk)) return walk;
    }
    return nil;
}

// Compute the exact center.y inside btn.superview that places btn dead-center
// vertically at glassMidY inside TTKTabBar — without touching btn.transform!
static CGFloat xzTargetCenterYInSuperview(UIView *btn, UIView *bar, CGFloat glassMidY) {
    CGPoint targetInSuper = [bar convertPoint:CGPointMake(0, glassMidY) toView:btn.superview];
    return targetInSuper.y;
}

static void xzCenterSingleButton(UIView *btn, UIView *bar, CGFloat glassMidY) {
    if (!btn || !bar || !btn.superview || btn.hidden || btn.alpha < 0.05) return;
    if (btn.bounds.size.height < 16.0 || btn.bounds.size.width < 16.0) return;

    CGFloat targetY = xzTargetCenterYInSuperview(btn, bar, glassMidY);
    CGPoint c = btn.center;
    if (fabs(c.y - targetY) > 0.5) {
        btn.center = CGPointMake(c.x, targetY);
    }
}

static void xzCenterButtonFromSelf(UIView *btn) {
    if (gUpdatingTabBar || !XZPref(XZKeyGlass) || !btn || !btn.window) return;
    UIView *bar = xzOwningRealBar(btn);
    if (!bar) return;
    NSNumber *mid = objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey);
    if (!mid) return;
    gUpdatingTabBar = YES;
    @try {
        xzCenterSingleButton(btn, bar, mid.doubleValue);
    } @finally {
        gUpdatingTabBar = NO;
    }
}

static void xzUpdateTabBarGlass(UIView *bar) {
    if (gUpdatingTabBar || !bar || !bar.window || bar.hidden || bar.alpha < 0.05) return;
    if (xzIsFakeTabBar(bar)) return;
    gUpdatingTabBar = YES;
    @try {
        UIVisualEffectView *glass = objc_getAssociatedObject(bar, kXZTabBarGlassKey);
        NSArray<UIView *> *buttons = xzRealTabButtons(bar, glass);

        if (!XZPref(XZKeyGlass)) {
            if (glass) glass.hidden = YES;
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

        // Exact lowered liquid glass capsule position.
        CGFloat bottomInset = bar.safeAreaInsets.bottom;
        CGFloat contentHeight = MAX(48.0, size.height - bottomInset);
        CGFloat capsuleHeight = 52.0;
        CGFloat horizontalMargin = 14.0;
        CGFloat width = MAX(100.0, size.width - horizontalMargin * 2.0);
        CGFloat baseY = (contentHeight - capsuleHeight) * 0.5;
        CGFloat bottomBreathing = bottomInset >= 20.0 ? 12.0 : 4.0;
        CGFloat maxY = MAX(0.0, size.height - bottomBreathing - capsuleHeight);
        CGFloat targetY = MIN(maxY, MAX(baseY, baseY + (bottomInset >= 20.0 ? 12.0 : 2.0)));

        CGRect target = CGRectMake(horizontalMargin, targetY, width, capsuleHeight);
        NSValue *prev = objc_getAssociatedObject(bar, kXZTabBarSizeKey);
        if (!prev || !CGRectEqualToRect(prev.CGRectValue, target)) {
            glass.frame = target;
            XZShapeGlass(glass, capsuleHeight * 0.5, YES);
            objc_setAssociatedObject(bar, kXZTabBarSizeKey, [NSValue valueWithCGRect:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        glass.hidden = NO;

        CGFloat glassMidY = CGRectGetMidY(target);
        objc_setAssociatedObject(bar, kXZTabBarTargetMidYKey, @(glassMidY), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        NSUInteger laidOut = 0;
        for (UIView *btn in buttons) {
            if (btn.bounds.size.height >= 16.0 && btn.bounds.size.width >= 16.0) {
                laidOut++;
                xzCenterSingleButton(btn, bar, glassMidY);
            }
        }

        if (!gLoggedRealBar && laidOut >= 4) {
            gLoggedRealBar = YES;
            XZLog(@"realBar=%@ size=%.0fx%.0f safeB=%.0f laidOut=%lu glassMid=%.1f",
                  NSStringFromClass(bar.class), size.width, size.height, bottomInset,
                  (unsigned long)laidOut, glassMidY);
            for (UIView *btn in buttons) {
                CGRect f = [btn convertRect:btn.bounds toView:bar];
                XZLog(@"  btn %@ (%.0f,%.0f %.0fx%.0f mid=%.1f)",
                      NSStringFromClass(btn.class), f.origin.x, f.origin.y, f.size.width, f.size.height, CGRectGetMidY(f));
            }
        }
    } @finally {
        gUpdatingTabBar = NO;
    }
}

%hook UITabBar
- (void)layoutSubviews {
    %orig;
    xzUpdateTabBarGlass(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (xzIsFakeTabBar(self)) { %orig(UIColor.clearColor); return; }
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

%group XZTTKTabBarBtn
%hook TTKTabBarButton
- (void)layoutSubviews {
    %orig;
    xzCenterButtonFromSelf((UIView *)self);
}
- (void)setCenter:(CGPoint)center {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass)) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.bounds.size.height >= 16.0 && v.superview) {
            center.y = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
        }
    }
    %orig(center);
}
- (void)setFrame:(CGRect)frame {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass) && frame.size.height >= 16.0) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.superview) {
            CGFloat targetMidY = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
            frame.origin.y = targetMidY - frame.size.height * 0.5;
        }
    }
    %orig(frame);
}
%end
%end

%group XZPlusBtn
%hook AWETabBarPlusButton
- (void)layoutSubviews {
    %orig;
    xzCenterButtonFromSelf((UIView *)self);
}
- (void)setCenter:(CGPoint)center {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass)) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.bounds.size.height >= 16.0 && v.superview) {
            center.y = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
        }
    }
    %orig(center);
}
- (void)setFrame:(CGRect)frame {
    if (!gUpdatingTabBar && XZPref(XZKeyGlass) && frame.size.height >= 16.0) {
        UIView *v = (UIView *)self;
        UIView *bar = xzOwningRealBar(v);
        NSNumber *mid = bar ? objc_getAssociatedObject(bar, kXZTabBarTargetMidYKey) : nil;
        if (mid && v.superview) {
            CGFloat targetMidY = xzTargetCenterYInSuperview(v, bar, mid.doubleValue);
            frame.origin.y = targetMidY - frame.size.height * 0.5;
        }
    }
    %orig(frame);
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"TTKTabBar")) %init(XZTTKTabBar);
    else XZWarn(@"TTKTabBar class missing; using UITabBar only");
    if (NSClassFromString(@"TTKTabBarButton")) %init(XZTTKTabBarBtn);
    if (NSClassFromString(@"AWETabBarPlusButton")) %init(XZPlusBtn);
}
