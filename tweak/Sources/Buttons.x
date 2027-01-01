#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "XZGlass.h"
#import "XZPrefs.h"
#import "XZLog.h"

static const void *kXZChromeGlassKey = &kXZChromeGlassKey;
static const void *kXZChromeFrameKey = &kXZChromeFrameKey;
static const void *kXZChromeTintColorKey = &kXZChromeTintColorKey;
static NSMutableSet<NSString *> *gLoggedClasses;

static BOOL xzInsideExcludedArea(UIView *view) {
    BOOL insideFeedMain = NO;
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
        // Surgically exclude ONLY the feed right-rail buttons (Like, Comment, Favorite/Bookmark,
        // Share, Avatar, Music disc) — WITHOUT blocking translucent pills/tags/anchors on the feed!
        if ([name containsString:@"PlayInteractionRight"]
            || [name containsString:@"PlayInteractionUniteRight"]
            || [name containsString:@"PlayInteractionUserAvatar"]
            || [name containsString:@"PlayInteractionMusic"]
            || [name containsString:@"AuthorUserNameButton"]
            || [name containsString:@"BottomActionLike"]
            || [name containsString:@"BottomActionComment"]
            || [name containsString:@"BottomActionFavorite"]
            || [name containsString:@"BottomActionShare"]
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
        if ([name containsString:@"FeedInteractionMainView"] || [name containsString:@"PlayInteractionView"]) {
            insideFeedMain = YES;
        }
    }
    // Geometric guard for the feed right-side icon rail (Like / Comment / Favorite / Share column).
    if (insideFeedMain && view.window && view.bounds.size.width > 0 && view.bounds.size.width <= 76.0) {
        CGSize ws = view.window.bounds.size;
        CGRect inWin = [view convertRect:view.bounds toView:view.window];
        if (ws.width >= 250.0 && CGRectGetMidX(inWin) > ws.width - 76.0 && inWin.origin.y > 110.0) {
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

static BOOL xzIsVisibleColor(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) >= 0.03;
}

static UIColor *xzCaptureOriginalColor(UIView *view, UIView *glass) {
    if (xzIsVisibleColor(view.backgroundColor)) return view.backgroundColor;
    if (view.layer.backgroundColor) {
        UIColor *lc = [UIColor colorWithCGColor:view.layer.backgroundColor];
        if (xzIsVisibleColor(lc)) return lc;
    }

    Class glassEffectCls = NSClassFromString(@"UIGlassEffect");
    CGSize size = view.bounds.size;
    // Check immediate full-size backdrop subview (including legacy UIBlurEffect pills & translucent dark views).
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIControl.class]) {
            continue;
        }
        if (sub.bounds.size.width >= size.width * 0.82 && sub.bounds.size.height >= size.height * 0.72) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) {
                UIVisualEffectView *vev = (UIVisualEffectView *)sub;
                if (vev.effect && (!glassEffectCls || ![vev.effect isKindOfClass:glassEffectCls])) {
                    vev.effect = nil;
                    vev.hidden = YES;
                    return [UIColor colorWithWhite:1.0 alpha:0.15];
                }
                continue;
            }
            if ([sub isKindOfClass:UIImageView.class]) continue;
            if (xzIsVisibleColor(sub.backgroundColor)) {
                UIColor *captured = sub.backgroundColor;
                sub.backgroundColor = UIColor.clearColor;
                sub.opaque = NO;
                sub.layer.backgroundColor = UIColor.clearColor.CGColor;
                return captured;
            }
            if (sub.layer.backgroundColor) {
                UIColor *lc = [UIColor colorWithCGColor:sub.layer.backgroundColor];
                if (xzIsVisibleColor(lc)) {
                    sub.layer.backgroundColor = UIColor.clearColor.CGColor;
                    return lc;
                }
            }
        }
    }

    // Check immediate full-size CALayer / CAShapeLayer backdrop fills used by translucent TikTok tags & pills.
    for (CALayer *subLayer in view.layer.sublayers) {
        if (subLayer == glass.layer || subLayer.hidden || subLayer.opacity < 0.05f) continue;
        if (subLayer.bounds.size.width >= size.width * 0.82 && subLayer.bounds.size.height >= size.height * 0.72) {
            if (subLayer.backgroundColor) {
                UIColor *lc = [UIColor colorWithCGColor:subLayer.backgroundColor];
                if (xzIsVisibleColor(lc)) {
                    subLayer.backgroundColor = UIColor.clearColor.CGColor;
                    return lc;
                }
            }
            if ([subLayer isKindOfClass:CAShapeLayer.class]) {
                CAShapeLayer *shape = (CAShapeLayer *)subLayer;
                if (shape.fillColor) {
                    UIColor *fc = [UIColor colorWithCGColor:shape.fillColor];
                    if (xzIsVisibleColor(fc)) {
                        shape.fillColor = UIColor.clearColor.CGColor;
                        return fc;
                    }
                }
            }
        }
    }

    return objc_getAssociatedObject(view, kXZChromeTintColorKey);
}

