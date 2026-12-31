#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "XZGlass.h"
#import "XZLog.h"
#import "XZPrefs.h"

static char kGlassKey;
static BOOL sg_loggedBar;
static CFTimeInterval sg_lastScan;

static void eachView(UIView *view, void (^fn)(UIView *)) {
    if (!view) return;
    fn(view);
    for (UIView *sub in view.subviews) eachView(sub, fn);
}

static BOOL isTabButton(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"TabBarButton"]
        || [name containsString:@"TabBarPlus"]
        || [name isEqualToString:@"AWETabBarPlusButton"];
}

static BOOL isBarChrome(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"TabBarBackground"] || [name containsString:@"TabBarGradient"] || [name containsString:@"TabBarBlur"]) return YES;
    if ([view isKindOfClass:UIVisualEffectView.class]) return YES;
    if (view.bounds.size.height > 0 && view.bounds.size.height <= 1.5 && view.bounds.size.width >= 40) return YES;
    return NO;
}

static NSUInteger visibleTabButtons(UIView *bar) {
    __block NSUInteger count = 0;
    eachView(bar, ^(UIView *view) {
        if (view == bar || view.hidden || view.alpha < 0.05) return;
        if (isTabButton(view)) count++;
    });
    return count;
}

static UIView *findTabBar(UIWindow *window) {
    Class named = NSClassFromString(@"TTKTabBar");
    __block UIView *found = nil;
    eachView(window, ^(UIView *view) {
        if (found || view.hidden || view.alpha < 0.05) return;
        BOOL match = (named && [view isKindOfClass:named]) || [view isKindOfClass:UITabBar.class];
        if (!match) {
            NSString *name = NSStringFromClass(view.class);
            match = [name isEqualToString:@"TTKTabBar"] || [name hasSuffix:@".TTKTabBar"];
        }
        if (!match) return;
        if (visibleTabButtons(view) < 3) return;
        found = view;
    });
    return found;
}

static BOOL isPlusButton(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"Plus"] || [name containsString:@"Shoot"];
}

static CGRect iconUnion(UIView *bar, BOOL includePlus) {
    __block CGRect united = CGRectNull;
    eachView(bar, ^(UIView *view) {
        if (view == bar || view.hidden || view.alpha < 0.05 || !isTabButton(view)) return;
        if (!includePlus && isPlusButton(view)) return;
        if (view.bounds.size.width < 18 || view.bounds.size.height < 18) return;
        CGRect frame = [view convertRect:view.bounds toView:bar];
        united = CGRectIsNull(united) ? frame : CGRectUnion(united, frame);
    });
    return united;
}

static void hideChrome(UIView *bar) {
    bar.backgroundColor = UIColor.clearColor;
    bar.opaque = NO;
    bar.layer.backgroundColor = UIColor.clearColor.CGColor;
    bar.layer.borderWidth = 0;
    eachView(bar, ^(UIView *view) {
        if (view == bar) return;
        if (objc_getAssociatedObject(bar, &kGlassKey) == view) return;
        if (isTabButton(view)) return;
        NSString *name = NSStringFromClass(view.class);
        if ([name hasPrefix:@"XZ"]) return;
        BOOL chrome = isBarChrome(view);
        BOOL plate = view.bounds.size.width >= bar.bounds.size.width * 0.72
            && view.bounds.size.height >= 24
            && ![view isKindOfClass:UIControl.class]
            && ![view isKindOfClass:UILabel.class]
            && ![view isKindOfClass:UIImageView.class];
        if (!chrome && !plate) return;
        view.hidden = chrome;
        view.alpha = chrome ? 0 : view.alpha;
        view.backgroundColor = UIColor.clearColor;
        view.opaque = NO;
        view.layer.backgroundColor = UIColor.clearColor.CGColor;
        if ([view isKindOfClass:UIVisualEffectView.class]) {
            ((UIVisualEffectView *)view).effect = nil;
        }
    });
}

static void resetButtonShift(UIView *bar) {
    eachView(bar, ^(UIView *view) {
        if (isTabButton(view)) view.transform = CGAffineTransformIdentity;
    });
}

static void hideGlass(UIView *bar) {
    UIVisualEffectView *glass = objc_getAssociatedObject(bar, &kGlassKey);
    if (glass) glass.hidden = YES;
    resetButtonShift(bar);
}

