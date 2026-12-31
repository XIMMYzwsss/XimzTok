#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import "XZGlass.h"
#import "XZLog.h"
#import "XZPrefs.h"

static char kButtonGlassKey;
static CFTimeInterval sg_lastButtonScan;
static BOOL sg_loggedButton;

static void eachView(UIView *view, void (^fn)(UIView *)) {
    if (!view) return;
    fn(view);
    for (UIView *sub in view.subviews) eachView(sub, fn);
}

static BOOL classIs(NSString *name, NSString *token) {
    return [name isEqualToString:token]
        || [name hasSuffix:[@"." stringByAppendingString:token]]
        || [name hasSuffix:token];
}

static BOOL insideTabBar(UIView *view) {
    for (UIView *walk = view; walk; walk = walk.superview) {
        NSString *name = NSStringFromClass(walk.class);
        if ([walk isKindOfClass:UITabBar.class] || classIs(name, @"TTKTabBar") || [name containsString:@"TabBarButton"]) return YES;
    }
    return NO;
}

static BOOL insideOwnSettings(UIView *view) {
    for (UIView *walk = view; walk; walk = walk.superview) {
        if ([NSStringFromClass(walk.class) hasPrefix:@"XZ"]) return YES;
    }
    return NO;
}

static BOOL isSearchChrome(NSString *name) {
    return classIs(name, @"TUXSearchBar")
        || classIs(name, @"AWESearchBar")
        || classIs(name, @"AWECommonSearchBar")
        || classIs(name, @"AWEIMDirectTranspondSearchBar")
        || classIs(name, @"TTKCIShareMoreSearchBar")
        || classIs(name, @"TTKSearchBarCapsuleView");
}

static BOOL isCircleChrome(NSString *name) {
    return classIs(name, @"TUXNavBarIconButtonItemView")
        || classIs(name, @"TUXNavBarCloseItemView")
        || classIs(name, @"TTKCustomBackButton")
        || classIs(name, @"TTKSearchEntranceButton")
        || classIs(name, @"TTKFeedDetailSearchButton")
        || classIs(name, @"TTKAgeGateV2NavButton")
        || classIs(name, @"TTKECAnchorPanelCloseButton")
        || [name containsString:@"NavBarIconButton"];
}

static BOOL isCapsuleChrome(NSString *name) {
    return classIs(name, @"TUXButton")
        || classIs(name, @"TUXSwiftButton")
        || classIs(name, @"TUXStyledButton")
        || classIs(name, @"TUXSingleCapsuleButton")
        || classIs(name, @"TTKStudioTUXButton")
        || classIs(name, @"TTKRelationButton")
        || classIs(name, @"TTKNaviPillButton")
        || classIs(name, @"AWELoginButton")
        || classIs(name, @"AWELoginActionButton")
        || classIs(name, @"AWENewLoginButton")
        || [name containsString:@"FollowButton"]
        || [name containsString:@"RelationButton"];
}

static BOOL isExtraChrome(NSString *name) {
    return classIs(name, @"AWEUIListCellActionButton")
        || classIs(name, @"AWEUserActionSheetButton")
        || classIs(name, @"AWECollectionButton")
        || classIs(name, @"AWEEnhancedCollectionButton")
        || classIs(name, @"AWEPublishShareButton")
        || classIs(name, @"AWEEncourageShareButton")
        || classIs(name, @"AWEFeedTikBotButton")
        || classIs(name, @"TTKDetailCollectionFavoriteButton")
        || classIs(name, @"TTKDetailsActionButton")
        || classIs(name, @"TTKAnimatedDetailsActionButton")
        || classIs(name, @"TTKCommentShareToStoryButton")
        || classIs(name, @"TTKCommentSearchEntranceButton")
        || classIs(name, @"TTKCommentInputViewEmojiButton")
        || classIs(name, @"TTKCommentInputViewAtButton")
        || classIs(name, @"TTKCommentInteractionReplyButton")
        || classIs(name, @"TTKAutoCutEntranceButton")
        || classIs(name, @"TTKCapCutEntranceButton")
        || classIs(name, @"TTKCapcutShootButton")
        || classIs(name, @"TTKCIShareQuickShareButton")
        || classIs(name, @"TTKECScrollToTopButton")
        || classIs(name, @"TTKECSEAScrollToTopButton")
        || [name containsString:@"ActionSheetButton"]
        || [name containsString:@"CapsuleButton"];
}