static UIVisualEffect *xzTintedGlassEffect(UIColor *origColor) {
    Class glassCls = NSClassFromString(@"UIGlassEffect");
    if (glassCls && [glassCls respondsToSelector:@selector(effectWithStyle:)]) {
        UIVisualEffect *effect = ((UIVisualEffect *(*)(id, SEL, NSInteger))objc_msgSend)(glassCls, @selector(effectWithStyle:), 0);
        if (effect) {
            if ([effect respondsToSelector:@selector(setInteractive:)]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setInteractive:), YES);
            }
            // Only tint saturated colored buttons; keep neutral dark/grey/white buttons
            // and textboxes pure, crystal-clear, see-through Liquid Glass!
            if (origColor && [effect respondsToSelector:@selector(setTintColor:)]) {
                CGFloat h = 0, s = 0, b = 0, a = 0;
                BOOL hasHSB = [origColor getHue:&h saturation:&s brightness:&b alpha:&a];
                if (hasHSB && s > 0.35 && b > 0.25) {
                    UIColor *tint = [origColor colorWithAlphaComponent:0.50];
                    ((void (*)(id, SEL, id))objc_msgSend)(effect, @selector(setTintColor:), tint);
                }
            }
            return effect;
        }
    }
    return XZGlassEffect();
}

static void xzUpdateGlassTint(UIVisualEffectView *glass, UIColor *origColor) {
    if (!glass || !origColor) return;
    glass.effect = xzTintedGlassEffect(origColor);

    CGFloat h = 0, s = 0, b = 0, a = 0;
    BOOL hasHSB = [origColor getHue:&h saturation:&s brightness:&b alpha:&a];
    // Keep contentView strictly clear so no muddy copy of the old background sits behind the glass.
    glass.contentView.backgroundColor = UIColor.clearColor;
    glass.backgroundColor = UIColor.clearColor;
    glass.opaque = NO;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor = (hasHSB && s > 0.35)
        ? [origColor colorWithAlphaComponent:0.55].CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
}

static void xzClearBackdropSubviews(UIView *view, UIView *glass) {
    CGSize size = view.bounds.size;
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIControl.class]) {
            continue;
        }
        if (sub.bounds.size.width >= size.width * 0.85 && sub.bounds.size.height >= size.height * 0.75) {
            if (xzIsVisibleColor(sub.backgroundColor) || (sub.layer.backgroundColor && CGColorGetAlpha(sub.layer.backgroundColor) >= 0.12)) {
                sub.backgroundColor = UIColor.clearColor;
                sub.layer.backgroundColor = UIColor.clearColor.CGColor;
                sub.opaque = NO;
            }
        }
    }
}

