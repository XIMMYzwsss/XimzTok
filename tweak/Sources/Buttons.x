#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZChromeGlassKey = &kXZChromeGlassKey;
static const void *kXZChromeFrameKey = &kXZChromeFrameKey;
static const void *kXZChromeHasBgKey = &kXZChromeHasBgKey;
static NSMutableSet<NSString *> *gLoggedClasses;

static BOOL xzInsideExcludedArea(UIView *view) {
    for (UIView *walk = view; walk; walk = walk.superview) {
        if ([walk isKindOfClass:UITabBar.class]) return YES;
        NSString *name = NSStringFromClass(walk.class);
        if ([name hasPrefix:@"XZ"]) return YES;
        if ([name isEqualToString:@"TTKTabBar"]
            || [name isEqualToString:@"TTKFakeTabBar"]
            || [name hasSuffix:@".TTKTabBar"]
            || [name localizedCaseInsensitiveContainsString:@"tabbarbutton"]
            || [name localizedCaseInsensitiveContainsString:@"tabbarplus"]) {
            return YES;
        }
        // Never touch feed right-rail interaction buttons (like, comment, favorite/bookmark, share).
        if ([name containsString:@"PlayInteraction"]
            || [name containsString:@"DiggButton"]
            || [name containsString:@"LikeButton"]
            || [name containsString:@"CommentButton"]
            || [name containsString:@"FavoriteButton"]
            || [name containsString:@"FavouriteButton"]
            || [name containsString:@"BookmarkButton"]
            || [name containsString:@"CollectionButton"]
            || [name containsString:@"ShareButton"]) {
            return YES;
        }
    }
    return NO;
}

static BOOL xzAlreadyNativeGlass(UIView *view) {
    if ([view respondsToSelector:@selector(isLiquidGlassEnabled)]) {
        if (((BOOL (*)(id, SEL))objc_msgSend)(view, @selector(isLiquidGlassEnabled))) {
            return YES;
        }
    }
    return NO;
}

static BOOL xzIsSaturatedAccent(UIColor *color) {
    if (!color) return NO;
    CGFloat h = 0, s = 0, b = 0, a = 0;
    if (![color getHue:&h saturation:&s brightness:&b alpha:&a]) return NO;
    return a > 0.5 && s > 0.45 && b > 0.35;
}

static BOOL xzIsVisibleFill(UIColor *color) {
    if (!color) return NO;
    CGFloat alpha = CGColorGetAlpha(color.CGColor);
    if (alpha < 0.12) return NO;
    return !xzIsSaturatedAccent(color);
}

static BOOL xzHasEligibleBackground(UIView *view, UIView *glass) {
    if ([objc_getAssociatedObject(view, kXZChromeHasBgKey) boolValue]) return YES;

    if (xzIsSaturatedAccent(view.backgroundColor)) return NO;
    if (view.layer.backgroundColor) {
        UIColor *layerColor = [UIColor colorWithCGColor:view.layer.backgroundColor];
        if (xzIsSaturatedAccent(layerColor)) return NO;
    }

    if (xzIsVisibleFill(view.backgroundColor)) return YES;
    if (view.layer.backgroundColor && xzIsVisibleFill([UIColor colorWithCGColor:view.layer.backgroundColor])) {
        return YES;
    }

    CGSize size = view.bounds.size;
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden || sub.alpha < 0.12) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIControl.class]) {
            continue;
        }
        if (sub.bounds.size.width >= size.width * 0.85 && sub.bounds.size.height >= size.height * 0.75) {
            if (xzIsSaturatedAccent(sub.backgroundColor)) return NO;
            if (xzIsVisibleFill(sub.backgroundColor)) {
                sub.backgroundColor = UIColor.clearColor;
                sub.opaque = NO;
                sub.layer.backgroundColor = UIColor.clearColor.CGColor;
                return YES;
            }
        }
    }
    return NO;
}