static BOOL looksLikeChromeButton(UIView *view, BOOL search) {
    if (!view || view.hidden || view.alpha < 0.05 || insideTabBar(view) || insideOwnSettings(view)) return NO;
    CGFloat width = view.bounds.size.width;
    CGFloat height = view.bounds.size.height;
    if (width < 26 || height < 26) return NO;
    if (search) return height <= 64 && width <= view.window.bounds.size.width;
    if (height > 58 || width > 320) return NO;
    return YES;
}

static void clearFill(UIView *view) {
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
    view.layer.backgroundColor = UIColor.clearColor.CGColor;
    view.layer.borderWidth = 0;
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) continue;
        if (sub.bounds.size.width >= view.bounds.size.width * 0.86
            && sub.bounds.size.height >= view.bounds.size.height * 0.7
            && ![sub isKindOfClass:UILabel.class]
            && ![sub isKindOfClass:UIImageView.class]
            && ![sub isKindOfClass:UIControl.class]) {
            sub.backgroundColor = UIColor.clearColor;
            sub.opaque = NO;
            sub.layer.backgroundColor = UIColor.clearColor.CGColor;
        }
    }
}

static void hideButtonGlass(UIView *button) {
    UIVisualEffectView *glass = objc_getAssociatedObject(button, &kButtonGlassKey);
    if (glass) glass.hidden = YES;
}

static void applyButtonGlass(UIView *button, BOOL circle, BOOL search) {
    if (!looksLikeChromeButton(button, search)) return;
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
    BOOL round = circle || (!search && fabs(button.bounds.size.width - button.bounds.size.height) < 6);
    XZShapeGlass(glass, button.bounds.size.height / 2.0, !round);
    clearFill(button);
    if (!sg_loggedButton) {
        sg_loggedButton = YES;
        XZLog(@"button glass on %@", NSStringFromClass(button.class));
    }
}

static void updateViewGlass(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    BOOL buttonsOn = XZGlassOn(XZKeyGlassButtons);
    BOOL extraOn = XZGlassOn(XZKeyGlassExtra);
    if (isSearchChrome(name)) {
        if (buttonsOn) applyButtonGlass(view, NO, YES);
        else hideButtonGlass(view);
    } else if (isCircleChrome(name)) {
        if (buttonsOn) applyButtonGlass(view, YES, NO);
        else hideButtonGlass(view);
    } else if (isCapsuleChrome(name)) {
        if (buttonsOn) applyButtonGlass(view, NO, NO);
        else hideButtonGlass(view);
    } else if (isExtraChrome(name)) {
        if (extraOn) applyButtonGlass(view, NO, NO);
        else hideButtonGlass(view);
    }
}

void XZButtonsApply(UIWindow *window) {
    if (!window || window.bounds.size.width < 200) return;
    if (!XZGlassOn(XZKeyGlassButtons) && !XZGlassOn(XZKeyGlassExtra)) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - sg_lastButtonScan < 0.2) return;
    sg_lastButtonScan = now;
    eachView(window, ^(UIView *view) {
        updateViewGlass(view);
    });
}

%hook UIWindow
- (void)layoutSubviews {
    %orig;
    XZButtonsApply((UIWindow *)self);
}
%end

%hook UIButton
- (void)didMoveToWindow {
    %orig;
    if (!self.window) return;
    updateViewGlass(self);
}
- (void)layoutSubviews {
    %orig;
    if (!self.window) return;
    updateViewGlass(self);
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
    XZLog(@"button glass is on (buttons=%d extra=%d)", XZGlassOn(XZKeyGlassButtons), XZGlassOn(XZKeyGlassExtra));
}