// Prevent ever stacking a second liquid glass capsule inside an ancestor that already has glass.
static BOOL xzHasAncestorGlass(UIView *view) {
    for (UIView *walk = view.superview; walk; walk = walk.superview) {
        if (objc_getAssociatedObject(walk, kXZChromeGlassKey)) return YES;
        NSString *name = NSStringFromClass(walk.class);
        if ([name containsString:@"LiquidGlass"] || [name isEqualToString:@"TTKTabBar"]) return YES;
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

    if (!glass && (xzAlreadyNativeGlass(view) || xzHasAncestorGlass(view))) return;

    CGSize size = view.bounds.size;
    if (size.width < 22 || size.height < 18) return;
    if (search) {
        if (size.height > 64) return;
    } else {
        if (size.height > 64 || size.width > 412) return;
    }

    UIColor *origColor = xzCaptureOriginalColor(view, glass);
    if (!xzIsVisibleColor(origColor)) {
        if (glass) glass.hidden = YES;
        return;
    }

    UIColor *prevColor = objc_getAssociatedObject(view, kXZChromeTintColorKey);
    BOOL colorChanged = !prevColor || ![prevColor isEqual:origColor];
    objc_setAssociatedObject(view, kXZChromeTintColorKey, origColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:xzTintedGlassEffect(origColor)];
        glass.userInteractionEnabled = NO;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        colorChanged = YES;
    }

    if (colorChanged) {
        xzUpdateGlassTint(glass, origColor);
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
    xzClearBackdropSubviews(view, glass);

    NSString *clsName = NSStringFromClass(view.class);
    if (!gLoggedClasses) gLoggedClasses = [NSMutableSet set];
    if (gLoggedClasses.count < 20 && ![gLoggedClasses containsObject:clsName]) {
        [gLoggedClasses addObject:clsName];
        XZLog(@"glass button: %@ (%.0fx%.0f)", clsName, size.width, size.height);
    }
}

// Broad backgrounded-button coverage via UIButton base class.
// Captures the button's original color (even when set via setBackgroundColor:)
// so the liquid glass matches the original color!
%hook UIButton
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, NO);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (XZPref(XZKeyGlass) && xzIsVisibleColor(color) && !xzInsideExcludedArea(self)) {
        UIColor *prev = objc_getAssociatedObject(self, kXZChromeTintColorKey);
        BOOL changed = !prev || ![prev isEqual:color];
        if (changed) {
            objc_setAssociatedObject(self, kXZChromeTintColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIVisualEffectView *glass = objc_getAssociatedObject(self, kXZChromeGlassKey);
        if (glass) {
            if (changed) xzUpdateGlassTint(glass, color);
            %orig(UIColor.clearColor);
            return;
        }
    }
    %orig;
}
%end

// Non-UIButton UIControl pills/chips across TikTok (translucent tags, filter pills, interactive badges)
%hook UIControl
- (void)layoutSubviews {
    %orig;
    if ([self isKindOfClass:UIButton.class] || [self isKindOfClass:UITextField.class] || [self isKindOfClass:UISwitch.class] || [self isKindOfClass:UISegmentedControl.class]) {
        return;
    }
    UIView *v = (UIView *)self;
    if (v.layer.cornerRadius >= 4.0 || v.clipsToBounds) {
        xzApplyChromeGlass(v, NO, NO);
    }
}
%end

// Safe now that xzHasAncestorGlass prevents ever placing a second glass pill inside
// a search bar, comment input bar, or DM input bar that already has liquid glass!
%hook UITextField
- (void)didMoveToWindow {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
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

static UIView *xzSafeIvarView(id owner, NSString *key) {
    if (!owner || !key) return nil;
    @try {
        id val = [owner valueForKey:key];
        if ([val isKindOfClass:UIView.class]) return (UIView *)val;
    } @catch (__unused NSException *ex) {
    }
    return nil;
}

// Find the actual rounded input pill INSIDE an input bar (never the outer full-width row!).
// Searches up to depth 6 for deeply nested SwiftUI/component comment & DM bars,
// and stops immediately after applying glass once so no double stacked glass appears.
static BOOL xzGlassInputPills(UIView *root, NSInteger depth) {
    if (!root || depth > 6 || !XZPref(XZKeyGlass)) return NO;
    if (xzInsideExcludedArea(root) || xzHasAncestorGlass(root)) return NO;
    CGSize rs = root.bounds.size;
    BOOL isRoundedOrField = root.layer.cornerRadius >= 8.0
        || [root isKindOfClass:UITextField.class]
        || [root isKindOfClass:UITextView.class];
    BOOL isFullWidthOuterRow = root.superview && rs.width >= root.superview.bounds.size.width * 0.96 && root.layer.cornerRadius < 8.0;
    if (depth > 0 && !isFullWidthOuterRow && isRoundedOrField && rs.width >= 90.0 && rs.height >= 26.0 && rs.height <= 64.0) {
        UIColor *bg = xzCaptureOriginalColor(root, objc_getAssociatedObject(root, kXZChromeGlassKey));
        if (xzIsVisibleColor(bg)) {
            xzApplyChromeGlass(root, NO, YES);
            return YES;
        }
    }
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIVisualEffectView.class]) {
            continue;
        }
        if (xzGlassInputPills(sub, depth + 1)) return YES;
    }
    return NO;
}