static void xzApplyChromeGlass(UIView *view, BOOL circle, BOOL search) {
    if (!view || !view.window || view.hidden || view.alpha < 0.05) return;
    if (xzInsideExcludedArea(view)) return;

    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass) glass.hidden = YES;
        return;
    }

    // Do not double-glass buttons already using TikTok's native Liquid Glass engine.
    if (!glass && xzAlreadyNativeGlass(view)) return;

    CGSize size = view.bounds.size;
    if (size.width < 26 || size.height < 26) return;
    if (search) {
        if (size.height > 64) return;
    } else {
        if (size.height > 58 || size.width > 300) return;
    }

    if (!xzHasEligibleBackground(view, glass)) {
        if (glass) glass.hidden = YES;
        return;
    }
    objc_setAssociatedObject(view, kXZChromeHasBgKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (glass.superview != view) {
        [view insertSubview:glass atIndex:0];
    } else if (view.subviews.firstObject != glass) {
        [view sendSubviewToBack:glass];
    }

    CGRect bounds = view.bounds;
    NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
    if (!prev || !CGRectEqualToRect(prev.CGRectValue, bounds)) {
        glass.frame = bounds;
        BOOL isCapsule = !circle && (search || size.width > size.height + 6.0);
        XZShapeGlass(glass, bounds.size.height * 0.5, isCapsule);
        objc_setAssociatedObject(view, kXZChromeFrameKey, [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glass.hidden = NO;
    view.backgroundColor = UIColor.clearColor;
    view.layer.backgroundColor = UIColor.clearColor.CGColor;
    view.layer.borderWidth = 0;
    view.opaque = NO;

    NSString *clsName = NSStringFromClass(view.class);
    if (!gLoggedClasses) gLoggedClasses = [NSMutableSet set];
    if (gLoggedClasses.count < 16 && ![gLoggedClasses containsObject:clsName]) {
        [gLoggedClasses addObject:clsName];
        XZLog(@"glass button: %@ (%.0fx%.0f)", clsName, size.width, size.height);
    }
}

// Broad backgrounded-button coverage via UIButton base class.
// Safe because xzHasEligibleBackground skips transparent icon buttons & saturated CTAs,
// and xzInsideExcludedArea skips Like/Comment/Favorite/Share, tab bar, and XZ settings.
%hook UIButton
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, NO);
}
%end

// Navigation & close/back/search circle buttons (only when they have a background)
%group XZNavIcon
%hook TUXNavBarIconButtonItemView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZNavClose
%hook TUXNavBarCloseItemView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZBackBtn
%hook TTKCustomBackButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZSearchEnt
%hook TTKSearchEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZDetailSearch
%hook TTKFeedDetailSearchButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZAgeNav
%hook TTKAgeGateV2NavButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZAnchorClose
%hook TTKECAnchorPanelCloseButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

// Search bars
%group XZTuxSearch
%hook TUXSearchBar
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZAweSearch
%hook AWESearchBar
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZCommonSearch
%hook AWECommonSearchBar
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZIMSearch
%hook AWEIMDirectTranspondSearchBar
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZShareSearch
%hook TTKCIShareMoreSearchBar
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZSearchCapsule
%hook TTKSearchBarCapsuleView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

// TUX / TTK / AWE Swift & ObjC backgrounded buttons, chips, segmented controls
%group XZTuxButton
%hook TUXButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSwiftButton
%hook _TtC8TUXSwift14TUXSwiftButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSurfaceButton
%hook _TtC8TUXSwift16TUXSurfaceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSurfaceClose
%hook _TtC8TUXSwift21TUXSurfaceCloseButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZTuxChip
%hook _TtC8TUXSwift7TUXChip
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxChipCell
%hook TUXChipCollectionCell
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSeg
%hook TUXSegmentedControl
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZStudioTuxBtn
%hook TTKStudioTUXButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZRelationButton
%hook TTKRelationButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZNaviPill
%hook TTKNaviPillButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZInboxFilter
%hook TTKInboxFilterButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZDetailsAction
%hook TTKDetailsActionButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentSearch
%hook TTKCommentSearchEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentReply
%hook TTKCommentInteractionReplyButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZProductCardBtn
%hook TTKECProductCardButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZScrollTop
%hook TTKECScrollToTopButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZSEAScrollTop
%hook TTKECSEAScrollToTopButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZCapCutEnt
%hook TTKCapCutEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAutoCutEnt
%hook TTKAutoCutEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTacoBot
%hook AWEFeedTikBotButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"TUXNavBarIconButtonItemView")) %init(XZNavIcon);
    if (NSClassFromString(@"TUXNavBarCloseItemView")) %init(XZNavClose);
    if (NSClassFromString(@"TTKCustomBackButton")) %init(XZBackBtn);
    if (NSClassFromString(@"TTKSearchEntranceButton")) %init(XZSearchEnt);
    if (NSClassFromString(@"TTKFeedDetailSearchButton")) %init(XZDetailSearch);
    if (NSClassFromString(@"TTKAgeGateV2NavButton")) %init(XZAgeNav);
    if (NSClassFromString(@"TTKECAnchorPanelCloseButton")) %init(XZAnchorClose);
    if (NSClassFromString(@"TUXSearchBar")) %init(XZTuxSearch);
    if (NSClassFromString(@"AWESearchBar")) %init(XZAweSearch);
    if (NSClassFromString(@"AWECommonSearchBar")) %init(XZCommonSearch);
    if (NSClassFromString(@"AWEIMDirectTranspondSearchBar")) %init(XZIMSearch);
    if (NSClassFromString(@"TTKCIShareMoreSearchBar")) %init(XZShareSearch);
    if (NSClassFromString(@"TTKSearchBarCapsuleView")) %init(XZSearchCapsule);
    if (NSClassFromString(@"TUXButton")) %init(XZTuxButton);
    if (objc_getClass("_TtC8TUXSwift14TUXSwiftButton")) %init(XZTuxSwiftButton);
    if (objc_getClass("_TtC8TUXSwift16TUXSurfaceButton")) %init(XZTuxSurfaceButton);
    if (objc_getClass("_TtC8TUXSwift21TUXSurfaceCloseButton")) %init(XZTuxSurfaceClose);
    if (objc_getClass("_TtC8TUXSwift7TUXChip")) %init(XZTuxChip);
    if (NSClassFromString(@"TUXChipCollectionCell")) %init(XZTuxChipCell);
    if (NSClassFromString(@"TUXSegmentedControl")) %init(XZTuxSeg);
    if (NSClassFromString(@"TTKStudioTUXButton")) %init(XZStudioTuxBtn);
    if (NSClassFromString(@"TTKRelationButton")) %init(XZRelationButton);
    if (NSClassFromString(@"TTKNaviPillButton")) %init(XZNaviPill);
    if (NSClassFromString(@"TTKInboxFilterButton")) %init(XZInboxFilter);
    if (NSClassFromString(@"TTKDetailsActionButton")) %init(XZDetailsAction);
    if (NSClassFromString(@"TTKCommentSearchEntranceButton")) %init(XZCommentSearch);
    if (NSClassFromString(@"TTKCommentInteractionReplyButton")) %init(XZCommentReply);
    if (NSClassFromString(@"TTKECProductCardButton")) %init(XZProductCardBtn);
    if (NSClassFromString(@"TTKECScrollToTopButton")) %init(XZScrollTop);
    if (NSClassFromString(@"TTKECSEAScrollToTopButton")) %init(XZSEAScrollTop);
    if (NSClassFromString(@"TTKCapCutEntranceButton")) %init(XZCapCutEnt);
    if (NSClassFromString(@"TTKAutoCutEntranceButton")) %init(XZAutoCutEnt);
    if (NSClassFromString(@"AWEFeedTikBotButton")) %init(XZTacoBot);
}
