#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import "XZGlass.h"
#import "XZLog.h"

static char kButtonGlassKey;

static BOOL insideTabBar(UIView *view) {
    for (UIView *walk = view; walk; walk = walk.superview) {
        NSString *name = NSStringFromClass(walk.class);
        if ([walk isKindOfClass:UITabBar.class] || [name isEqualToString:@"TTKTabBar"] || [name containsString:@"TabBarButton"]) return YES;
    }
    return NO;
}

static BOOL looksLikeChromeButton(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.05 || insideTabBar(view)) return NO;
    CGFloat width = view.bounds.size.width;
    CGFloat height = view.bounds.size.height;
    if (width < 28 || height < 28 || height > 56) return NO;
    if (width > 280) return NO;
    return YES;
}

static void clearFill(UIView *view) {
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
    view.layer.backgroundColor = UIColor.clearColor.CGColor;
    view.layer.borderWidth = 0;
}

static void applyButtonGlass(UIView *button, BOOL circle) {
    if (!looksLikeChromeButton(button)) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(button, &kButtonGlassKey);
    UIVisualEffect *effect = XZGlassEffect();
    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        objc_setAssociatedObject(button, &kButtonGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (glass.effect != effect && effect) {
        glass.effect = effect;
    }
    if (glass.superview != button) [button insertSubview:glass atIndex:0];
    else if (button.subviews.firstObject != glass) [button insertSubview:glass atIndex:0];
    glass.frame = button.bounds;
    glass.hidden = NO;
    BOOL round = circle || fabs(button.bounds.size.width - button.bounds.size.height) < 6;
    XZShapeGlass(glass, button.bounds.size.height / 2.0, !round);
    if (round) XZShapeGlass(glass, button.bounds.size.height / 2.0, NO);
    clearFill(button);
}

%hook UIView
- (void)layoutSubviews {
    %orig;
    NSString *name = NSStringFromClass(self.class);
    if ([name isEqualToString:@"TUXButton"]
        || [name isEqualToString:@"TTKRelationButton"]
        || [name containsString:@"FollowButton"]) {
        applyButtonGlass(self, NO);
    } else if ([name isEqualToString:@"TUXSearchBar"]
               || [name isEqualToString:@"AWESearchBar"]
               || [name isEqualToString:@"TTKSearchBarCapsuleView"]) {
        applyButtonGlass(self, NO);
    } else if ([name isEqualToString:@"TUXNavBarIconButtonItemView"]
               || [name containsString:@"NavBarIconButton"]) {
        applyButtonGlass(self, YES);
    }
}
%end

%ctor {
    %init;
    XZRequireClasses(@[
        @"TUXButton",
        @"TTKRelationButton",
        @"TUXSearchBar",
        @"TUXNavBarIconButtonItemView",
    ]);
    XZLog(@"button glass is on");
}