static void xzGlassInputPillsSoon(UIView *view) {
    if (!view || !XZPref(XZKeyGlass)) return;
    xzGlassInputPills(view, 0);
    __weak UIView *weakView = view;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *v = weakView;
        if (v && v.window) xzGlassInputPills(v, 0);
    });
}

// Search bars — target the REAL inner pill ivars found in MusicallyCore 48.3.0!
%group XZTuxSearch
%hook TUXSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *pill = xzSafeIvarView(self, @"_searchFieldBackgroundView");
    if (pill) xzApplyChromeGlass(pill, NO, YES);
    else xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZAweSearch
%hook AWESearchBar
- (void)layoutSubviews {
    %orig;
    UIView *field = xzSafeIvarView(self, @"_ownSearchField");
    if (field) xzApplyChromeGlass(field, NO, YES);
    else xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZCommonSearch
%hook AWECommonSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *content = xzSafeIvarView(self, @"_contentView");
    if (content) xzApplyChromeGlass(content, NO, YES);
    else xzApplyChromeGlass((UIView *)self, NO, YES);
}
%end
%end

%group XZIMSearch
%hook AWEIMDirectTranspondSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *content = xzSafeIvarView(self, @"_contentView") ?: xzSafeIvarView(self, @"_searchFieldBackgroundView");
    if (content) xzApplyChromeGlass(content, NO, YES);
    else xzGlassInputPills((UIView *)self, 0);
}
%end
%end

%group XZShareSearch
%hook TTKCIShareMoreSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *content = xzSafeIvarView(self, @"_contentView") ?: xzSafeIvarView(self, @"_searchFieldBackgroundView");
    if (content) xzApplyChromeGlass(content, NO, YES);
    else xzGlassInputPills((UIView *)self, 0);
}
%end
%end

%group XZSearchCapsule
%hook TTKSearchBarCapsuleView
- (void)layoutSubviews {
    %orig;
    xzApplyChromeGlass((UIView *)self, NO, YES);
}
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

