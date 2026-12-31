#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "XZGlass.h"
#import "XZPrefs.h"

static const void *kXZChromeGlassKey = &kXZChromeGlassKey;
static const void *kXZChromeFrameKey = &kXZChromeFrameKey;

static BOOL xzInsideTabBar(UIView *view) {
    for (UIView *walk = view; walk; walk = walk.superview) {
        if ([walk isKindOfClass:UITabBar.class]) return YES;
        NSString *name = NSStringFromClass(walk.class);
        if ([name isEqualToString:@"TTKTabBar"]
            || [name hasSuffix:@".TTKTabBar"]
            || [name containsString:@"TabBarButton"]
            || [name containsString:@"TabBarPlus"]) {
            return YES;
        }
    }
    return NO;
}

// Leave bright/saturated brand CTA fills (e.g. TikTok red #FE2C55) untouched so
// primary buttons keep crisp contrast.
static BOOL xzIsSaturatedAccent(UIColor *color) {
    if (!color) return NO;
    CGFloat h = 0, s = 0, b = 0, a = 0;
    if (![color getHue:&h saturation:&s brightness:&b alpha:&a]) return NO;
    return a > 0.5 && s > 0.45 && b > 0.35;
}

static BOOL xzHasSaturatedFill(UIView *view) {
    if (xzIsSaturatedAccent(view.backgroundColor)) return YES;
    if (view.layer.backgroundColor) {
        UIColor *layerColor = [UIColor colorWithCGColor:view.layer.backgroundColor];
        if (xzIsSaturatedAccent(layerColor)) return YES;
    }
    return NO;
}

static void xzApplyChromeGlass(UIView *view, BOOL circle, BOOL search) {
    if (!view || !view.window || view.hidden || view.alpha < 0.05) return;
    if (XZIsOwnView(view) || xzInsideTabBar(view)) return;

    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass) glass.hidden = YES;
        return;
    }

    if (!search && xzHasSaturatedFill(view)) {
        if (glass) glass.hidden = YES;
        return;
    }

    CGSize size = view.bounds.size;
    if (size.width < 26 || size.height < 26) return;
    if (search) {
        if (size.height > 64) return;
    } else {
        if (size.height > 58 || size.width > 260) return;
    }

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
}

// Navigation & close/back/search circle buttons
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

// Broad TikTok button classes (still skips saturated brand CTAs and tab bar buttons)
%group XZTuxButton
%hook TUXButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxSwiftButton
%hook TUXSwiftButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAweUIButton
%hook AWEUIButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAweButton
%hook AWEButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAweAnimatedButton
%hook AWEAnimatedButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAweCircledButton
%hook AWECircledButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZAweHighlightButton
%hook AWEHighlightAnimationButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAweFeedVideoButton
%hook AWEFeedVideoButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZAweImageRightButton
%hook AWEImageRightButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZAweDownloadButton
%hook AWEDonwloadAnimationButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZAweSlidingTabButton
%hook AWESlidingTabButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZRelationButton
%hook TTKRelationButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

// Pills, capsules & action buttons across TikTok
%group XZTuxCapsule
%hook TUXSingleCapsuleButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTuxStyled
%hook TUXStyledButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZNaviPill
%hook TTKNaviPillButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCollection
%hook AWECollectionButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZEnhancedCollection
%hook AWEEnhancedCollectionButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZPublishShare
%hook AWEPublishShareButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZEncourageShare
%hook AWEEncourageShareButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZTacoBot
%hook AWEFeedTikBotButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZActionSheetBtn
%hook AWEUserActionSheetButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZListCellAction
%hook AWEUIListCellActionButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZDetailFav
%hook TTKDetailCollectionFavoriteButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZDetailsAction
%hook TTKDetailsActionButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentAnimated
%hook TTKCommentAnimatedButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZCommentDislike
%hook TTKCommentDislikeAnimatedButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZCommentShareStory
%hook TTKCommentShareToStoryButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentSearch
%hook TTKCommentSearchEntranceButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZCommentEmoji
%hook TTKCommentInputViewEmojiButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
%end
%end