static void centerIconsInGlass(UIView *bar, UIView *glass) {
    CGFloat glassMid = CGRectGetMidY(glass.frame);
    eachView(bar, ^(UIView *view) {
        if (view == bar || !isTabButton(view) || view.hidden || view.alpha < 0.05) return;
        CGRect frame = [view convertRect:view.bounds toView:bar];
        CGFloat dy = glassMid - CGRectGetMidY(frame);
        view.transform = CGAffineTransformMakeTranslation(0, dy);
    });
}

static BOOL barIsShowing(UIView *bar, UIWindow *window) {
    if (!bar || !window || bar.hidden || bar.alpha < 0.05) return NO;
    if (visibleTabButtons(bar) < 3) return NO;
    CGRect frame = [bar convertRect:bar.bounds toView:window];
    if (CGRectGetMaxY(frame) < window.bounds.size.height - 24) return NO;
    if (CGRectGetMinY(frame) > window.bounds.size.height - 20) return NO;
    return YES;
}

static void applyGlass(UIView *bar, UIWindow *window) {
    if (!XZGlassOn(XZKeyGlassTabBar)) {
        hideGlass(bar);
        return;
    }
    if (!barIsShowing(bar, window)) {
        hideGlass(bar);
        return;
    }
    resetButtonShift(bar);
    CGRect icons = iconUnion(bar, YES);
    CGRect row = iconUnion(bar, NO);
    if (CGRectIsNull(row)) row = icons;
    if (CGRectIsNull(icons) || icons.size.width < 80 || CGRectIsNull(row)) {
        hideGlass(bar);
        return;
    }

    hideChrome(bar);

    UIVisualEffectView *glass = objc_getAssociatedObject(bar, &kGlassKey);
    UIVisualEffect *effect = XZExistingGlassEffect(window) ?: XZGlassEffect();
    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        objc_setAssociatedObject(bar, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (glass.effect != effect && effect) {
        glass.effect = effect;
    }
    glass.hidden = NO;
    if (glass.superview != bar) [bar insertSubview:glass atIndex:0];
    else if (bar.subviews.firstObject != glass) [bar insertSubview:glass atIndex:0];

    CGFloat height = MAX(52, row.size.height + 10);
    CGFloat width = MIN(bar.bounds.size.width - 16, icons.size.width + 20);
    CGFloat x = CGRectGetMidX(icons) - width / 2.0;
    // Drop the capsule toward the original bar, then keep the icons in its center.
    CGFloat y = CGRectGetMidY(row) - height / 2.0 + 14;
    if (x < 8) x = 8;
    if (x + width > bar.bounds.size.width - 8) x = bar.bounds.size.width - 8 - width;
    if (y + height > bar.bounds.size.height - 2) y = bar.bounds.size.height - 2 - height;
    if (y < 0) y = 0;
    glass.frame = CGRectMake(x, y, width, height);
    XZShapeGlass(glass, height / 2.0, YES);
    centerIconsInGlass(bar, glass);

    if (!sg_loggedBar) {
        sg_loggedBar = YES;
        XZLog(@"tab bar %@ icons %.0fx%.0f glass %.0fx%.0f", NSStringFromClass(bar.class), icons.size.width, icons.size.height, width, height);
    }
}

void XZTabBarApply(UIWindow *window) {
    if (!window || window.bounds.size.height < 200) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - sg_lastScan < 0.15) return;
    sg_lastScan = now;
    UIView *bar = findTabBar(window);
    if (bar) applyGlass(bar, window);
}

%hook UIWindow
- (void)layoutSubviews {
    %orig;
    XZTabBarApply((UIWindow *)self);
}
%end

%hook UITabBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (bar.window) applyGlass(bar, bar.window);
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    if (self.window) applyGlass((UIView *)self, self.window);
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    if (self.window) applyGlass((UIView *)self, self.window);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(XZGlassOn(XZKeyGlassTabBar) ? UIColor.clearColor : color);
}
%end

%group XZNamedBars
%hook TTKTabBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (bar.window) applyGlass(bar, bar.window);
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    UIView *bar = (UIView *)self;
    if (bar.window) applyGlass(bar, bar.window);
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    UIView *bar = (UIView *)self;
    if (bar.window) applyGlass(bar, bar.window);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(XZGlassOn(XZKeyGlassTabBar) ? UIColor.clearColor : color);
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"TTKTabBar")) %init(XZNamedBars);
    XZRequireClasses(@[
        @"TTKTabBar",
        @"TTKTabBarButton",
        @"TTKTabBarBlurView",
    ]);
    XZLog(@"tab bar glass is on, UIGlassEffect %@", NSClassFromString(@"UIGlassEffect") ? @"available" : @"missing");
}