// Force pure see-through Liquid Glass on known exact input pill classes:
//   1. TTKCommentPanelFakeInputBarView._textBgView (the pre-tap collapsed comment bar!)
//   2. _TtC17TikTokCommentImpl10TextBgView (the active/post-tap comment bar!)
//   3. AWEIMChatRoomBlurrableBackgroundView (the DM / Messages chat input bar!)
static void xzForceGlassPill(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.05) return;
    if (xzInsideExcludedArea(view)) return;
    UIVisualEffectView *glass = objc_getAssociatedObject(view, kXZChromeGlassKey);
    if (!XZPref(XZKeyGlass)) {
        if (glass) glass.hidden = YES;
        return;
    }

    if (!glass) {
        glass = [[UIVisualEffectView alloc] initWithEffect:XZGlassEffect()];
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.contentView.backgroundColor = UIColor.clearColor;
        glass.layer.borderWidth = 0.5;
        glass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        objc_setAssociatedObject(view, kXZChromeGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != view) [view insertSubview:glass atIndex:0];
    else if (view.subviews.firstObject != glass) [view sendSubviewToBack:glass];

    CGRect bounds = view.bounds;
    if (bounds.size.width >= 40.0 && bounds.size.height >= 20.0 && bounds.size.height <= 84.0) {
        NSValue *prev = objc_getAssociatedObject(view, kXZChromeFrameKey);
        if (!prev || !CGRectEqualToRect(prev.CGRectValue, bounds)) {
            glass.frame = bounds;
            XZShapeGlass(glass, bounds.size.height * 0.5, YES);
            objc_setAssociatedObject(view, kXZChromeFrameKey, [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else {
        glass.frame = bounds;
    }
    glass.hidden = NO;
    view.backgroundColor = UIColor.clearColor;
    view.layer.backgroundColor = UIColor.clearColor.CGColor;
    view.layer.borderWidth = 0;
    view.opaque = NO;
    CGSize size = bounds.size;
    for (UIView *sub in view.subviews) {
        if (sub == glass || sub.hidden) continue;
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            ((UIVisualEffectView *)sub).hidden = YES;
            ((UIVisualEffectView *)sub).effect = nil;
        } else if (![sub isKindOfClass:UILabel.class] && ![sub isKindOfClass:UIImageView.class]
                   && ![sub isKindOfClass:UIControl.class] && ![sub isKindOfClass:UITextView.class]
                   && ![sub isKindOfClass:UITextField.class]
                   && size.width > 0 && sub.bounds.size.width >= size.width * 0.85 && sub.bounds.size.height >= size.height * 0.75) {
            sub.backgroundColor = UIColor.clearColor;
            sub.layer.backgroundColor = UIColor.clearColor.CGColor;
            sub.opaque = NO;
        }
    }
}

static BOOL gLoggedCommentBg;
static BOOL gLoggedFakeCommentBg;

static void xzGlassFakeCommentBar(id fakeBarObj) {
    if (!fakeBarObj || !XZPref(XZKeyGlass)) return;
    UIView *fakeBar = [fakeBarObj isKindOfClass:UIView.class] ? (UIView *)fakeBarObj : nil;
    UIView *textBg = xzSafeIvarView(fakeBarObj, @"_textBgView");
    SEL textBgSel = NSSelectorFromString(@"textBgView");
    if (!textBg && textBgSel && [fakeBarObj respondsToSelector:textBgSel]) {
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)(fakeBarObj, textBgSel);
            if ([v isKindOfClass:UIView.class]) textBg = (UIView *)v;
        } @catch (__unused NSException *ex) {
        }
    }
    if (textBg) {
        xzForceGlassPill(textBg);
        if (!gLoggedFakeCommentBg && textBg.bounds.size.width > 50.0) {
            gLoggedFakeCommentBg = YES;
            XZLog(@"forced glass on FakeInputBar textBgView %.0fx%.0f", textBg.bounds.size.width, textBg.bounds.size.height);
        }
        __weak UIView *weakFake = fakeBar;
        __weak UIView *weakBg = textBg;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIView *fb = weakFake;
            UIView *tb = weakBg;
            if (fb) [fb layoutIfNeeded];
            if (tb) {
                xzForceGlassPill(tb);
                if (!gLoggedFakeCommentBg && tb.bounds.size.width > 50.0) {
                    gLoggedFakeCommentBg = YES;
                    XZLog(@"forced glass on FakeInputBar textBgView %.0fx%.0f", tb.bounds.size.width, tb.bounds.size.height);
                }
            }
        });
    } else if (fakeBar) {
        xzGlassInputPillsSoon(fakeBar);
    }
}

// Direct hook on TTKCommentPanelFakeInputBarView — the collapsed comment bar shown BEFORE tapping to type!
%group XZFakeCommentInputBar
%hook TTKCommentPanelFakeInputBarView
- (void)p_setupUI {
    %orig;
    xzGlassFakeCommentBar(self);
}
- (void)updateWithConfig:(id)config {
    %orig;
    xzGlassFakeCommentBar(self);
}
- (void)didMoveToWindow {
    %orig;
    xzGlassFakeCommentBar(self);
}
- (void)layoutSubviews {
    %orig;
    xzGlassFakeCommentBar(self);
}
%end
%end