%group XZCommentAt
%hook TTKCommentInputViewAtButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, YES, NO); }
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

%group XZQuickShare
%hook TTKCIShareQuickShareButton
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%ctor {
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
    if (NSClassFromString(@"TUXSwiftButton")) %init(XZTuxSwiftButton);
    if (NSClassFromString(@"AWEUIButton")) %init(XZAweUIButton);
    if (NSClassFromString(@"AWEButton")) %init(XZAweButton);
    if (NSClassFromString(@"AWEAnimatedButton")) %init(XZAweAnimatedButton);
    if (NSClassFromString(@"AWECircledButton")) %init(XZAweCircledButton);
    if (NSClassFromString(@"AWEHighlightAnimationButton")) %init(XZAweHighlightButton);
    if (NSClassFromString(@"AWEFeedVideoButton")) %init(XZAweFeedVideoButton);
    if (NSClassFromString(@"AWEImageRightButton")) %init(XZAweImageRightButton);
    if (NSClassFromString(@"AWEDonwloadAnimationButton")) %init(XZAweDownloadButton);
    if (NSClassFromString(@"AWESlidingTabButton")) %init(XZAweSlidingTabButton);
    if (NSClassFromString(@"TTKRelationButton")) %init(XZRelationButton);
    if (NSClassFromString(@"TUXSingleCapsuleButton")) %init(XZTuxCapsule);
    if (NSClassFromString(@"TUXStyledButton")) %init(XZTuxStyled);
    if (NSClassFromString(@"TTKNaviPillButton")) %init(XZNaviPill);
    if (NSClassFromString(@"AWECollectionButton")) %init(XZCollection);
    if (NSClassFromString(@"AWEEnhancedCollectionButton")) %init(XZEnhancedCollection);
    if (NSClassFromString(@"AWEPublishShareButton")) %init(XZPublishShare);
    if (NSClassFromString(@"AWEEncourageShareButton")) %init(XZEncourageShare);
    if (NSClassFromString(@"AWEFeedTikBotButton")) %init(XZTacoBot);
    if (NSClassFromString(@"AWEUserActionSheetButton")) %init(XZActionSheetBtn);
    if (NSClassFromString(@"AWEUIListCellActionButton")) %init(XZListCellAction);
    if (NSClassFromString(@"TTKDetailCollectionFavoriteButton")) %init(XZDetailFav);
    if (NSClassFromString(@"TTKDetailsActionButton")) %init(XZDetailsAction);
    if (NSClassFromString(@"TTKCommentAnimatedButton")) %init(XZCommentAnimated);
    if (NSClassFromString(@"TTKCommentDislikeAnimatedButton")) %init(XZCommentDislike);
    if (NSClassFromString(@"TTKCommentShareToStoryButton")) %init(XZCommentShareStory);
    if (NSClassFromString(@"TTKCommentSearchEntranceButton")) %init(XZCommentSearch);
    if (NSClassFromString(@"TTKCommentInputViewEmojiButton")) %init(XZCommentEmoji);
    if (NSClassFromString(@"TTKCommentInputViewAtButton")) %init(XZCommentAt);
    if (NSClassFromString(@"TTKCommentInteractionReplyButton")) %init(XZCommentReply);
    if (NSClassFromString(@"TTKECProductCardButton")) %init(XZProductCardBtn);
    if (NSClassFromString(@"TTKECScrollToTopButton")) %init(XZScrollTop);
    if (NSClassFromString(@"TTKECSEAScrollToTopButton")) %init(XZSEAScrollTop);
    if (NSClassFromString(@"TTKCapCutEntranceButton")) %init(XZCapCutEnt);
    if (NSClassFromString(@"TTKAutoCutEntranceButton")) %init(XZAutoCutEnt);
    if (NSClassFromString(@"TTKCIShareQuickShareButton")) %init(XZQuickShare);
}
