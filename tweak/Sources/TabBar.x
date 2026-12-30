#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "XZGlass.h"
#import "XZLog.h"

static char kGlassKey;
static BOOL sg_loggedBar;
static CFTimeInterval sg_lastScan;

static void eachView(UIView *view, void (^fn)(UIView *)) {
    if (!view) return;
    fn(view);
    for (UIView *sub in view.subviews) eachView(sub, fn);
}

static BOOL classLooksLikeBar(NSString *name) {
    return [name isEqualToString:@"TTKTabBar"]
        || [name isEqualToString:@"AWETabBar"]
        || [name containsString:@"TTKTabBar"]
        || [name isEqualToString:@"UITabBar"];
}

static NSUInteger buttonCount(UIView *bar) {
    __block NSUInteger count = 0;
    eachView(bar, ^(UIView *view) {
        if (view == bar || view.hidden || view.alpha < 0.05) return;
        if ([view isKindOfClass:UIControl.class] || view.accessibilityTraits & UIAccessibilityTraitButton) count++;
    });
    return count;
}

static BOOL looksLikeBottomBar(UIView *view, UIWindow *window) {
    if (!view || view.hidden || view.alpha < 0.05 || !window) return NO;
    CGRect frame = [view convertRect:view.bounds toView:window];
    if (frame.size.width < window.bounds.size.width * 0.72) return NO;
    if (frame.size.height < 36 || frame.size.height > 160) return NO;
    if (CGRectGetMaxY(frame) < window.bounds.size.height - 12) return NO;
    if (CGRectGetMinY(frame) < window.bounds.size.height * 0.68) return NO;
    NSString *name = NSStringFromClass(view.class);
    if (classLooksLikeBar(name) && ![name containsString:@"Blur"] && ![name containsString:@"Button"] && ![name containsString:@"Item"]) return YES;
    return buttonCount(view) >= 4;
}

static UIView *findBottomBar(UIWindow *window) {
    __block UIView *named = nil;
    __block UIView *fallback = nil;
    eachView(window, ^(UIView *view) {
        if (!looksLikeBottomBar(view, window)) return;
        NSString *name = NSStringFromClass(view.class);
        if (!named && ([name isEqualToString:@"TTKTabBar"] || [name isEqualToString:@"AWETabBar"] || [name isEqualToString:@"UITabBar"])) named = view;
        if (!fallback || view.bounds.size.width >= fallback.bounds.size.width) fallback = view;
    });
    return named ?: fallback;
}

static void enableTikTokGlass(UIView *bar) {
    SEL setter = NSSelectorFromString(@"setUsesLiquidGlassTabBar:");
    if ([bar respondsToSelector:setter]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(bar, setter, YES);
    }
}

static void clearBarPaint(UIView *bar) {
    bar.backgroundColor = UIColor.clearColor;
    bar.opaque = NO;
    bar.layer.backgroundColor = UIColor.clearColor.CGColor;
    for (UIView *sub in bar.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) continue;
        NSString *name = NSStringFromClass(sub.class);
        if ([name hasPrefix:@"XZ"] || [name containsString:@"LiquidGlass"]) continue;
        CGFloat height = sub.bounds.size.height;
        CGFloat width = sub.bounds.size.width;
        BOOL plate = width >= bar.bounds.size.width * 0.7 && height >= 28 && height <= bar.bounds.size.height + 12;
        if (!plate && ![name containsString:@"Blur"]) continue;
        if ([sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIControl.class]) continue;
        sub.backgroundColor = UIColor.clearColor;
        sub.opaque = NO;
        sub.layer.backgroundColor = UIColor.clearColor.CGColor;
    }
}

static void applyGlass(UIView *bar, UIWindow *window) {
    if (!bar || bar.bounds.size.width < 80) return;
    enableTikTokGlass(bar);
    if (XZViewHasGlass(bar) && !objc_getAssociatedObject(bar, &kGlassKey)) {
        clearBarPaint(bar);
        if (!sg_loggedBar) {
            sg_loggedBar = YES;
            XZLog(@"bottom bar %@ already has TikTok glass", NSStringFromClass(bar.class));
        }
        return;
    }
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
    if (glass.superview != bar) [bar insertSubview:glass atIndex:0];
    else if (bar.subviews.firstObject != glass) [bar insertSubview:glass atIndex:0];
    CGFloat inset = 8;
    CGRect frame = CGRectInset(bar.bounds, inset, 4);
    if (frame.size.height < 36) frame = bar.bounds;
    glass.frame = frame;
    XZShapeGlass(glass, frame.size.height / 2.0, YES);
    clearBarPaint(bar);
    if (!sg_loggedBar) {
        sg_loggedBar = YES;
        XZLog(@"bottom bar %@ %.0fx%.0f glass %@", NSStringFromClass(bar.class), bar.bounds.size.width, bar.bounds.size.height, NSStringFromClass(effect.class));
    }
}

void XZTabBarApply(UIWindow *window) {
    if (!window || window.bounds.size.height < 200) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - sg_lastScan < 0.2) return;
    sg_lastScan = now;
    UIView *bar = findBottomBar(window);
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
%end

%group XZNamedBars
%hook TTKTabBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (bar.window) applyGlass(bar, bar.window);
}
%end

%end

%group XZAWEBar
%hook AWETabBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (bar.window) applyGlass(bar, bar.window);
}
%end
%end

%group XZBlur
%hook TTKTabBarBlurView
- (void)layoutSubviews {
    %orig;
    UIView *blur = (UIView *)self;
    blur.backgroundColor = UIColor.clearColor;
    blur.opaque = NO;
    blur.layer.backgroundColor = UIColor.clearColor.CGColor;
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"TTKTabBar")) %init(XZNamedBars);
    if (NSClassFromString(@"AWETabBar")) %init(XZAWEBar);
    if (NSClassFromString(@"TTKTabBarBlurView")) %init(XZBlur);
    XZRequireClasses(@[
        @"TTKTabBar",
        @"TTKTabBarBlurView",
        @"TUXLiquidGlassEffectView",
    ]);
    XZLog(@"tab bar glass is on, UIGlassEffect %@", NSClassFromString(@"UIGlassEffect") ? @"available" : @"missing");
}