%group XZCommentInputComponent
%hook TTKCommentInputViewComponent
- (void)containerViewDidLoad {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)containerViewWillAppear {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)containerViewDidAppear {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)containerViewDidLayoutSubviews {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
- (void)configCommentInputView {
    %orig;
    xzGlassFakeCommentBar(xzSafeIvarView(self, @"_fakeInputBarView"));
}
%end
%end

// Feed translucent pills, anchor tags, bottom banners, and standard buttons discovered in MusicallyCore 48.3.0
%group XZAnchorCarousel
%hook TTKAnchorCarouselView
- (void)layoutSubviews {
    %orig;
    UIView *container = xzSafeIvarView(self, @"_containerView");
    if (container && container.bounds.size.width >= 22.0) {
        xzApplyChromeGlass(container, NO, NO);
    } else {
        xzApplyChromeGlass((UIView *)self, NO, NO);
    }
}
%end
%end

%group XZFeedAnchorCustom
%hook TTKFeedAnchorCommonTemplateCustomView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZFeedBottomTag
%hook TTKFeedBottomTagView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

%group XZFeedBottomBarContainer
%hook TTKFeedBottomBarContainerView
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZFeedStdButtonContainer
%hook TTKFeedStandardButtonContainer
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, NO); }
%end
%end

// Direct hook on TikTokCommentImpl.TextBgView (verified 404x40 in Debug Log!).
%group XZCommentTextBg
%hook _TtC17TikTokCommentImpl10TextBgView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    xzForceGlassPill(v);
    __weak UIView *wv = v;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (wv && wv.window) xzForceGlassPill(wv);
    });
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    xzForceGlassPill(v);
    if (!gLoggedCommentBg && v.bounds.size.width > 50.0) {
        gLoggedCommentBg = YES;
        XZLog(@"forced glass on TextBgView %.0fx%.0f", v.bounds.size.width, v.bounds.size.height);
    }
}
- (void)setBackgroundColor:(UIColor *)color {
    if (XZPref(XZKeyGlass)) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}
%end
%end

// Direct hook on AWEIMChatRoomBlurrableBackgroundView (verified 360x45 r=22 a=0.00 in Debug Log!).
%group XZIMBlurBg
%hook AWEIMChatRoomBlurrableBackgroundView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    xzForceGlassPill(v);
    __weak UIView *wv = v;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (wv && wv.window) xzForceGlassPill(wv);
    });
}
- (void)layoutSubviews {
    %orig;
    xzForceGlassPill((UIView *)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (XZPref(XZKeyGlass)) {
        %orig(UIColor.clearColor);
        return;
    }
    %orig;
}
%end
%end

static void xzForceCommentTextBgRecursive(UIView *node, NSInteger depth) {
    if (!node || depth > 6 || !XZPref(XZKeyGlass)) return;
    NSString *name = NSStringFromClass(node.class);
    if ([name containsString:@"TextBgView"] || [name containsString:@"InputBgView"]) {
        xzForceGlassPill(node);
        return;
    }
    for (UIView *sub in node.subviews) {
        if (sub.hidden || sub.alpha < 0.05) continue;
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIImageView.class]) continue;
        xzForceCommentTextBgRecursive(sub, depth + 1);
    }
}

%group XZCommentInputViewCtrl
%hook TTKCommentInputViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIView *v = ((UIViewController *)self).view;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPillsSoon(v);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *v = ((UIViewController *)self).view;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPills(v, 0);
}
%end
%end

%group XZCommentInputBar
%hook _TtC17TikTokCommentImpl19TTKCommentInputView
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPillsSoon(v);
}
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    xzForceCommentTextBgRecursive(v, 0);
    xzGlassInputPills(v, 0);
}
%end
%end

%group XZCommentInputText
%hook TTKCommentInputTextView
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZGBLCommentInput
%hook GBLCommentInputBarView
- (void)didMoveToWindow {
    %orig;
    UIView *bg = xzSafeIvarView(self, @"_inputBackgroundView");
    if (bg) xzApplyChromeGlass(bg, NO, YES);
    else xzGlassInputPillsSoon((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    UIView *bg = xzSafeIvarView(self, @"_inputBackgroundView");
    if (bg) xzApplyChromeGlass(bg, NO, YES);
    else xzGlassInputPills((UIView *)self, 0);
}
%end
%end

%group XZGBLStarCommentInput
%hook GBLStarCommentInputView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

%group XZBulletinCommentInput
%hook _TtC16TikTokNoticeImpl29BulletinBoardCommentInputView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

// DM / messaging input bars (exact Swift class names from MusicallyCore 48.3.0)
%group XZIMChatInputContainer
%hook _TtC17TikTokIMImplSwift27ChatInputPlainContainerView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

%group XZIMChatInputStage
%hook _TtC17TikTokIMImplSwift18ChatInputStageView
- (void)didMoveToWindow { %orig; xzGlassInputPillsSoon((UIView *)self); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
%end
%end

%group XZIMChatInputText
%hook _TtC17TikTokIMImplSwiftP33_0440A4F47D4EC7CA59C3FD900FF502E217ChatInputTextView
- (void)didMoveToWindow { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
- (void)layoutSubviews { %orig; xzApplyChromeGlass((UIView *)self, NO, YES); }
%end
%end

%group XZIMShareCommentInput
%hook AWEIMShareAndForwardInputCommentView
- (void)didMoveToWindow { %orig; xzGlassInputPills((UIView *)self, 0); }
- (void)layoutSubviews { %orig; xzGlassInputPills((UIView *)self, 0); }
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
    if (NSClassFromString(@"TTKCommentPanelFakeInputBarView")) %init(XZFakeCommentInputBar);
    if (NSClassFromString(@"TTKCommentInputViewComponent")) %init(XZCommentInputComponent);
    if (NSClassFromString(@"TTKAnchorCarouselView")) %init(XZAnchorCarousel);
    if (NSClassFromString(@"TTKFeedAnchorCommonTemplateCustomView")) %init(XZFeedAnchorCustom);
    if (NSClassFromString(@"TTKFeedBottomTagView")) %init(XZFeedBottomTag);
    if (NSClassFromString(@"TTKFeedBottomBarContainerView")) %init(XZFeedBottomBarContainer);
    if (NSClassFromString(@"TTKFeedStandardButtonContainer")) %init(XZFeedStdButtonContainer);
    if (objc_getClass("_TtC17TikTokCommentImpl10TextBgView")) %init(XZCommentTextBg);
    if (NSClassFromString(@"AWEIMChatRoomBlurrableBackgroundView")) %init(XZIMBlurBg);
    if (NSClassFromString(@"TTKCommentInputViewController")) %init(XZCommentInputViewCtrl);
    if (objc_getClass("_TtC17TikTokCommentImpl19TTKCommentInputView")) %init(XZCommentInputBar);
    if (NSClassFromString(@"TTKCommentInputTextView")) %init(XZCommentInputText);
    if (NSClassFromString(@"GBLCommentInputBarView")) %init(XZGBLCommentInput);
    if (NSClassFromString(@"GBLStarCommentInputView")) %init(XZGBLStarCommentInput);
    if (objc_getClass("_TtC16TikTokNoticeImpl29BulletinBoardCommentInputView")) %init(XZBulletinCommentInput);
    if (objc_getClass("_TtC17TikTokIMImplSwift27ChatInputPlainContainerView")) %init(XZIMChatInputContainer);
    if (objc_getClass("_TtC17TikTokIMImplSwift18ChatInputStageView")) %init(XZIMChatInputStage);
    if (objc_getClass("_TtC17TikTokIMImplSwiftP33_0440A4F47D4EC7CA59C3FD900FF502E217ChatInputTextView")) %init(XZIMChatInputText);
    if (NSClassFromString(@"AWEIMShareAndForwardInputCommentView")) %init(XZIMShareCommentInput);
}
